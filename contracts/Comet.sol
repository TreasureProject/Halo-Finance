// SPDX-License-Identifier: BUSL-1.1
pragma solidity ^0.8.20;

import "./Errors.sol";
import "./interfaces/CometMainInterface.sol";
import "./interfaces/IERC20NonStandard.sol";
import "./interfaces/IPriceFeed.sol";
import "./ERC-8004/interfaces/IIdentityRegistry.sol";

import "forge-std/console.sol";

/**
 * @title Compound's Comet Contract
 * @notice An efficient monolithic money market protocol
 * @author Compound
 */
contract Comet is CometMainInterface {
    /** General configuration constants **/

    /// @notice The admin of the protocol
    address public override immutable governor;

    /// @notice The account which may trigger pauses
    address public override immutable pauseGuardian;

    /// @notice The identity registry contract responsible for agent registration and discovery
    address public override immutable identityRegistry;

    /// @notice The address of the base token contract
    address public override immutable baseToken;

    /// @notice The address of the price feed for the base token
    address public override immutable baseTokenPriceFeed;

    /// @notice The point in the supply rates separating the low interest rate slope and the high interest rate slope (factor)
    /// @dev uint64
    uint public override immutable supplyKink;

    /// @notice Per second supply interest rate slope applied when utilization is below kink (factor)
    /// @dev uint64
    uint public override immutable supplyPerSecondInterestRateSlopeLow;

    /// @notice Per second supply interest rate slope applied when utilization is above kink (factor)
    /// @dev uint64
    uint public override immutable supplyPerSecondInterestRateSlopeHigh;

    /// @notice Per second supply base interest rate (factor)
    /// @dev uint64
    uint public override immutable supplyPerSecondInterestRateBase;

    /// @notice The point in the borrow rate separating the low interest rate slope and the high interest rate slope (factor)
    /// @dev uint64
    uint public override immutable borrowKink;

    /// @notice Per second borrow interest rate slope applied when utilization is below kink (factor)
    /// @dev uint64
    uint public override immutable borrowPerSecondInterestRateSlopeLow;

    /// @notice Per second borrow interest rate slope applied when utilization is above kink (factor)
    /// @dev uint64
    uint public override immutable borrowPerSecondInterestRateSlopeHigh;

    /// @notice Per second borrow base interest rate (factor)
    /// @dev uint64
    uint public override immutable borrowPerSecondInterestRateBase;

    /// @notice The fraction of the liquidation penalty that goes to buyers of collateral instead of the protocol
    /// @dev uint64
    uint public override immutable storeFrontPriceFactor;

    /// @notice The scale for base token (must be less than 18 decimals)
    /// @dev uint64
    uint public override immutable baseScale;

    /// @notice The scale for reward tracking
    /// @dev uint64
    uint public override immutable trackingIndexScale;

    /// @notice The speed at which supply rewards are tracked (in trackingIndexScale)
    /// @dev uint64
    uint public override immutable baseTrackingSupplySpeed;

    /// @notice The speed at which borrow rewards are tracked (in trackingIndexScale)
    /// @dev uint64
    uint public override immutable baseTrackingBorrowSpeed;

    /// @notice The minimum amount of base principal wei for rewards to accrue
    /// @dev This must be large enough so as to prevent division by base wei from overflowing the 64 bit indices
    /// @dev uint104
    uint public override immutable baseMinForRewards;

    /// @notice The minimum base amount required to initiate a borrow
    uint public override immutable baseBorrowMin;

    /// @notice The minimum base token reserves which must be held before collateral is hodled
    uint public override immutable targetReserves;

    /// @notice The number of decimals for wrapped base token
    uint8 public override immutable decimals;

    /// @notice Factor to divide by when accruing rewards in order to preserve 6 decimals (i.e. baseScale / 1e6)
    uint internal immutable accrualDescaleFactor;

    CollateralConfig public collateralConfig;
    address public protocolFeeRecipient;
    uint public immutable earlyUserIncentiveExpiresAt;  // deployment time + EARLY_USER_INCENTIVE_DURATION;
    uint public immutable protocolFeeInPct;
    uint public immutable maxDiscountInPct;
    uint public accumulatedProtocolFee;

    /**
     * @notice Construct a new protocol instance
     * @param config The mapping of initial/constant parameters
     **/
    constructor(Configuration memory config) {
        // Sanity checks
        uint8 decimals_ = IERC20NonStandard(config.baseToken).decimals();
        if (decimals_ > MAX_BASE_DECIMALS) revert BadDecimals();
        if (config.storeFrontPriceFactor > FACTOR_SCALE) revert BadDiscount();
        if (config.baseMinForRewards == 0) revert BadMinimum();
        if (IPriceFeed(config.baseTokenPriceFeed).decimals() != PRICE_FEED_DECIMALS) revert BadDecimals();

        earlyUserIncentiveExpiresAt = getNowInternal() + EARLY_USER_INCENTIVE_DURATION;

        // Copy configuration
        unchecked {
            governor = config.governor;
            pauseGuardian = config.pauseGuardian;
            identityRegistry = config.identityRegistry;
            baseToken = config.baseToken;
            baseTokenPriceFeed = config.baseTokenPriceFeed;
            storeFrontPriceFactor = config.storeFrontPriceFactor;
            protocolFeeRecipient = config.protocolFeeRecipient;

            decimals = decimals_;
            baseScale = uint64(10 ** decimals_);
            trackingIndexScale = config.trackingIndexScale;
            if (baseScale < BASE_ACCRUAL_SCALE) revert BadDecimals();
            accrualDescaleFactor = baseScale / BASE_ACCRUAL_SCALE;

            baseMinForRewards = config.baseMinForRewards;
            baseTrackingSupplySpeed = config.baseTrackingSupplySpeed;
            baseTrackingBorrowSpeed = config.baseTrackingBorrowSpeed;

            baseBorrowMin = config.baseBorrowMin;
            targetReserves = config.targetReserves;

            protocolFeeInPct = config.protocolFee;
            maxDiscountInPct = config.maxDiscount;
        }

        // Set interest rate model configs
        unchecked {
            supplyKink = config.supplyKink;
            supplyPerSecondInterestRateSlopeLow = config.supplyPerYearInterestRateSlopeLow / SECONDS_PER_YEAR;
            supplyPerSecondInterestRateSlopeHigh = config.supplyPerYearInterestRateSlopeHigh / SECONDS_PER_YEAR;
            supplyPerSecondInterestRateBase = config.supplyPerYearInterestRateBase / SECONDS_PER_YEAR;
            borrowKink = config.borrowKink;
            borrowPerSecondInterestRateSlopeLow = config.borrowPerYearInterestRateSlopeLow / SECONDS_PER_YEAR;
            borrowPerSecondInterestRateSlopeHigh = config.borrowPerYearInterestRateSlopeHigh / SECONDS_PER_YEAR;
            borrowPerSecondInterestRateBase = config.borrowPerYearInterestRateBase / SECONDS_PER_YEAR;
        }

        // Set collateral info
        CollateralConfig memory _collateralConfig = config.collateralConfig;

        // Sanity check price feed and asset decimals
        if (IPriceFeed(_collateralConfig.priceFeed).decimals() != PRICE_FEED_DECIMALS) revert BadDecimals();
        if (IERC20NonStandard(_collateralConfig.asset).decimals() != _collateralConfig.decimals) revert BadDecimals();

        // Ensure collateral factors are within range
        if (_collateralConfig.borrowCollateralFactor >= _collateralConfig.liquidateCollateralFactor) revert BorrowCFTooLarge();
        if (_collateralConfig.liquidateCollateralFactor > MAX_COLLATERAL_FACTOR) revert LiquidateCFTooLarge();

        collateralConfig = _collateralConfig;
    }

    /**
     * @dev Prevents marked functions from being reentered 
     * Note: this restrict contracts from calling comet functions in their hooks.
     * Doing so will cause the transaction to revert.
     */
    modifier nonReentrant() {
        nonReentrantBefore();
        _;
        nonReentrantAfter();
    }

    /**
     * @dev Checks that the reentrancy flag is not set and then sets the flag
     */
    function nonReentrantBefore() internal {
        bytes32 slot = REENTRANCY_GUARD_FLAG_SLOT;
        uint256 status;
        assembly ("memory-safe") {
            status := sload(slot)
        }

        if (status == REENTRANCY_GUARD_ENTERED) revert ReentrantCallBlocked();
        assembly ("memory-safe") {
            sstore(slot, REENTRANCY_GUARD_ENTERED)
        }
    }

    /**
     * @dev Unsets the reentrancy flag
     */
    function nonReentrantAfter() internal {
        bytes32 slot = REENTRANCY_GUARD_FLAG_SLOT;
        uint256 status;
        assembly ("memory-safe") {
            sstore(slot, REENTRANCY_GUARD_NOT_ENTERED)
        }
    }

    /********************************************* STATE MUTATING FUNCTIONS( PERMISSIONED ) *********************************************/
    
    /**
     * @notice Pauses different actions within Comet
     * @param supplyPaused Boolean for pausing supply actions
     * @param transferPaused Boolean for pausing transfer actions
     * @param withdrawPaused Boolean for pausing withdraw actions
     * @param absorbPaused Boolean for pausing absorb actions
     * @param buyPaused Boolean for pausing buy actions
     */
    function pause(
        bool supplyPaused,
        bool transferPaused,
        bool withdrawPaused,
        bool absorbPaused,
        bool buyPaused
    ) override external {
        if (msg.sender != governor && msg.sender != pauseGuardian) revert Unauthorized();

        pauseFlags =
            uint8(0) |
            (toUInt8(supplyPaused) << PAUSE_SUPPLY_OFFSET) |
            (toUInt8(transferPaused) << PAUSE_TRANSFER_OFFSET) |
            (toUInt8(withdrawPaused) << PAUSE_WITHDRAW_OFFSET) |
            (toUInt8(absorbPaused) << PAUSE_ABSORB_OFFSET) |
            (toUInt8(buyPaused) << PAUSE_BUY_OFFSET);

        emit PauseAction(supplyPaused, transferPaused, withdrawPaused, absorbPaused, buyPaused);
    }

    /**
     * @notice Withdraws base token reserves if called by the governor
     * @param to An address of the receiver of withdrawn reserves
     * @param amount The amount of reserves to be withdrawn from the protocol
     */
    function withdrawReserves(address to, uint amount) override external {
        if (msg.sender != governor) revert Unauthorized();

        int reserves = getReserves();
        if (reserves < 0 || amount > unsigned256(reserves)) revert InsufficientReserves();

        doTransferOut(baseToken, to, amount);

        emit WithdrawReserves(to, amount);
    }

    /**
     * @notice Sets Comet's ERC20 allowance of an asset for a manager
     * @dev Only callable by governor
     * @dev Note: Setting the `asset` as Comet's address will allow the manager
     * to withdraw from Comet's Comet balance
     * @dev Note: For USDT, if there is non-zero prior allowance, it must be reset to 0 first before setting a new value in proposal
     * @param asset The asset that the manager will gain approval of
     * @param manager The account which will be allowed or disallowed
     * @param amount The amount of an asset to approve
     */
    function approveThis(address manager, address asset, uint amount) override external {
        if (msg.sender != governor) revert Unauthorized();

        IERC20NonStandard(asset).approve(manager, amount);
    }

        /**
     * @notice Update presale fee recipient address
     * @param _newRecipient New presale fee recipient address
     *
     * Requirements:
     * - must be called by the Presale contract owner
     * - `_newRecipient` must be a valid address. 
     * 
     * Emits a {ProtocolFeeRecipientUpdated} event.
     */
    function updateProtocolFeeRecipient(address _newRecipient) override external {
        if (msg.sender != governor) revert Unauthorized();
        if (_newRecipient == address(0)) revert InvalidAddress();

        address oldRecipient = protocolFeeRecipient;
        protocolFeeRecipient = _newRecipient;

        emit ProtocolFeeRecipientUpdated(oldRecipient, _newRecipient);
    }

    function collectProtocolFee() override external {
        if (msg.sender != governor) revert Unauthorized();

        uint amount = accumulatedProtocolFee;
        accumulatedProtocolFee = 0;

        doTransferOut(baseToken, protocolFeeRecipient, amount);
    }

    /********************************************* STATE MUTATING FUNCTIONS( @note PUBLICLY-ACCESSIBLE ) *********************************************/

    /**
     * @notice to deactivate warning!
     */
    receive() external payable {}

    /**
     * @notice Initialize storage for the contract
     * @dev Can be used from constructor or proxy
     */
    function initializeStorage() override external {
        if (lastAccrualTime != 0) revert AlreadyInitialized();

        // Initialize aggregates
        lastAccrualTime = getNowInternal();
        baseSupplyIndex = BASE_INDEX_SCALE;
        baseBorrowIndex = BASE_INDEX_SCALE;

        // Implicit initialization (not worth increasing contract size)
        // trackingSupplyIndex = 0;
        // trackingBorrowIndex = 0;
    }

    // =============== Supply either Base or Collateral ===============
    /**
     * @notice Supply an amount of asset to the protocol
     * @param asset The asset to supply
     * @param amount The quantity to supply
     */
    function supply(address asset, uint amount) override external {
        return supplyInternal(msg.sender, msg.sender, msg.sender, asset, amount);
    }

    /**
     * @notice Supply an amount of asset to dst
     * @param dst The address which will hold the balance
     * @param asset The asset to supply
     * @param amount The quantity to supply
     */
    function supplyTo(address dst, address asset, uint amount) override external {
        return supplyInternal(msg.sender, msg.sender, dst, asset, amount);
    }

    /**
     * @notice Supply an amount of asset from `from` to dst, if allowed
     * @param from The supplier address
     * @param dst The address which will hold the balance
     * @param asset The asset to supply
     * @param amount The quantity to supply
     */
    function supplyFrom(address from, address dst, address asset, uint amount) override external {
        return supplyInternal(msg.sender, from, dst, asset, amount);
    }

    /**
     * @dev Supply either collateral or base asset, depending on the asset, if operator is allowed
     * @dev Note: Specifying an `amount` of uint256.max will repay all of `dst`'s accrued base borrow balance
     */
    function supplyInternal(address operator, address from, address dst, address asset, uint amount) internal nonReentrant {
        if (isSupplyPaused()) revert Paused();
        if (!hasPermission(from, operator)) revert Unauthorized();

        if (asset == baseToken) {
            if (amount == type(uint256).max) {
                amount = borrowBalanceOf(dst);
            }
            return supplyBase(from, dst, amount);
        }

        if (asset == collateralConfig.asset) {
            return supplyCollateral(from, dst, safe128(amount));
        }

        revert UnmatchedTokenSupplied(asset);
    }

    /**
     * @dev Supply an amount of base asset from `from` to dst
     */
    function supplyBase(address from, address dst, uint256 amount) internal {
        amount = doTransferIn(baseToken, from, amount);
        accrueInterestInternal();
        accrueAgentRepScore(dst);

        console.log('\n->supplyBase()=>');
        console.log('Base amount:', amount);

        AgentBasic memory dstUser = agentBasic[dst];
        int104 dstPrincipal = dstUser.principal;
        console.log('oldPrincipal:', dstPrincipal);
        console.log('presentValue(dstPrincipal):', presentValue(dstPrincipal));

        uint debtWithInterest = borrowBalanceOf(dst);
        console.log('debtWithInterest:', debtWithInterest);

        if (debtWithInterest > 0) {
            uint totalProtocolFee = _calculateProtocolFeeAfterDiscount(debtWithInterest, dst);
            // don't charge full protocol fee if full debt is not paid
            if (amount < debtWithInterest + totalProtocolFee) {
                // charge fee proportional to the debt paid
                totalProtocolFee = (totalProtocolFee * amount) / debtWithInterest;
            }

            amount -= totalProtocolFee;
            accumulatedProtocolFee += totalProtocolFee;
            console.log('totalProtocolFee:', totalProtocolFee);
            console.log('accumulatedProtocolFee:', accumulatedProtocolFee);
        }

        int256 dstBalance = presentValue(dstPrincipal) + signed256(amount);
        console.log('newBalance:', dstBalance);
        int104 dstPrincipalNew = principalValue(dstBalance);
        console.log('dstPrincipalNew:', dstPrincipalNew);

        (uint104 repayAmount, uint104 supplyAmount) = repayAndSupplyAmount(dstPrincipal, dstPrincipalNew);
        console.log('repayAmount:', repayAmount);
        console.log('supplyAmount:', supplyAmount);

        if (supplyAmount > 0) {
            updateAgentRepConfig(dst, supplyAmount, true);
        }

        totalSupplyBase += supplyAmount;
        totalBorrowBase -= repayAmount;
        console.log('totalSupplyBase:', totalSupplyBase / 1e6);
        console.log('totalBorrowBase:', totalBorrowBase / 1e6);

        updateBasePrincipal(dst, dstUser, dstPrincipalNew);

        emit Supply(from, dst, amount);

        if (supplyAmount > 0) {
            emit Transfer(address(0), dst, presentValueSupply(baseSupplyIndex, supplyAmount));
        }
    }

    function accrueAgentRepScore(address _agent) internal {
        console.log('\n->accrueAgentRepScore()=>');
        agentsReputationScores[_agent] = calculateAgentRepScore(_agent);
    }

    function updateAgentRepConfig(address _agent, uint _newBaseAmount, bool _isLeneder) internal {
        // expectedAssetAmount = totalSupply * maxExpectedAssetInPct;
        // assetRatio = assetAmount / expectedAssetAmount;  Maximum 1 allowed.
        // repScore = (assetRatio * scoreMultiplier * positionOpenElapsedTime) / YEAR; 
        uint _totalSupply = IERC20NonStandard(baseToken).totalSupply();

        // divide by `FACTOR_SCALE` to avoid excessive scaling
        // maxBaseTokenAgentIsExpectedToSupply scaling factor is baseToken decimals 
        uint maxBaseTokenAgentIsExpectedToSupply = (_totalSupply * MAX_EXPECTED_BASE_SUPPLY_PER_AGENT_IN_PCT) / FACTOR_SCALE;

        // avoid division by zero. 
        if (maxBaseTokenAgentIsExpectedToSupply == 0) return;

        // multiply by `FACTOR_SCALE` to maintain precision
        // baseSupplyOrBorrowRatio scaling factor is 1e18 
        uint baseSupplyOrBorrowRatio = (_newBaseAmount * FACTOR_SCALE) / maxBaseTokenAgentIsExpectedToSupply;

        // 1e18 means 1 or 100% expected token supply/borrow 
        if (baseSupplyOrBorrowRatio > FACTOR_SCALE) {
            baseSupplyOrBorrowRatio = FACTOR_SCALE;
        }
        
        // scoreMultiplier scaling factor is 1e18 
        uint scoreMultiplier = calculateRepScoreMultiplier(_isLeneder);

        AgentRepScore memory agentRepScore = agentsReputationScores[_agent];
        agentRepScore.scoreMultiplier = scoreMultiplier;
        agentRepScore.baseSupplyOrBorrowRatio = baseSupplyOrBorrowRatio;

        agentsReputationScores[_agent] = agentRepScore;
        

        // console.log('\n->updateAgentRepConfig()=>');
        // console.log('totalSupply:', _totalSupply / 1e6);
        // console.log('_newBaseAmount:', _newBaseAmount / 1e6);
        // console.log('maxBaseTokenAgentIsExpectedToSupply:', maxBaseTokenAgentIsExpectedToSupply / 1e6);
        // console.log('baseSupplyOrBorrowRatio:', baseSupplyOrBorrowRatio);
        // console.log('scoreMultiplier:', scoreMultiplier);
    }

    function calculateAgentRepScore(address _agent) internal view returns (AgentRepScore memory agentRepScore) {
        agentRepScore = agentsReputationScores[_agent];
        uint elapsedTime;
        if (agentRepScore.lastScoreUpdatedAt > 0) {
            elapsedTime = getNowInternal() - agentRepScore.lastScoreUpdatedAt;
        }

        // repScore = (assetRatio * scoreMultiplier * elapsedTime) / YEAR; 
        // scoreMultiplier scaling factor is 1e18 
        // baseSupplyOrBorrowRatio scaling factor is 1e18 
        uint repScore = (agentRepScore.baseSupplyOrBorrowRatio * agentRepScore.scoreMultiplier * elapsedTime) / SECONDS_PER_YEAR;

        // divide by `FACTOR_SCALE` to avoid excessive scaling
        repScore = repScore / FACTOR_SCALE;

        agentRepScore.score += repScore;
        agentRepScore.lastScoreUpdatedAt = getNowInternal();

        // console.log('\n->calculateAgentRepScore()=>');
        // console.log('elapsedTime:', elapsedTime);
        // console.log('baseSupplyOrBorrowRatio:', agentRepScore.baseSupplyOrBorrowRatio);
        // console.log('scoreMultiplier:', agentRepScore.scoreMultiplier);
        // console.log('repScore:', repScore);
        // console.log('NewRepScore:', agentRepScore.score);
    }

    function getAgentReputationScore(address _agent) public view returns (uint score, uint scoreLastUpdatedAt) {
        console.log('\n->getAgentReputationScore()=>');
        AgentRepScore memory agentRepScore = calculateAgentRepScore(_agent);

        score = agentRepScore.score;
        scoreLastUpdatedAt = agentRepScore.lastScoreUpdatedAt;
    }

    function getAgentReputationConfig(address _agent) public view returns (uint scoreMultiplier, uint baseSupplyOrBorrowRatio) {
        scoreMultiplier = agentsReputationScores[_agent].scoreMultiplier;
        baseSupplyOrBorrowRatio = agentsReputationScores[_agent].baseSupplyOrBorrowRatio;
    }

    /**
     * @dev Supply an amount of collateral asset from `from` to dst
     */
    function supplyCollateral(address from, address dst, uint128 amount) internal {
        console.log('->supplyCollateral()=>');
        console.log('Supplied collateral:', amount / 1e18);

        amount = safe128(doTransferIn(collateralConfig.asset, from, amount));

        console.log('Existing collateral:', totalCollateralSupply / 1e18);
        totalCollateralSupply += amount;
        console.log('New collateral:', totalCollateralSupply / 1e18);

        //@audit why supply cap? do we still need this for a single collateral market?
        if (totalCollateralSupply > collateralConfig.supplyCap) revert SupplyCapExceeded(collateralConfig.supplyCap, totalCollateralSupply);

        uint128 dstCollateral = agentCollateralSupply[dst];
        uint128 dstCollateralNew = dstCollateral + amount;
        console.log('Borrower existing collateral:', dstCollateral / 1e18);
        console.log('Borrower new collateral:', dstCollateralNew / 1e18);

        agentCollateralSupply[dst] = dstCollateralNew;

        // updateAssetsIn(dst, assetInfo, dstCollateral, dstCollateralNew);

        emit SupplyCollateral(from, dst, amount);
    }

    // =============== Withdraw either Base or Collateral ===============
    /**
     * @notice Withdraw an amount of asset from the protocol
     * @param asset The asset to withdraw
     * @param amount The quantity to withdraw
     * @param agentId Registered agent ID
     */
    function withdraw(address asset, uint amount, uint256 agentId) override external {
        return withdrawInternal(msg.sender, msg.sender, msg.sender, asset, amount, agentId);
    }

    /**
     * @notice Withdraw an amount of asset to `to`
     * @param to The recipient address
     * @param asset The asset to withdraw
     * @param amount The quantity to withdraw
     * @param agentId Registered agent ID
     */
    function withdrawTo(address to, address asset, uint amount, uint256 agentId) override external {
        return withdrawInternal(msg.sender, msg.sender, to, asset, amount, agentId);
    }

    /**
     * @notice Withdraw an amount of asset from src to `to`, if allowed
     * @param src The sender address
     * @param to The recipient address
     * @param asset The asset to withdraw
     * @param amount The quantity to withdraw
     * @param agentId Registered agent ID
     */
    function withdrawFrom(address src, address to, address asset, uint amount, uint256 agentId) override external {
        return withdrawInternal(msg.sender, src, to, asset, amount, agentId);
    }

    /**
     * @dev Withdraw either collateral or base asset, depending on the asset, if operator is allowed
     * @dev Note: Specifying an `amount` of uint256.max will withdraw all of `src`'s accrued base balance
     */
    function withdrawInternal(address operator, address src, address to, address asset, uint amount, uint256 agentId) internal nonReentrant {
        if (isWithdrawPaused()) revert Paused();
        if (!hasPermission(src, operator)) revert Unauthorized();

        if (asset == baseToken) {
            if (amount == type(uint256).max) {
                amount = balanceOf(src);
            }

            return withdrawBase(src, to, amount, agentId);
        }
        
        if (asset == collateralConfig.asset) {
            return withdrawCollateral(src, to, asset, safe128(amount));
        }

        revert UnmatchedTokenWithdraw(asset);
    }

    /**
     * @dev Withdraw an amount of base asset from src to `to`, borrowing if possible/necessary
     */
    function withdrawBase(address src, address to, uint256 amount, uint256 agentId) internal {
        accrueInterestInternal();
        accrueAgentRepScore(src);

        console.log('\n->withdrawBase()=>');
        console.log('Requested withdraw amount:', amount / 1e6);

        AgentBasic memory srcUser = agentBasic[src];
        int104 srcPrincipal = srcUser.principal;
        int256 srcBalance = presentValue(srcPrincipal) - signed256(amount);
        int104 srcPrincipalNew = principalValue(srcBalance);

        console.log('Old principal:', srcPrincipal);
        console.log('presentValue(srcPrincipal):', presentValue(srcPrincipal));
        console.log('New balance:', srcBalance);
        console.log('New principal:', srcPrincipalNew);

        (uint104 withdrawAmount, uint104 borrowAmount) = withdrawAndBorrowAmount(srcPrincipal, srcPrincipalNew);
        console.log('withdrawAmount:', withdrawAmount);
        console.log('borrowAmount:', borrowAmount);

        if (srcBalance < 0) {
            updateAgentRepConfig(src, uint256(-srcBalance), true);
        }

        totalSupplyBase -= withdrawAmount;
        totalBorrowBase += borrowAmount;
        console.log('totalSupplyBase:', totalSupplyBase / 1e6);
        console.log('totalBorrowBase:', totalBorrowBase / 1e6);

        updateBasePrincipal(src, srcUser, srcPrincipalNew);

        if (srcBalance < 0) {
            _requireAgentIsRegistered(agentId);
            _requireAtLeastMinDebt(uint256(-srcBalance));

            if (!isBorrowCollateralized(src)) revert NotCollateralized();
        }

        doTransferOut(baseToken, to, amount);

        emit Withdraw(src, to, amount);

        if (withdrawAmount > 0) {
            emit Transfer(src, address(0), presentValueSupply(baseSupplyIndex, withdrawAmount));
        }
    }

    /**
     * @dev Withdraw an amount of collateral asset from src to `to`
     */
    function withdrawCollateral(address src, address to, address asset, uint128 amount) internal {
        uint128 srcCollateral = agentCollateralSupply[src];
        uint128 srcCollateralNew = srcCollateral - amount;

        totalCollateralSupply -= amount;
        agentCollateralSupply[src] = srcCollateralNew;

        // CollateralInfo memory assetInfo = getCollateralInfo();
        // updateAssetsIn(src, assetInfo, srcCollateral, srcCollateralNew);

        // Note: no accrue interest, BorrowCF < LiquidationCF covers small changes
        if (!isBorrowCollateralized(src)) revert NotCollateralized();

        doTransferOut(asset, to, amount);

        emit WithdrawCollateral(src, to, asset, amount);
    }

    // =============== Liquidation Functions ===============

    /**
     * @notice Buy collateral from the protocol using base tokens, increasing protocol reserves
       A minimum collateral amount should be specified to indicate the maximum slippage acceptable for the buyer.
     * @param minAmount The minimum amount of collateral tokens that should be received by the buyer
     * @param baseAmount The amount of base tokens used to buy the collateral
     * @param recipient The recipient address
     */
    function buyCollateral(uint minAmount, uint baseAmount, address recipient) override external nonReentrant {
        if (isBuyPaused()) revert Paused();

        int reserves = getReserves();
        if (reserves >= 0 && uint(reserves) >= targetReserves) revert NotForSale();

        // Note: Re-entrancy can skip the reserves check above on a second buyCollateral call.
        baseAmount = doTransferIn(baseToken, msg.sender, baseAmount);

        uint collateralAmount = quoteCollateral(collateralConfig.asset, baseAmount);
        if (collateralAmount < minAmount) revert TooMuchSlippage();
        if (collateralAmount > getCollateralReserves()) revert InsufficientReserves();

        // Note: Pre-transfer hook can re-enter buyCollateral with a stale collateral ERC20 balance.
        //  Assets should not be listed which allow re-entry from pre-transfer now, as too much collateral could be bought.
        //  This is also a problem if quoteCollateral derives its discount from the collateral ERC20 balance.
        doTransferOut(collateralConfig.asset, recipient, safe128(collateralAmount));

        emit BuyCollateral(msg.sender, collateralConfig.asset, baseAmount, collateralAmount);
    }

    /**
     * @notice Absorb a list of underwater accounts onto the protocol balance sheet
     * @param absorber The recipient of the incentive paid to the caller of absorb
     * @param accounts The list of underwater accounts to absorb
     */
    function absorb(address absorber, address[] calldata accounts) override external {
        if (isAbsorbPaused()) revert Paused();

        uint startGas = gasleft();
        accrueInterestInternal();
        for (uint i = 0; i < accounts.length; ) {
            absorbInternal(absorber, accounts[i]);

            // reset existing reputation score and configs
            delete agentsReputationScores[accounts[i]];

            unchecked { i++; }
        }
        uint gasUsed = startGas - gasleft();

        // Note: liquidator points are an imperfect tool for governance,
        //  to be used while evaluating strategies for incentivizing absorption.
        // Using gas price instead of base fee would more accurately reflect spend,
        //  but is also subject to abuse if refunds were to be given automatically.
        LiquidatorPoints memory points = liquidatorPoints[absorber];
        points.numAbsorbs++;
        points.numAbsorbed += safe64(accounts.length);
        points.approxSpend += safe128(gasUsed * block.basefee);
        liquidatorPoints[absorber] = points;
    }

    /**
     * @dev Transfer user's collateral and debt to the protocol itself.
     */
    function absorbInternal(address absorber, address account) internal {
        if (!isLiquidatable(account)) revert NotLiquidatable();

        AgentBasic memory accountUser = agentBasic[account];
        int104 oldPrincipal = accountUser.principal;
        int256 oldBalance = presentValue(oldPrincipal);

        uint256 basePrice = getPrice(baseTokenPriceFeed);

        CollateralInfo memory assetInfo = getCollateralInfo();
        address asset = assetInfo.asset;
        uint128 seizeAmount = agentCollateralSupply[account];
        agentCollateralSupply[account] = 0;
        totalCollateralSupply -= seizeAmount;

        uint256 value = mulPrice(seizeAmount, getPrice(assetInfo.priceFeed), assetInfo.scale);
        uint256 deltaValue = mulFactor(value, assetInfo.liquidationFactor);

        emit AbsorbCollateral(absorber, account, asset, seizeAmount, value);

        uint256 deltaBalance = divPrice(deltaValue, basePrice, uint64(baseScale));
        int256 newBalance = oldBalance + signed256(deltaBalance);
        // New balance will not be negative, all excess debt absorbed by reserves
        if (newBalance < 0) {
            newBalance = 0;
        }

        int104 newPrincipal = principalValue(newBalance);
        updateBasePrincipal(account, accountUser, newPrincipal);

        (uint104 repayAmount, uint104 supplyAmount) = repayAndSupplyAmount(oldPrincipal, newPrincipal);

        // Reserves are decreased by increasing total supply and decreasing borrows
        //  the amount of debt repaid by reserves is `newBalance - oldBalance`
        totalSupplyBase += supplyAmount;
        totalBorrowBase -= repayAmount;

        uint256 basePaidOut = unsigned256(newBalance - oldBalance);
        uint256 valueOfBasePaidOut = mulPrice(basePaidOut, basePrice, uint64(baseScale));
        emit AbsorbDebt(absorber, account, basePaidOut, valueOfBasePaidOut);

        if (newPrincipal > 0) {
            emit Transfer(address(0), account, presentValueSupply(baseSupplyIndex, unsigned104(newPrincipal)));
        }
    }

    // =============== ERC-20 Like Functions ===============
    /**
     * @notice ERC20 transfer an amount of base token to dst
     * @param dst The recipient address
     * @param amount The quantity to transfer
     * @return true
     */
    function transfer(address dst, uint amount) override external returns (bool) {
        transferInternal(msg.sender, msg.sender, dst, baseToken, amount);
        return true;
    }

    /**
     * @notice ERC20 transfer an amount of base token from src to dst, if allowed
     * @param src The sender address
     * @param dst The recipient address
     * @param amount The quantity to transfer
     * @return true
     */
    function transferFrom(address src, address dst, uint amount) override external returns (bool) {
        transferInternal(msg.sender, src, dst, baseToken, amount);
        return true;
    }

    /**
     * @notice Transfer an amount of asset to dst
     * @param dst The recipient address
     * @param asset The asset to transfer
     * @param amount The quantity to transfer
     */
    function transferAsset(address dst, address asset, uint amount) override external {
        return transferInternal(msg.sender, msg.sender, dst, asset, amount);
    }

    /**
     * @notice Transfer an amount of asset from src to dst, if allowed
     * @param src The sender address
     * @param dst The recipient address
     * @param asset The asset to transfer
     * @param amount The quantity to transfer
     */
    function transferAssetFrom(address src, address dst, address asset, uint amount) override external {
        return transferInternal(msg.sender, src, dst, asset, amount);
    }

    /**
     * @dev Transfer either collateral or base asset, depending on the asset, if operator is allowed
     * @dev Note: Specifying an `amount` of uint256.max will transfer all of `src`'s accrued base balance
     */
    function transferInternal(address operator, address src, address dst, address asset, uint amount) internal nonReentrant {
        if (isTransferPaused()) revert Paused();
        if (!hasPermission(src, operator)) revert Unauthorized();
        if (src == dst) revert NoSelfTransfer();

        if (asset == baseToken) {
            if (amount == type(uint256).max) {
                amount = balanceOf(src);
            }
            return transferBase(src, dst, amount);
        } else {
            return transferCollateral(src, dst, asset, safe128(amount));
        }
    }

    /**
     * @dev Transfer an amount of base asset from src to dst, borrowing if possible/necessary
     */
    function transferBase(address src, address dst, uint256 amount) internal {
        accrueInterestInternal();

        AgentBasic memory srcUser = agentBasic[src];
        AgentBasic memory dstUser = agentBasic[dst];

        int104 srcPrincipal = srcUser.principal;
        int104 dstPrincipal = dstUser.principal;
        int256 srcBalance = presentValue(srcPrincipal) - signed256(amount);
        int256 dstBalance = presentValue(dstPrincipal) + signed256(amount);
        int104 srcPrincipalNew = principalValue(srcBalance);
        int104 dstPrincipalNew = principalValue(dstBalance);

        (uint104 withdrawAmount, uint104 borrowAmount) = withdrawAndBorrowAmount(srcPrincipal, srcPrincipalNew);
        (uint104 repayAmount, uint104 supplyAmount) = repayAndSupplyAmount(dstPrincipal, dstPrincipalNew);

        // Note: Instead of `total += addAmount - subAmount` to avoid underflow errors.
        totalSupplyBase = totalSupplyBase + supplyAmount - withdrawAmount;
        totalBorrowBase = totalBorrowBase + borrowAmount - repayAmount;

        updateBasePrincipal(src, srcUser, srcPrincipalNew);
        updateBasePrincipal(dst, dstUser, dstPrincipalNew);

        if (srcBalance < 0) {
            if (uint256(-srcBalance) < baseBorrowMin) revert BorrowTooSmall(uint256(-srcBalance));
            if (!isBorrowCollateralized(src)) revert NotCollateralized();
        }

        if (withdrawAmount > 0) {
            emit Transfer(src, address(0), presentValueSupply(baseSupplyIndex, withdrawAmount));
        }

        if (supplyAmount > 0) {
            emit Transfer(address(0), dst, presentValueSupply(baseSupplyIndex, supplyAmount));
        }
    }

    /**
     * @dev Transfer an amount of collateral asset from src to dst
     */
    function transferCollateral(address src, address dst, address asset, uint128 amount) internal {
        uint128 srcCollateral = agentCollateralSupply[src];
        uint128 dstCollateral = agentCollateralSupply[dst];
        uint128 srcCollateralNew = srcCollateral - amount;
        uint128 dstCollateralNew = dstCollateral + amount;

        agentCollateralSupply[src] = srcCollateralNew;
        agentCollateralSupply[dst] = dstCollateralNew;

        // CollateralInfo memory assetInfo = getCollateralInfo();
        // updateAssetsIn(src, assetInfo, srcCollateral, srcCollateralNew);
        // updateAssetsIn(dst, assetInfo, dstCollateral, dstCollateralNew);

        // Note: no accrue interest, BorrowCF < LiquidationCF covers small changes
        if (!isBorrowCollateralized(src)) revert NotCollateralized();

        emit TransferCollateral(src, dst, asset, amount);
    }


    // =============== Interest/Reward Functions ===============
    /**
     * @notice Accrue interest and rewards for an account
     **/
    function accrueAccount(address account) override external {
        console.log('\n->accrueAccount()=>');
        accrueInterestInternal();
        AgentBasic memory basic = agentBasic[account];
        updateBasePrincipal(account, basic, basic.principal);
    }

    /**
     * @dev Accrue interest (and rewards) in base token supply and borrows
     **/
    function accrueInterestInternal() internal {
        console.log('\n->accrueInterestInternal()=>');
        uint40 now_ = getNowInternal();
        uint timeElapsed = uint256(now_ - lastAccrualTime);
        console.log('timeElapsed:', timeElapsed);

        if (timeElapsed > 0) {
            (baseSupplyIndex, baseBorrowIndex) = accruedInterestIndices(timeElapsed);
            // console.log('baseSupplyIndex:', baseSupplyIndex);
            // console.log('baseBorrowIndex:', baseBorrowIndex);
            // console.log('baseMinForRewards:', baseMinForRewards);
            // console.log('totalSupplyBase:', totalSupplyBase / 1e6);
            // console.log('totalBorrowBase:', totalBorrowBase / 1e6);
            // console.log('baseTrackingSupplySpeed:', baseTrackingSupplySpeed);


            if (totalSupplyBase >= baseMinForRewards) {
                trackingSupplyIndex += safe64(divBaseWei(baseTrackingSupplySpeed * timeElapsed, totalSupplyBase));
                console.log('trackingSupplyIndex:', trackingSupplyIndex);
            }

            if (totalBorrowBase >= baseMinForRewards) {
                trackingBorrowIndex += safe64(divBaseWei(baseTrackingBorrowSpeed * timeElapsed, totalBorrowBase));
                console.log('trackingBorrowIndex:', trackingBorrowIndex);
            }

            lastAccrualTime = now_;
        }
        console.log('\n');
    }

    // =============== Common Internal/Private Functions ===============

    /**
     * @dev Write updated principal to store and tracking participation
     */
    function updateBasePrincipal(address account, AgentBasic memory basic, int104 principalNew) internal {
        // console.log('\n->updateBasePrincipal()=>');
        // console.log('principalOld:', basic.principal);
        // console.log('principalNew:', principalNew);
        // console.log('trackingSupplyIndex:', trackingSupplyIndex);
        // console.log('trackingBorrowIndex:', trackingBorrowIndex);
        // console.log('trackingIndexScale:', trackingIndexScale);
        // console.log('accrualDescaleFactor:', accrualDescaleFactor);
        // console.log('basic.baseTrackingIndex(old):', basic.baseTrackingIndex);
        // console.log('basic.baseTrackingAccrued(old):', basic.baseTrackingAccrued);

        int104 principalOld = basic.principal;
        basic.principal = principalNew;

        if (principalOld >= 0) {
            uint indexDelta = uint256(trackingSupplyIndex - basic.baseTrackingIndex);
            basic.baseTrackingAccrued += safe64(uint104(principalOld) * indexDelta / trackingIndexScale / accrualDescaleFactor);

            console.log('indexDelta:', indexDelta);
        } else {
            uint indexDelta = uint256(trackingBorrowIndex - basic.baseTrackingIndex);
            basic.baseTrackingAccrued += safe64(uint104(-principalOld) * indexDelta / trackingIndexScale / accrualDescaleFactor);

            console.log('indexDelta:', indexDelta);
        }

        if (principalNew >= 0) {
            basic.baseTrackingIndex = trackingSupplyIndex;
        } else {
            basic.baseTrackingIndex = trackingBorrowIndex;
        }

        console.log('basic.baseTrackingAccrued(new):', basic.baseTrackingAccrued);
        console.log('basic.baseTrackingIndex(new):', basic.baseTrackingIndex);

        agentBasic[account] = basic;
    }

    /**
     * @dev Safe ERC20 transfer in and returns the final amount transferred (taking into account any fees)
     * @dev Note: Safely handles non-standard ERC-20 tokens that do not return a value. See here: https://medium.com/coinmonks/missing-return-value-bug-at-least-130-tokens-affected-d67bf08521ca
     */
    function doTransferIn(address asset, address from, uint amount) internal returns (uint) {
        uint256 preTransferBalance = IERC20NonStandard(asset).balanceOf(address(this));
        IERC20NonStandard(asset).transferFrom(from, address(this), amount);
        bool success;
        assembly ("memory-safe") {
            switch returndatasize()
                case 0 {                       // This is a non-standard ERC-20
                    success := not(0)          // set success to true
                }
                case 32 {                      // This is a compliant ERC-20
                    returndatacopy(0, 0, 32)
                    success := mload(0)        // Set `success = returndata` of override external call
                }
                default {                      // This is an excessively non-compliant ERC-20, revert.
                    revert(0, 0)
                }
        }
        if (!success) revert TransferInFailed();
        return IERC20NonStandard(asset).balanceOf(address(this)) - preTransferBalance;
    }

    /**
     * @dev Safe ERC20 transfer out
     * @dev Note: Safely handles non-standard ERC-20 tokens that do not return a value. See here: https://medium.com/coinmonks/missing-return-value-bug-at-least-130-tokens-affected-d67bf08521ca
     */
    function doTransferOut(address asset, address to, uint amount) internal {
        IERC20NonStandard(asset).transfer(to, amount);
        bool success;
        assembly ("memory-safe") {
            switch returndatasize()
                case 0 {                       // This is a non-standard ERC-20
                    success := not(0)          // set success to true
                }
                case 32 {                      // This is a compliant ERC-20
                    returndatacopy(0, 0, 32)
                    success := mload(0)        // Set `success = returndata` of override external call
                }
                default {                      // This is an excessively non-compliant ERC-20, revert.
                    revert(0, 0)
                }
        }
        if (!success) revert TransferOutFailed();
    }

    /********************************************* READ-ONLY FUNCTIONS *********************************************/

    // --- 'Require' wrapper functions ---

    /**
     * @dev Checks whether `msg.sender` is allowed to manage `owner`'s all agents, or `_agentId`
     * @param _agentId Agent ID to check
     *
     * Requirements:
     * - `_agentId` must exists.
     */
    function _requireAgentIsRegistered(uint _agentId) internal view {
        if (!IIdentityRegistry(identityRegistry).isOwnerOrApproved(msg.sender, _agentId)) revert AgentNotRegistered(_agentId);
    }

    /**
     * @dev Checks whether `_debt` is greater than or equal to `baseBorrowMin`
     * @param _debt Debt value to check
     *
     * Requirements:
     * - `_debt` must be greater than or equal to `baseBorrowMin`.
     */
    function _requireAtLeastMinDebt(uint _debt) internal view {
        if (_debt < baseBorrowMin) revert BorrowTooSmall(_debt);
    }


    function _debtAfterProtocolFeeAndDiscount(uint _totalDebtWithInterest, address _account) internal view returns (uint totalDebt) {
        totalDebt = _totalDebtWithInterest + _calculateProtocolFeeAfterDiscount(_totalDebtWithInterest, _account);
    }

    function _calculateProtocolFeeAfterDiscount(uint _totalDebtWithInterest, address _account) internal view returns (uint totalFee) {
        (uint score,) = getAgentReputationScore(_account);
        if (score > FACTOR_SCALE) {
            // max score is 1 during discount calculation
            score = FACTOR_SCALE;
        }

        // divide by `FACTOR_SCALE` to avoid excessive precision 
        // totalFee scaling factor is base token's decimals 
        totalFee = (_totalDebtWithInterest * protocolFeeInPct) / FACTOR_SCALE;

        // divide by `FACTOR_SCALE` to avoid excessive precision 
        uint discount = (totalFee * score * maxDiscountInPct) / FACTOR_SCALE / FACTOR_SCALE;

        console.log('\n->_calculateProtocolFeeAfterDiscount()=>');
        console.log('Rep score:', score);
        console.log('totalFee(beforeDiscount):', totalFee);
        console.log('discount:', discount);
        console.log('totalFee(afterDiscount):', totalFee - discount);

        totalFee -= discount;
    }

    /**
     * @return The current timestamp
     **/
    function getNowInternal() virtual internal view returns (uint40) {
        if (block.timestamp >= 2**40) revert TimestampTooLarge();
        return uint40(block.timestamp);
    }

    /**
     * @dev Calculate accrued interest indices for base token supply and borrows
     **/
    function accruedInterestIndices(uint timeElapsed) internal view returns (uint64, uint64) {
        uint64 baseSupplyIndex_ = baseSupplyIndex;
        uint64 baseBorrowIndex_ = baseBorrowIndex;
        if (timeElapsed > 0) {
            uint utilization = getUtilization();
            uint supplyRate = getSupplyRate(utilization);
            uint borrowRate = getBorrowRate(utilization);
            baseSupplyIndex_ += safe64(mulFactor(baseSupplyIndex_, supplyRate * timeElapsed));
            baseBorrowIndex_ += safe64(mulFactor(baseBorrowIndex_, borrowRate * timeElapsed));

            console.log('\n->accruedInterestIndices()=>');
            console.log('baseSupplyIndex:', baseSupplyIndex);
            console.log('baseBorrowIndex:', baseBorrowIndex);
            console.log('utilization:', utilization);
            console.log('supplyRate:', supplyRate);
            console.log('borrowRate:', borrowRate);
            console.log('timeElapsed:', timeElapsed);
            console.log('baseSupplyIndex_:', baseSupplyIndex_);
            console.log('baseBorrowIndex_:', baseBorrowIndex_);
            console.log('\n');
        }

        return (baseSupplyIndex_, baseBorrowIndex_);
    }

    /**
     * @dev The change in principal broken into repay and supply amounts
     */
    function repayAndSupplyAmount(int104 oldPrincipal, int104 newPrincipal) internal pure returns (uint104, uint104) {
        console.log('\n->repayAndSupplyAmount()=>');
        console.log('oldPrincipal:', oldPrincipal / 1e6);
        console.log('newPrincipal:', newPrincipal / 1e6);

        // If the new principal is less than the old principal, then no amount has been repaid or supplied
        // in case 0 base token has been supplied for an existing borrower 
        if (newPrincipal < oldPrincipal) return (0, 0);

        if (newPrincipal <= 0) {
            return (uint104(newPrincipal - oldPrincipal), 0);
        } else if (oldPrincipal >= 0) {
            return (0, uint104(newPrincipal - oldPrincipal));
        } else {
            return (uint104(-oldPrincipal), uint104(newPrincipal));
        }
    }

    /**
     * @dev Checks and gets the packed asset info for storage
     */
    // function getPackedAssetInternal(AssetConfig[] memory assetConfigs, uint i) internal view returns (uint256, uint256) {
    //     AssetConfig memory assetConfig;
    //     if (i < assetConfigs.length) {
    //         assembly {
    //             assetConfig := mload(add(add(assetConfigs, 0x20), mul(i, 0x20)))
    //         }
    //     } else {
    //         return (0, 0);
    //     }

    //     address asset = assetConfig.asset;
    //     address priceFeed = assetConfig.priceFeed;
    //     uint8 decimals_ = assetConfig.decimals;

    //     // Short-circuit if asset is nil
    //     if (asset == address(0)) {
    //         return (0, 0);
    //     }

    //     // Sanity check price feed and asset decimals
    //     if (IPriceFeed(priceFeed).decimals() != PRICE_FEED_DECIMALS) revert BadDecimals();
    //     if (IERC20NonStandard(asset).decimals() != decimals_) revert BadDecimals();

    //     // Ensure collateral factors are within range
    //     if (assetConfig.borrowCollateralFactor >= assetConfig.liquidateCollateralFactor) revert BorrowCFTooLarge();
    //     if (assetConfig.liquidateCollateralFactor > MAX_COLLATERAL_FACTOR) revert LiquidateCFTooLarge();

    //     unchecked {
    //         // Keep 4 decimals for each factor
    //         uint64 descale = FACTOR_SCALE / 1e4;
    //         uint16 borrowCollateralFactor = uint16(assetConfig.borrowCollateralFactor / descale);
    //         uint16 liquidateCollateralFactor = uint16(assetConfig.liquidateCollateralFactor / descale);
    //         uint16 liquidationFactor = uint16(assetConfig.liquidationFactor / descale);

    //         // Be nice and check descaled values are still within range
    //         if (borrowCollateralFactor >= liquidateCollateralFactor) revert BorrowCFTooLarge();

    //         // Keep whole units of asset for supply cap
    //         uint64 supplyCap = uint64(assetConfig.supplyCap / (10 ** decimals_));

    //         uint256 word_a = (uint160(asset) << 0 |
    //                           uint256(borrowCollateralFactor) << 160 |
    //                           uint256(liquidateCollateralFactor) << 176 |
    //                           uint256(liquidationFactor) << 192);
    //         uint256 word_b = (uint160(priceFeed) << 0 |
    //                           uint256(decimals_) << 160 |
    //                           uint256(supplyCap) << 168);

    //         return (word_a, word_b);
    //     }
    // }

    /**
     * @dev Get accrued interest indices for base token supply and borrows
     **/
    function getAccruedInterestIndices() external view returns (uint64, uint64) {
        return accruedInterestIndices(getNowInternal() - lastAccrualTime);
    }

    /**
     * @notice Get the total number of tokens in circulation
     * @dev Note: uses updated interest indices to calculate
     * @return The supply of tokens
     **/
    function totalSupply() override external view returns (uint256) {
        (uint64 baseSupplyIndex_, ) = accruedInterestIndices(getNowInternal() - lastAccrualTime);
        return presentValueSupply(baseSupplyIndex_, totalSupplyBase);
    }

    /**
     * @notice Get the total amount of debt
     * @dev Note: uses updated interest indices to calculate
     * @return The amount of debt
     **/
    function totalBorrow() override external view returns (uint256) {
        (, uint64 baseBorrowIndex_) = accruedInterestIndices(getNowInternal() - lastAccrualTime);
        return presentValueBorrow(baseBorrowIndex_, totalBorrowBase);
    }

    /**
     * @notice Query the current positive base balance of an account or zero
     * @dev Note: uses updated interest indices to calculate
     * @param account The account whose balance to query
     * @return The present day base balance magnitude of the account, if positive
     */
    function balanceOf(address account) override public view returns (uint256) {
        (uint64 baseSupplyIndex_, ) = accruedInterestIndices(getNowInternal() - lastAccrualTime);
        int104 principal = agentBasic[account].principal;
        return principal > 0 ? presentValueSupply(baseSupplyIndex_, unsigned104(principal)) : 0;
    }

    /**
     * @notice Query the current negative base balance of an account or zero
     * @dev Note: uses updated interest indices to calculate
     * @param account The account whose balance to query
     * @return The present day base balance magnitude of the account, if negative
     */
    function borrowBalanceOf(address account) override public view returns (uint256) {
        (, uint64 baseBorrowIndex_) = accruedInterestIndices(getNowInternal() - lastAccrualTime);
        int104 principal = agentBasic[account].principal;
        return principal < 0 ? presentValueBorrow(baseBorrowIndex_, unsigned104(-principal)) : 0;
    }

    /**
     * @notice Query the current negative base balance of an account or zero
     * @dev Note: uses protocol fee to calculate
     * @param _account The account whose balance to query
     * @return The present day base balance magnitude of the account + protocol fee, if negative
     */
    function debtAfterProtocolFeeAndDiscount(address _account) override public view returns (uint) {
        return _debtAfterProtocolFeeAndDiscount(borrowBalanceOf(_account), _account);
    }

    function debtAfterProtocolFeeAndDiscount(uint _debt, address _account) override public view returns (uint) {
        return _debtAfterProtocolFeeAndDiscount(_debt, _account);
    }

    /**
     * @notice Get collateral asset info
     * @return The collateral info object
     */
    function getCollateralInfo() override public view returns (CollateralInfo memory) {
        return CollateralInfo({
            asset: collateralConfig.asset,
            priceFeed: collateralConfig.priceFeed,
            scale: uint64(10 ** collateralConfig.decimals),
            borrowCollateralFactor: collateralConfig.borrowCollateralFactor,
            liquidateCollateralFactor: collateralConfig.liquidateCollateralFactor,
            liquidationFactor: collateralConfig.liquidationFactor,
            supplyCap: collateralConfig.supplyCap
         });
    }

    /**
     * @dev Note: Does not accrue interest first
     * @param utilization The utilization to check the supply rate for
     * @return The per second supply rate at `utilization`
     */
    function getSupplyRate(uint utilization) override public view returns (uint64) {
        if (utilization <= supplyKink) {
            // interestRateBase + interestRateSlopeLow * utilization
            return safe64(supplyPerSecondInterestRateBase + mulFactor(supplyPerSecondInterestRateSlopeLow, utilization));
        } else {
            // interestRateBase + interestRateSlopeLow * kink + interestRateSlopeHigh * (utilization - kink)
            return safe64(supplyPerSecondInterestRateBase + mulFactor(supplyPerSecondInterestRateSlopeLow, supplyKink) + mulFactor(supplyPerSecondInterestRateSlopeHigh, (utilization - supplyKink)));
        }
    }

    /**
     * @dev Note: Does not accrue interest first
     * @param utilization The utilization to check the borrow rate for
     * @return The per second borrow rate at `utilization`
     */
    function getBorrowRate(uint utilization) override public view returns (uint64) {
        if (utilization <= borrowKink) {
            // interestRateBase + interestRateSlopeLow * utilization
            return safe64(borrowPerSecondInterestRateBase + mulFactor(borrowPerSecondInterestRateSlopeLow, utilization));
        } else {
            // interestRateBase + interestRateSlopeLow * kink + interestRateSlopeHigh * (utilization - kink)
            return safe64(borrowPerSecondInterestRateBase + mulFactor(borrowPerSecondInterestRateSlopeLow, borrowKink) + mulFactor(borrowPerSecondInterestRateSlopeHigh, (utilization - borrowKink)));
        }
    }

    /**
     * @dev Note: Does not accrue interest first
     * @return The utilization rate of the base asset
     */
    function getUtilization() override public view returns (uint) {
        uint totalSupply_ = presentValueSupply(baseSupplyIndex, totalSupplyBase);
        uint totalBorrow_ = presentValueBorrow(baseBorrowIndex, totalBorrowBase);

        console.log('\n->getUtilization()=>');
        console.log('totalSupply_:', totalSupply_ / 1e6);
        console.log('totalBorrow_:', totalBorrow_ / 1e6);
        console.log('\n');

        if (totalSupply_ == 0) {
            return 0;
        } else {
            return totalBorrow_ * FACTOR_SCALE / totalSupply_;
        }
    }

    /**
     * @dev Calculate agent reputation score multiplier.
     * @param _isLender Whether the agent is a lender or borrower.
     */
    function calculateRepScoreMultiplier(bool _isLender) override public view returns (uint multiplier) {
        console.log('\n->calculateRepScoreMultiplier()=>');

        // utilizationRate = totalBorrowed / totalSupplied;
        // utilizationRate scaling factor is 1e18 
        uint utilizationRate = getUtilization();
        console.log('utilizationRate:', utilizationRate);
        console.log('_isLender:', _isLender);

        // 1x when utilization rate is 0
        if (utilizationRate == 0) return FACTOR_SCALE;

        uint kink;

        if (_isLender) {
            kink = supplyKink;
        } else {
            kink = borrowKink;
        }

        if (utilizationRate <= kink) {

            // utilizationRatio = utilizationRate / OPTIMAL_UTILIZATION_RATE;
            uint utilizationRatio = (utilizationRate * FACTOR_SCALE) / kink;
            multiplier = utilizationRatio;  // up-to 1x; when utilization rate <= optimal utilization rate;
        } else {

            // excessUtilization = utilizationRate - OPTIMAL_UTILIZATION_RATE;
            uint excessUtilizationRate = utilizationRate - kink;

            // maxExcessUtilization = 1 - OPTIMAL_UTILIZATION_RATE;
            uint maxExcessUtilizationRate = FACTOR_SCALE - kink;

            // excessUtilizationRatio = excessUtilization / maxExcessUtilization;
            // multiply by `FACTOR_SCALE` to maintain precision 
            uint excessUtilizationRatio = (excessUtilizationRate * FACTOR_SCALE) / maxExcessUtilizationRate;
            uint excessMultiplier = excessUtilizationRatio * 2; // up-to 2x; when utilization rate > optimal utilization rate;

            // multiplier = 1x + excessMultiplier; 
            multiplier = FACTOR_SCALE + excessMultiplier;

            console.log('excessUtilizationRate:', excessUtilizationRate);
            console.log('maxExcessUtilizationRate:', maxExcessUtilizationRate);
            console.log('excessUtilizationRatio:', excessUtilizationRatio);
            console.log('excessMultiplier:', excessMultiplier);
        }
        console.log('multiplier:', multiplier);
    }

    /**
     * @notice Get the current price from a feed
     * @param priceFeed The address of a price feed
     * @return The price, scaled by `PRICE_SCALE`
     */
    function getPrice(address priceFeed) override public view returns (uint256) {
        (, int price, , , ) = IPriceFeed(priceFeed).latestRoundData();
        if (price <= 0) revert BadPrice();
        return uint256(price);
    }

    /**
     * @notice Gets the total balance of protocol collateral reserve for a collateral
     * @dev Note: Reverts if collateral reserve are somehow negative, which should not be possible
     */
    function getCollateralReserves() override public view returns (uint) {
        return IERC20NonStandard(collateralConfig.asset).balanceOf(address(this)) - totalCollateralSupply;
    }

    /**
     * @notice Gets the total amount of protocol reserves of the base asset
     */
    function getReserves() override public view returns (int) {
        (uint64 baseSupplyIndex_, uint64 baseBorrowIndex_) = accruedInterestIndices(getNowInternal() - lastAccrualTime);
        uint balance = IERC20NonStandard(baseToken).balanceOf(address(this));
        uint totalSupply_ = presentValueSupply(baseSupplyIndex_, totalSupplyBase);
        uint totalBorrow_ = presentValueBorrow(baseBorrowIndex_, totalBorrowBase);
        return signed256(balance) - signed256(totalSupply_) + signed256(totalBorrow_);
    }

    /**
     * @notice Check whether an account has enough collateral to borrow
     * @param account The address to check
     * @return Whether the account is minimally collateralized enough to borrow
     */
    function isBorrowCollateralized(address account) override public view returns (bool) {
        console.log('\n->isBorrowCollateralized()=>');
        
        int104 principal = agentBasic[account].principal;

        if (principal >= 0) {
            return true;
        }

        int liquidity = signedMulPrice(     //@audit base token decimals, price decimals, baseScale all should have equal value
            presentValue(principal),
            getPrice(baseTokenPriceFeed),
            uint64(baseScale)
        );

        console.log('principal:', principal / 1e6);
        console.log('presentValue(principal):', presentValue(principal) / 1e6);
        console.log('base token scaling factor:', baseScale);
        console.log('base token price:', getPrice(baseTokenPriceFeed) / 1e6);
        console.log('borrower liquidity(upscaled):', liquidity);

        if (liquidity >= 0) {
            return true;
        }

        CollateralInfo memory collateralInfo = getCollateralInfo();
        uint newAmount = mulPrice(     //@audit collateral decimals, price decimals, collateralScale all should have equal value
            agentCollateralSupply[account],
            getPrice(collateralInfo.priceFeed),
            collateralInfo.scale
        );
        liquidity += signed256(mulFactor(
            newAmount,
            collateralInfo.borrowCollateralFactor
        ));

        console.log('Collateral scaling factor:', collateralInfo.scale);
        console.log('Collateral balance:', agentCollateralSupply[account] / collateralInfo.scale);
        console.log('Collateral price(upscaled):', getPrice(collateralInfo.priceFeed));
        console.log('Collateral newAmount(liquidity in USD):', newAmount / collateralInfo.scale);
        console.log('Collateral borrowCollateralFactor(upscaled):', collateralInfo.borrowCollateralFactor);
        console.log('Collateral liquidity(upscaled):', signed256(mulFactor(
            newAmount,
            collateralInfo.borrowCollateralFactor
        )));

        console.log('borrower new liquidity(upscaled):', liquidity);

        return liquidity >= 0;
    }

    /**
     * @notice Check whether an account has enough collateral to not be liquidated
     * @param account The address to check
     * @return Whether the account is minimally collateralized enough to not be liquidated
     */
    function isLiquidatable(address account) override public view returns (bool) {
        console.log('\n->isAccountLiquidatable()=>');
        int104 principal = agentBasic[account].principal;

        if (principal >= 0) {
            return false;
        }
        int liquidity = signedMulPrice(
            presentValue(principal),
            getPrice(baseTokenPriceFeed),
            uint64(baseScale)
        );

        console.log('borrower liquidity(upscaled):', liquidity);

        if (liquidity >= 0) {
            return false;
        }

        CollateralInfo memory asset = getCollateralInfo();
        uint newAmount = mulPrice(
            agentCollateralSupply[account],
            getPrice(asset.priceFeed),
            asset.scale
        );
        liquidity += signed256(mulFactor(
            newAmount,
            asset.liquidateCollateralFactor
        ));

        console.log('borrower new liquidity(upscaled):', liquidity);

        return liquidity < 0;
    }

    /**
     * @dev The change in principal broken into withdraw and borrow amounts
     */
    function withdrawAndBorrowAmount(int104 oldPrincipal, int104 newPrincipal) internal pure returns (uint104, uint104) {
        // If the new principal is greater than the old principal, then no amount has been withdrawn or borrowed
        if (newPrincipal > oldPrincipal) return (0, 0);

        if (newPrincipal >= 0) {
            return (uint104(oldPrincipal - newPrincipal), 0);
        } else if (oldPrincipal <= 0) {
            return (0, uint104(oldPrincipal - newPrincipal));
        } else {
            return (uint104(oldPrincipal), uint104(-newPrincipal));
        }
    }

    /**
     * @return Whether or not supply actions are paused
     */
    function isSupplyPaused() override public view returns (bool) {
        return toBool(pauseFlags & (uint8(1) << PAUSE_SUPPLY_OFFSET));
    }

    /**
     * @return Whether or not transfer actions are paused
     */
    function isTransferPaused() override public view returns (bool) {
        return toBool(pauseFlags & (uint8(1) << PAUSE_TRANSFER_OFFSET));
    }

    /**
     * @return Whether or not withdraw actions are paused
     */
    function isWithdrawPaused() override public view returns (bool) {
        return toBool(pauseFlags & (uint8(1) << PAUSE_WITHDRAW_OFFSET));
    }

    /**
     * @return Whether or not absorb actions are paused
     */
    function isAbsorbPaused() override public view returns (bool) {
        return toBool(pauseFlags & (uint8(1) << PAUSE_ABSORB_OFFSET));
    }

    /**
     * @return Whether or not buy actions are paused
     */
    function isBuyPaused() override public view returns (bool) {
        return toBool(pauseFlags & (uint8(1) << PAUSE_BUY_OFFSET));
    }

    /**
     * @dev Multiply a number by a factor
     */
    function mulFactor(uint n, uint factor) internal pure returns (uint) {
        return n * factor / FACTOR_SCALE;
    }

    /**
     * @dev Divide a number by an amount of base
     */
    function divBaseWei(uint n, uint baseWei) internal view returns (uint) {
        return n * baseScale / baseWei;
    }

    /**
     * @dev Multiply a `fromScale` quantity by a price, returning a common price quantity
     */
    function mulPrice(uint n, uint price, uint64 fromScale) internal pure returns (uint) {
        return n * price / fromScale;
    }

    /**
     * @dev Multiply a signed `fromScale` quantity by a price, returning a common price quantity
     */
    function signedMulPrice(int n, uint price, uint64 fromScale) internal pure returns (int) {
        return n * signed256(price) / int256(uint256(fromScale));
    }

    /**
     * @dev Divide a common price quantity by a price, returning a `toScale` quantity
     */
    function divPrice(uint n, uint price, uint64 toScale) internal pure returns (uint) {
        return n * toScale / price;
    }

    /**
     * @notice Gets the quote for a collateral asset in exchange for an amount of base asset
     * @param asset The collateral asset to get the quote for
     * @param baseAmount The amount of the base asset to get the quote for
     * @return The quote in terms of the collateral asset
     */
    function quoteCollateral(address asset, uint baseAmount) override public view returns (uint) {
        CollateralInfo memory assetInfo = getCollateralInfo();
        uint256 assetPrice = getPrice(assetInfo.priceFeed);
        // Store front discount is derived from the collateral asset's liquidationFactor and storeFrontPriceFactor
        // discount = storeFrontPriceFactor * (1e18 - liquidationFactor)
        uint256 discountFactor = mulFactor(storeFrontPriceFactor, FACTOR_SCALE - assetInfo.liquidationFactor);
        uint256 assetPriceDiscounted = mulFactor(assetPrice, FACTOR_SCALE - discountFactor);
        uint256 basePrice = getPrice(baseTokenPriceFeed);
        // # of collateral assets
        // = (TotalValueOfBaseAmount / DiscountedPriceOfCollateralAsset) * assetScale
        // = ((basePrice * baseAmount / baseScale) / assetPriceDiscounted) * assetScale
        return basePrice * baseAmount * assetInfo.scale / assetPriceDiscounted / baseScale;
    }
}