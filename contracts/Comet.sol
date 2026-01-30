// SPDX-License-Identifier: BUSL-1.1
pragma solidity ^0.8.20;

import "@openzeppelin/contracts/utils/Context.sol";

import "./Errors.sol";
import "./interfaces/CometMainInterface.sol";
import "./interfaces/IERC20NonStandard.sol";
import "./interfaces/IPriceFeed.sol";
import "./ERC-8004/interfaces/IIdentityRegistry.sol";

/**
 * @title Compound's Comet Contract
 * @notice An efficient monolithic money market protocol
 * @author Compound
 */
contract Comet is CometMainInterface, Context {
    /// @notice The major version of this contract
    string public override constant version = "1";

    /// @dev The ERC20 name for wrapped base token
    string public override name;

    /// @dev The ERC20 symbol for wrapped base token
    string public override symbol;

    /** Internal constants **/

    /// @dev The EIP-712 typehash for the contract's domain
    bytes32 internal constant DOMAIN_TYPEHASH = keccak256("EIP712Domain(string name,string version,uint256 chainId,address verifyingContract)");

    /// @dev The EIP-712 typehash for allowBySig Authorization
    bytes32 internal constant AUTHORIZATION_TYPEHASH = keccak256("Authorization(address owner,address manager,bool isAllowed,uint256 nonce,uint256 expiry)");

    /// @dev The highest valid value for s in an ECDSA signature pair (0 < s < secp256k1n ÷ 2 + 1)
    ///  See https://ethereum.github.io/yellowpaper/paper.pdf #307)
    uint internal constant MAX_VALID_ECDSA_S = 0x7FFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF5D576E7357A4501DDFE92F46681B20A0;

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
            name = config.name;
            symbol = config.symbol;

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
     * @dev Pauses/unpauses specific protocol functions for emergency control.
     * @param supplyPaused Boolean for pausing supply actions
     * @param transferPaused Boolean for pausing transfer actions
     * @param withdrawPaused Boolean for pausing withdraw actions
     * @param absorbPaused Boolean for pausing absorb actions
     * @param buyPaused Boolean for pausing buy actions
     *
     * @notice Governor or Pause Guardian only
     * 
     * Emits a {PauseAction} event.
     */
    function pause(
        bool supplyPaused,
        bool transferPaused,
        bool withdrawPaused,
        bool absorbPaused,
        bool buyPaused
    ) override external {
        if (_msgSender() != governor && _msgSender() != pauseGuardian) revert Unauthorized();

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
     * @dev Withdraws base token reserves from the protocol.
     * @param to An address of the receiver of withdrawn reserves
     * @param amount The amount of reserves to be withdrawn from the protocol
     *
     * @notice Governor only
     *
     * Requirements:
     * - Reserves must be sufficient
     * - Amount must be ≤ available reserves
     * 
     * Emits a {WithdrawReserves} event.
     */
    function withdrawReserves(address to, uint amount) override external {
        if (_msgSender() != governor) revert Unauthorized();

        int reserves = getReserves();
        if (reserves < 0 || amount > unsigned256(reserves)) revert InsufficientReserves();

        doTransferOut(baseToken, to, amount);

        emit WithdrawReserves(to, amount);
    }

    /**
     * @dev Sets ERC20 allowance for a manager to handle protocol assets.
     * @param asset The asset that the manager will gain approval of
     * @param manager The account which will be allowed or disallowed
     * @param amount The amount of an asset to approve
     *
     * @notice
     * - Governor only
     * - Note: Setting the `asset` as Comet's address will allow the manager to withdraw from Comet's Comet balance.
     * - Note: For USDT, if there is non-zero prior allowance, it must be reset to 0 first before setting a new value in proposal.
     */
    function approveThis(address manager, address asset, uint amount) override external {
        if (_msgSender() != governor) revert Unauthorized();

        IERC20NonStandard(asset).approve(manager, amount);
    }

    /**
     * @dev Updates the address that receives protocol fees.
     * @param _newRecipient New fee recipient address
     * @notice Governor only
     *
     * Requirements: `_newRecipient` must be a valid address. 
     * 
     * Emits a {ProtocolFeeRecipientUpdated} event.
     */
    function updateProtocolFeeRecipient(address _newRecipient) override external {
        if (_msgSender() != governor) revert Unauthorized();
        if (_newRecipient == address(0)) revert InvalidAddress();

        address oldRecipient = protocolFeeRecipient;
        protocolFeeRecipient = _newRecipient;

        emit ProtocolFeeRecipientUpdated(oldRecipient, _newRecipient);
    }

    /**
     * @dev Transfers accumulated protocol fees to the fee recipient.
     * @notice Governor only
     *
     * Requirements: Accumulated protocol fee must be sufficient
     * 
     * Emits a {ProtocolFeeCollected} event.
     */
    function collectProtocolFee() override external {
        if (_msgSender() != governor) revert Unauthorized();
        if (accumulatedProtocolFee == 0) revert InsufficientAmount();

        uint amount = accumulatedProtocolFee;
        accumulatedProtocolFee = 0;

        doTransferOut(baseToken, protocolFeeRecipient, amount);
        emit ProtocolFeeCollected(amount);
    }

    /********************************************* STATE MUTATING FUNCTIONS( @note PUBLICLY-ACCESSIBLE ) *********************************************/

    /**
     * @notice to deactivate warning!
     */
    receive() external payable {}


    /**
     * @dev Initializes storage variables, can be called from constructor or proxy.
     * Requirements: Storage must not already be initialized.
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

    // =============== Supply either Base Token or Collateral Asset ===============
    
    /**
     * @dev Supply/Repay assets (base token or collateral asset) to the protocol.
     * @param asset Token address (base token or collateral)
     * @param amount Amount to supply/repay (uint256.max to repay all debt)
     * 
     * @notice
     * - can be called by anyone 
     * - pass `type(uint256).max` to repay all debt
     *
     * Requirements:
     * - Supply not paused
     * - Must be base token or collateral asset
     * 
     * Emits a {Supply} event.
     * Emits a {Transfer} event (if base token supplied).
     * Emits a {SupplyCollateral} event (if collateral supplied).
     */
    function supply(address asset, uint amount) override external {
        return supplyInternal(_msgSender(), _msgSender(), _msgSender(), asset, amount);
    }

    /**
     * @dev Supply/Repay assets (base token or collateral asset) to a specific address dst.
     * @param dst The address which will hold the balance
     * @param asset Token address (base token or collateral)
     * @param amount Amount to supply (uint256.max to repay all debt)
     *
     * @notice Same as supply()
     *
     * Requirements: Same as supply()
     * Emits events same as supply().
     */
    function supplyTo(address dst, address asset, uint amount) override external {
        return supplyInternal(_msgSender(), _msgSender(), dst, asset, amount);
    }

    /**
     * @dev Supply/Repay assets (base token or collateral asset) from `from` to dst, if allowed
     * @param from The address from which the asset will be transferred
     * @param dst The address which will hold the balance
     * @param asset Token address (base token or collateral)
     * @param amount Amount to supply (uint256.max to repay all debt)
     *
     * @notice Same as supply()
     *
     * Requirements:
     * - Operator must have permission from `from`
     * - Other requirements same as `supply()` 
     * 
     * Emits events same as supply().
     */
    function supplyFrom(address from, address dst, address asset, uint amount) override external {
        return supplyInternal(_msgSender(), from, dst, asset, amount);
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
        _accrueAgentRepScore(dst);

        AgentBasic memory dstUser = agentBasic[dst];
        int104 dstPrincipal = dstUser.principal;
        uint debtWithInterest = borrowBalanceOf(dst);

        if (debtWithInterest > 0) {
            uint totalProtocolFee = _calculateProtocolFeeAfterDiscount(debtWithInterest, dst);
            // don't charge full protocol fee if full debt is not paid
            if (amount < debtWithInterest + totalProtocolFee) {
                // charge fee proportional to the debt paid
                totalProtocolFee = (totalProtocolFee * amount) / debtWithInterest;
            }

            amount -= totalProtocolFee;
            accumulatedProtocolFee += totalProtocolFee;
        }

        int256 dstBalance = presentValue(dstPrincipal) + signed256(amount);
        int104 dstPrincipalNew = principalValue(dstBalance);

        (uint104 repayAmount, uint104 supplyAmount) = repayAndSupplyAmount(dstPrincipal, dstPrincipalNew);

        if (supplyAmount > 0) {
            updateAgentRepConfig(dst, supplyAmount, true);
        }

        totalSupplyBase += supplyAmount;
        totalBorrowBase -= repayAmount;

        updateBasePrincipal(dst, dstUser, dstPrincipalNew);

        emit Supply(from, dst, amount);

        if (supplyAmount > 0) {
            emit Transfer(address(0), dst, presentValueSupply(baseSupplyIndex, supplyAmount));
        }
    }

    /**
     * @dev Supply an amount of collateral asset from `from` to dst
     */
    function supplyCollateral(address from, address dst, uint128 amount) internal {
        amount = safe128(doTransferIn(collateralConfig.asset, from, amount));
        totalCollateralSupply += amount;

        //@audit why supply cap? do we still need this for a single collateral market?
        if (totalCollateralSupply > collateralConfig.supplyCap) revert SupplyCapExceeded(collateralConfig.supplyCap, totalCollateralSupply);

        uint128 dstCollateral = agentCollateralSupply[dst];
        uint128 dstCollateralNew = dstCollateral + amount;

        agentCollateralSupply[dst] = dstCollateralNew;

        emit SupplyCollateral(from, dst, amount);
    }

    // =============== Withdraw either Base Token or Collateral Asset ===============

    /**
     * @dev Withdraw/Borrow assets (base token or collateral asset) from the protocol.
     * @param asset The asset to withdraw
     * @param amount Amount to withdraw (uint256.max to withdraw all liquidity)
     * @param agentId Registered agent ID for borrowing
     *
     * @notice 
     * - pass `type(uint256).max` to withdraw all accrued base balance
     * - only registered agents can borrow 
     *
     * Requirements:
     * - Withdraw not paused
     * - Must be base token or collateral asset
     * - For borrowing: agent must be registered, borrow ≥ minimum, account must be collateralized
     *
     * Emits a {Withdraw} event.
     * Emits a {WithdrawCollateral} event.
     * Emits a {Transfer} event.
     */
    function withdraw(address asset, uint amount, uint agentId) override external {
        return withdrawInternal(_msgSender(), _msgSender(), _msgSender(), asset, amount, agentId);
    }

    /**
     * @dev Withdraw/Borrow assets (base token or collateral asset) to a specific address.
     * @param to The recipient address
     * @param asset The asset to withdraw
     * @param amount Amount to withdraw (uint256.max to withdraw all liquidity)
     * @param agentId Registered agent ID for borrowing
     *
     * @notice Same as withdraw()
     * Requirements: Same as withdraw()
     * Emits events same as withdraw()
     */
    function withdrawTo(address to, address asset, uint amount, uint agentId) override external {
        return withdrawInternal(_msgSender(), _msgSender(), to, asset, amount, agentId);
    }

    /**
     * @dev Withdraw/Borrow assets (base token or collateral asset) from `src` to `to` (with permission).
     * @param src The source address
     * @param to The recipient address
     * @param asset The asset to withdraw
     * @param amount Amount to withdraw (uint256.max to withdraw all liquidity)
     * @param agentId Registered agent ID for borrowing
     *
     * @notice Same as withdraw()
     *
     * Requirements:
     * - Operator must have permission from the `src`.
     * - Other requirements same as `withdraw()`.
     * 
     * Emits events same as withdraw()
     */
    function withdrawFrom(address src, address to, address asset, uint amount, uint agentId) override external {
        return withdrawInternal(_msgSender(), src, to, asset, amount, agentId);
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
        _accrueAgentRepScore(src);

        AgentBasic memory srcUser = agentBasic[src];
        int104 srcPrincipal = srcUser.principal;
        int256 srcBalance = presentValue(srcPrincipal) - signed256(amount);
        int104 srcPrincipalNew = principalValue(srcBalance);

        (uint104 withdrawAmount, uint104 borrowAmount) = withdrawAndBorrowAmount(srcPrincipal, srcPrincipalNew);

        if (srcBalance < 0) {
            updateAgentRepConfig(src, uint256(-srcBalance), true);
        }

        totalSupplyBase -= withdrawAmount;
        totalBorrowBase += borrowAmount;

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

        // Note: no accrue interest, BorrowCF < LiquidationCF covers small changes
        if (!isBorrowCollateralized(src)) revert NotCollateralized();

        doTransferOut(asset, to, amount);

        emit WithdrawCollateral(src, to, asset, amount);
    }

    // =============== Liquidation Functions ===============
    
    /**
     * @dev Purchase collateral from protocol at a discount during liquidation using base tokens, increasing protocol reserves.
     * @param minAmount The minimum amount of collateral tokens that should be received by the buyer (slippage protection)
     * @param baseAmount The amount of base tokens used to buy the collateral
     * @param recipient The collateral recipient address
     *
     * @notice 
     * - anyone call buy
     * - A minimum collateral amount should be specified to indicate the maximum slippage acceptable for the buyer.
     *
     * Requirements:
     * - Buy not paused
     * - Reserves must be below `targetReserves`
     * - Collateral amount ≥ minAmount (slippage protection)
     * - Sufficient collateral reserves
     * 
     * Emits a {BuyCollateral} event.
     */
    function buyCollateral(uint minAmount, uint baseAmount, address recipient) override external nonReentrant {
        if (isBuyPaused()) revert Paused();

        int reserves = getReserves();
        if (reserves >= 0 && uint(reserves) >= targetReserves) revert NotForSale();

        // Note: Re-entrancy can skip the reserves check above on a second buyCollateral call.
        baseAmount = doTransferIn(baseToken, _msgSender(), baseAmount);

        uint collateralAmount = quoteCollateral(baseAmount);
        if (collateralAmount < minAmount) revert TooMuchSlippage();
        if (collateralAmount > getCollateralReserves()) revert InsufficientReserves();

        // Note: Pre-transfer hook can re-enter buyCollateral with a stale collateral ERC20 balance.
        //  Assets should not be listed which allow re-entry from pre-transfer now, as too much collateral could be bought.
        //  This is also a problem if quoteCollateral derives its discount from the collateral ERC20 balance.
        doTransferOut(collateralConfig.asset, recipient, safe128(collateralAmount));

        emit BuyCollateral(_msgSender(), collateralConfig.asset, baseAmount, collateralAmount);
    }

    /**
     * @dev Absorb a list of underwater accounts onto the protocol balance sheet, transferring collateral/debt to protocol.
     * @param absorber The liquidator address (receives incentives)
     * @param accounts The list of underwater accounts to absorb
     *
     * Requirements:
     * - Absorb not paused
     * - Each account must be liquidatable
     * 
     * Emits a {AbsorbCollateral} event.
     * Emits a {AbsorbDebt} event.
     * Emits a {Transfer} event (if principal remains).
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
     * @dev Approve or disallow `spender` to withdraw, or transfer on sender's behalf
     * @param spender The address to grant/revoke permission
     * @param amount Either type(uint256).max (to allow) or 0 (to disallow)
     * @return Whether or not the approval change succeeded
     * 
     * @notice
     * - Note: this binary approval is unlike most other ERC20 tokens
     * - Note: this grants full approval for spender to manage *all* the owner's assets
     * - amount == type(uint256).max: Grants full permission
     * - amount == 0: Revokes all permission
     * - Any other amount: Reverts with BadAmount()
     *
     * Requirements:
     * - Caller must be the token owner (msg.sender is owner)
     * 
     * Emits a {Approval} event.
     */
    function approve(address spender, uint256 amount) override external returns (bool) {
        if (amount == type(uint256).max) {
            _allowInternal(msg.sender, spender, true);
        } else if (amount == 0) {
            _allowInternal(msg.sender, spender, false);
        } else {
            revert BadAmount();
        }
        return true;
    }

    /**
     * @dev Allow or disallow another address to withdraw, or transfer on sender's behalf.
     * @param manager The account which will be allowed or disallowed
     * @param isAllowed_ Whether to allow or disallow. `true` to allow, `false` to disallow.
     * @notice Consider using `approve()` for ERC20 compatibility
     *
     * Requirements:
     * - Caller must be the token owner (msg.sender is owner)
     * 
     * Emits a {Approval} event.
     */
    function allow(address manager, bool isAllowed_) override external {
        _allowInternal(msg.sender, manager, isAllowed_);
    }

    /**
     * @dev Sets authorization status via EIP-712 signature (meta-transaction) for a manager from a signatory.
     * @param owner The address that signed the signature
     * @param manager The address to authorize (or rescind authorization from)
     * @param isAllowed_ Whether to authorize or rescind authorization from manager
     * @param nonce The next expected nonce value for the signatory
     * @param expiry Expiration time for the signature
     * @param v The recovery byte(27 or 28) of the signature
     * @param r Half of the ECDSA signature pair
     * @param s Half of the ECDSA signature pair
     * 
     * @notice Anyone can call with a valid signature.
     *
     * Requirements:
     * - `s < MAX_VALID_ECDSA_S`
     * - `v == 27 || v == 28`
     * - must be a valid EIP-712 signature
     * - `signatory != address(0)`
     * - `owner == signatory`
     * - `nonce == userNonce[signatory]`
     * - `block.timestamp < expiry`
     *
     * Emits a {Approval} event.
     */
    function allowBySig(
        address owner,
        address manager,
        bool isAllowed_,
        uint256 nonce,
        uint256 expiry,
        uint8 v,
        bytes32 r,
        bytes32 s
    ) override external {
        if (uint256(s) > MAX_VALID_ECDSA_S) revert InvalidValueS();
        // v ∈ {27, 28} (source: https://ethereum.github.io/yellowpaper/paper.pdf #308)
        if (v != 27 && v != 28) revert InvalidValueV();
        
        bytes32 domainSeparator = keccak256(abi.encode(DOMAIN_TYPEHASH, keccak256(bytes(name)), keccak256(bytes(version)), block.chainid, address(this)));
        bytes32 structHash = keccak256(abi.encode(AUTHORIZATION_TYPEHASH, owner, manager, isAllowed_, nonce, expiry));
        bytes32 digest = keccak256(abi.encodePacked("\x19\x01", domainSeparator, structHash));
        address signatory = ecrecover(digest, v, r, s);

        if (signatory == address(0)) revert BadSignatory();
        if (owner != signatory) revert BadSignatory();
        if (nonce != userNonce[signatory]++) revert BadNonce();
        if (block.timestamp >= expiry) revert SignatureExpired();

        _allowInternal(signatory, manager, isAllowed_);
    }
    
    /**
     * @dev ERC20-like transfer of base token.
     * @param dst The recipient address
     * @param amount The amount to transfer
     * @return true
     * @notice Specifying an `amount` of uint256.max will transfer all of `src`'s accrued base balance
     *
     * Requirements:
     * - Transfer not paused
     * - Source ≠ destination
     * - If creating debt: borrow ≥ minimum, account must be collateralized
     * 
     * Emits a {Transfer} event.
     */
    function transfer(address dst, uint amount) override external returns (bool) {
        transferInternal(_msgSender(), _msgSender(), dst, baseToken, amount);
        return true;
    }

    /**
     * @dev ERC20-like transfer of base token from src to dst (with permission).
     * @param src The source address
     * @param dst The recipient address
     * @param amount The amount to transfer
     * @return true
     * @notice Specifying an `amount` of uint256.max will transfer all of `src`'s accrued base balance
     *
     * Requirements:
     * - Operator must have permission from `src`
     * - Other requirements same as transfer()
     * 
     * Emits a {Transfer} event.
     */
    function transferFrom(address src, address dst, uint amount) override external returns (bool) {
        transferInternal(_msgSender(), src, dst, baseToken, amount);
        return true;
    }

    /**
     * @dev ERC20-like transfer of collateral asset.
     * @param dst The recipient address
     * @param asset The collateral asset to transfer
     * @param amount The amount to transfer
     *
     * Requirements:
     * - Transfer not paused
     * - Must be collateral asset
     * - Source account must remain collateralized
     * 
     * Emits a {TransferCollateral} event.
     */
    function transferAsset(address dst, address asset, uint amount) override external {
        return transferInternal(_msgSender(), _msgSender(), dst, asset, amount);
    }

    /**
     * @dev ERC20-like transfer of collateral asset from src to dst (with permission).
     * @param src The source address
     * @param dst The recipient address
     * @param asset The asset to transfer
     * @param amount The amount to transfer
     *
     * Requirements:
     * - Operator must have permission from `src`
     * - Other requirements same as `transferAsset()`
     * 
     * Emits a {TransferCollateral} event.
     */
    function transferAssetFrom(address src, address dst, address asset, uint amount) override external {
        return transferInternal(_msgSender(), src, dst, asset, amount);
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
        }

        if (asset == collateralConfig.asset) {
            return transferCollateral(src, dst, asset, safe128(amount));
        }

        revert UnmatchedTokenWithdraw(asset);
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

    /**
     * @dev Stores the flag marking whether the manager is allowed to act on behalf of owner
     */
    function _allowInternal(address owner, address manager, bool isAllowed_) internal {
        isAllowed[owner][manager] = isAllowed_;
        emit Approval(owner, manager, isAllowed_ ? type(uint256).max : 0);
    }

    // =============== Interest/Reward/Score Functions ===============

    /**
     * @dev Accrue interest and rewards for an agent
     * @param _agent Agent address whose interest and rewards is being accrued
     **/
    function accrueAccount(address _agent) override external {
        accrueInterestInternal();
        AgentBasic memory basic = agentBasic[_agent];
        updateBasePrincipal(_agent, basic, basic.principal);
    }

    /**
     * @dev Accrue reputation score for an agent
     * @param _agent Agent address whose reputation score is being accrued
     **/
    function accrueAgentRepScore(address _agent) override external {
        _accrueAgentRepScore(_agent);
    }

    // =============== Common Internal/Private Functions ===============

    /**
     * @dev Accrue interest (and rewards) in base token supply and borrows
     **/
    function accrueInterestInternal() internal {
        uint40 now_ = getNowInternal();
        uint timeElapsed = uint256(now_ - lastAccrualTime);

        if (timeElapsed > 0) {
            (baseSupplyIndex, baseBorrowIndex) = accruedInterestIndices(timeElapsed);

            if (totalSupplyBase >= baseMinForRewards) {
                trackingSupplyIndex += safe64(divBaseWei(baseTrackingSupplySpeed * timeElapsed, totalSupplyBase));
            }

            if (totalBorrowBase >= baseMinForRewards) {
                trackingBorrowIndex += safe64(divBaseWei(baseTrackingBorrowSpeed * timeElapsed, totalBorrowBase));
            }

            lastAccrualTime = now_;
        }
    }

    /**
     * @dev Write updated principal to store and tracking participation
     */
    function updateBasePrincipal(address account, AgentBasic memory basic, int104 principalNew) internal {
        int104 principalOld = basic.principal;
        basic.principal = principalNew;

        if (principalOld >= 0) {
            uint indexDelta = uint256(trackingSupplyIndex - basic.baseTrackingIndex);
            basic.baseTrackingAccrued += safe64(uint104(principalOld) * indexDelta / trackingIndexScale / accrualDescaleFactor);
        } else {
            uint indexDelta = uint256(trackingBorrowIndex - basic.baseTrackingIndex);
            basic.baseTrackingAccrued += safe64(uint104(-principalOld) * indexDelta / trackingIndexScale / accrualDescaleFactor);
        }

        if (principalNew >= 0) {
            basic.baseTrackingIndex = trackingSupplyIndex;
        } else {
            basic.baseTrackingIndex = trackingBorrowIndex;
        }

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

    // =============== Internal Functions To Track/Calculate Agent Reputation Score/Config ===============
    function _accrueAgentRepScore(address _agent) internal {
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
    }

    /********************************************* Internal VIEW/PURE FUNCTIONS *********************************************/

    // --- 'Require' wrapper functions ---

    /**
     * @dev Checks whether `_msgSender()` is allowed to manage `owner`'s all agents, or `_agentId`
     * @param _agentId Agent ID to check
     *
     * Requirements:
     * - `_agentId` must exists.
     */
    function _requireAgentIsRegistered(uint _agentId) internal view {
        if (!IIdentityRegistry(identityRegistry).isOwnerOrApproved(_msgSender(), _agentId)) revert AgentNotRegistered(_agentId);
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

    /**
     * @return The current timestamp
     **/
    function getNowInternal() virtual internal view returns (uint40) {
        if (block.timestamp >= 2**40) revert TimestampTooLarge();
        return uint40(block.timestamp);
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
     * @dev Calculates agent's accrued reputation score.
     * @param _agent The agent whose reputation score to query
     * @return agentRepScore Agent's accrued reputation score & last accrual time
     *
     * @notice Note: It calculates agent's accrued reputation score & last accrual time but it doesn't persist the data.
     **/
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
        }

        return (baseSupplyIndex_, baseBorrowIndex_);
    }

    /**
     * @dev The change in principal broken into repay and supply amounts
     */
    function repayAndSupplyAmount(int104 oldPrincipal, int104 newPrincipal) internal pure returns (uint104, uint104) {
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

    function _calculateProtocolFeeAfterDiscount(uint _totalDebtWithInterest, address _agent) internal view returns (uint totalFee) {
        (uint score,) = getAgentReputationScore(_agent);
        if (score > FACTOR_SCALE) {
            // max score is 1 during discount calculation
            score = FACTOR_SCALE;
        }

        // divide by `FACTOR_SCALE` to avoid excessive precision 
        // totalFee scaling factor is base token's decimals 
        totalFee = (_totalDebtWithInterest * protocolFeeInPct) / FACTOR_SCALE;

        // divide by `FACTOR_SCALE` to avoid excessive precision 
        uint discount = (totalFee * score * maxDiscountInPct) / FACTOR_SCALE / FACTOR_SCALE;

        totalFee -= discount;
    }

    function _debtAfterProtocolFeeAndDiscount(uint _totalDebtWithInterest, address _agent) internal view returns (uint totalDebt) {
        totalDebt = _totalDebtWithInterest + _calculateProtocolFeeAfterDiscount(_totalDebtWithInterest, _agent);
    }

    /********************************************* Public READ-ONLY FUNCTIONS *********************************************/

    /**
     * @dev Get the total number of base tokens in circulation.
     * @return Total base tokens supplied to protocol (with accrued interest)
     *
     * @notice 
     * - Note: uses updated interest indices to calculate total protocol supply
     * - totalProtocolSupply = totalSupplyBase + accruedInterest;
     **/
    function totalSupply() override external view returns (uint) {
        (uint64 baseSupplyIndex_, ) = accruedInterestIndices(getNowInternal() - lastAccrualTime);
        return presentValueSupply(baseSupplyIndex_, totalSupplyBase);
    }

    /**
     * @dev Get the total amount of debt.
     * @return Total base tokens borrowed from protocol (with accrued interest)
     *
     * @notice
     * - Note: uses updated interest indices to calculate total protocol debt
     * - totalProtocolBorrow = totalBorrowBase + accruedInterest;
     **/
    function totalBorrow() override external view returns (uint) {
        (, uint64 baseBorrowIndex_) = accruedInterestIndices(getNowInternal() - lastAccrualTime);
        return presentValueBorrow(baseBorrowIndex_, totalBorrowBase);
    }

    /**
     * @dev Query the current positive base balance of an agent(i.e. total base token supplied by agent), 0 if negative.
     * @param _agent The agent whose balance to query
     * @return The present day base balance magnitude of the agent, if positive (0 if negative).
     *
     * @notice 
     * - Note: uses updated interest indices to calculate total agent supply
     * - totalAgentSupply = totalPrincipalSupplied + accruedInterest;
     */
    function balanceOf(address _agent) override public view returns (uint) {
        (uint64 baseSupplyIndex_, ) = accruedInterestIndices(getNowInternal() - lastAccrualTime);
        int104 principal = agentBasic[_agent].principal;

        return principal > 0 ? presentValueSupply(baseSupplyIndex_, unsigned104(principal)) : 0;
    }

    /**
     * @dev Query the current negative base balance of an agent(i.e. total base token borrowed by agent), 0 if positive.
     * @param _agent The agent whose balance to query
     * @return The present day base balance magnitude of the agent, if negative (0 if positive).
     *
     * @notice 
     * - Note: uses updated interest indices to calculate total agent debt
     * - totalAgentBorrow = totalPrincipalBorrowed + accruedInterest;
     */
    function borrowBalanceOf(address _agent) override public view returns (uint256) {
        (, uint64 baseBorrowIndex_) = accruedInterestIndices(getNowInternal() - lastAccrualTime);
        int104 principal = agentBasic[_agent].principal;

        return principal < 0 ? presentValueBorrow(baseBorrowIndex_, unsigned104(-principal)) : 0;
    }

    /**
     * @dev Query agent's total repay amount of base token including protocol fee after reputation-based discount, if debt is positive (0 if negative).
     * @param _agent The agent whose repay debt balance to query
     * @return The present day base balance magnitude of the agent + protocol fee - discount, if debt is positive (0 if negative).
     *
     * @notice 
     * - Note: uses updated interest indices to calculate total agent debt
     * - Note: includes protocol fee to calculate total debt repay amount
     * - Note: applies discount based on agent's reputation score to reduce total debt repay amount
     * - totalAgentDebtToRepay = totalPrincipalBorrowed + accruedInterest + protocolFee - discount;
     */
    function debtAfterProtocolFeeAndDiscount(address _agent) override public view returns (uint) {
        return _debtAfterProtocolFeeAndDiscount(borrowBalanceOf(_agent), _agent);
    }

    /**
     * @dev Query agent's partial repay amount of base token for a specific debt amount including protocol fee after reputation-based discount.
     * @param _debt A specific debt amount which will be used to calculate total repay amount
     * @param _agent The agent whose repay amount to query
     * @return The present day base balance magnitude of the agent + protocol fee - discount.
     *
     * @notice 
     * - Note: assumes agent's `_debt` was already calculated using updated interest indices
     * - Note: includes protocol fee to calculate total repay amount
     * - Note: applies discount based on agent's reputation score to reduce total repay amount
     * - totalAgentDebtToRepay = debtWithAccruedInterest + protocolFee - discount;
     */
    function debtAfterProtocolFeeAndDiscount(uint _debt, address _agent) override public view returns (uint) {
        return _debtAfterProtocolFeeAndDiscount(_debt, _agent);
    }

    /**
     * @dev Calculates agent reputation score multiplier at current utilization rate.
     * @param _isLender Whether the agent is a lender or a borrower.
     * @return scoreMultiplier Agent's reputation score multiplier based on utilization current utilization rate and position type.
     *
     * @notice 
     * - scoreMultiplier is 1x when utilization rate is 0
     * - scoreMultiplier is up-to 1x when utilization rate <= optimal utilization rate;
     * - scoreMultiplier is up-to 3x when utilization rate > optimal utilization rate;
     */
    function calculateRepScoreMultiplier(bool _isLender) override public view returns (uint scoreMultiplier) {
        // utilizationRate = totalBorrowed / totalSupplied;
        // utilizationRate scaling factor: 1e18
        uint utilizationRate = getUtilization();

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
            scoreMultiplier = utilizationRatio;  // up-to 1x; when utilization rate <= optimal utilization rate;
        } else {

            // excessUtilization = utilizationRate - OPTIMAL_UTILIZATION_RATE;
            uint excessUtilizationRate = utilizationRate - kink;

            // maxExcessUtilization = 1 - OPTIMAL_UTILIZATION_RATE;
            uint maxExcessUtilizationRate = FACTOR_SCALE - kink;

            // excessUtilizationRatio = excessUtilization / maxExcessUtilization;
            // multiply by `FACTOR_SCALE` to maintain precision 
            uint excessUtilizationRatio = (excessUtilizationRate * FACTOR_SCALE) / maxExcessUtilizationRate;
            uint excessMultiplier = excessUtilizationRatio * 2; // up-to 2x

            // scoreMultiplier = 1x + excessMultiplier; 
            scoreMultiplier = FACTOR_SCALE + excessMultiplier;  // up-to 3x; when utilization rate > optimal utilization rate;
        }
    }

    /**
     * @dev Get agent's accrued reputation score.
     * @param _agent The agent whose reputation score to query
     * @return score Agent's accrued reputation score
     * @return scoreLastUpdatedAt Score last accrual time
     **/
    function getAgentReputationScore(address _agent) public view returns (uint score, uint scoreLastUpdatedAt) {
        AgentRepScore memory agentRepScore = calculateAgentRepScore(_agent);

        score = agentRepScore.score;
        scoreLastUpdatedAt = agentRepScore.lastScoreUpdatedAt;
    }

    /**
     * @dev Get agent's current reputation score config.
     * @param _agent The agent whose reputation score config to query
     * @return scoreMultiplier Agent's reputation score multiplier
     * @return baseSupplyOrBorrowRatio Agent's base token supply ratio or borrow ratio 
     **/
    function getAgentReputationConfig(address _agent) public view returns (uint scoreMultiplier, uint baseSupplyOrBorrowRatio) {
        scoreMultiplier = agentsReputationScores[_agent].scoreMultiplier;
        baseSupplyOrBorrowRatio = agentsReputationScores[_agent].baseSupplyOrBorrowRatio;
    }

    /**
     * @dev Get base token utilization rate
     * @return The utilization rate of the base asset
     *
     * @notice 
     * - Note: Does not accrue interest first
     * - returns 0 if total base token supply == 0
     * - utilization rate scaling factor: 1e18
     * - utilizationRate = totalBorrowed / totalSupplied;
     * - multiplied by `FACTOR_SCALE` to maintain a common precision
     */
    function getUtilization() override public view returns (uint) {
        uint totalSupply_ = presentValueSupply(baseSupplyIndex, totalSupplyBase);
        uint totalBorrow_ = presentValueBorrow(baseBorrowIndex, totalBorrowBase);

        if (totalSupply_ == 0) {
            return 0;
        } else {
            return totalBorrow_ * FACTOR_SCALE / totalSupply_;
        }
    }

    /**
     * @dev Get the per second supply rate at current `utilization`.
     * @param _utilization The utilization to check the supply rate for
     * @return The per second supply rate at current `utilization`
     *
     * @notice 
     * - Note: Does not accrue interest first
     */
    function getSupplyRate(uint _utilization) override public view returns (uint64) {
        if (_utilization <= supplyKink) {
            // interestRateBase + interestRateSlopeLow * _utilization
            return safe64(supplyPerSecondInterestRateBase + mulFactor(supplyPerSecondInterestRateSlopeLow, _utilization));
        } else {
            // interestRateBase + interestRateSlopeLow * kink + interestRateSlopeHigh * (_utilization - kink)
            return safe64(supplyPerSecondInterestRateBase + mulFactor(supplyPerSecondInterestRateSlopeLow, supplyKink) + mulFactor(supplyPerSecondInterestRateSlopeHigh, (_utilization - supplyKink)));
        }
    }

    /**
     * @dev Get the per second borrow rate at current `utilization`.
     * @param _utilization The utilization to check the borrow rate for
     * @return The per second borrow rate at current `utilization`
     *
     * @notice 
     * - Note: Does not accrue interest first
     */
    function getBorrowRate(uint _utilization) override public view returns (uint64) {
        if (_utilization <= borrowKink) {
            // interestRateBase + interestRateSlopeLow * _utilization
            return safe64(borrowPerSecondInterestRateBase + mulFactor(borrowPerSecondInterestRateSlopeLow, _utilization));
        } else {
            // interestRateBase + interestRateSlopeLow * kink + interestRateSlopeHigh * (_utilization - kink)
            return safe64(borrowPerSecondInterestRateBase + mulFactor(borrowPerSecondInterestRateSlopeLow, borrowKink) + mulFactor(borrowPerSecondInterestRateSlopeHigh, (_utilization - borrowKink)));
        }
    }

    /**
     * @dev Check whether an agent has enough collateral to borrow.
     * @param _agent The agent address to check
     * @return Whether the agent has sufficient collateral to borrow
     */
    function isBorrowCollateralized(address _agent) override public view returns (bool) {
        int104 principal = agentBasic[_agent].principal;

        if (principal >= 0) {
            return true;
        }

        // liquidity scaling factor: 1e8
        int liquidity = signedMulPrice(
            presentValue(principal),
            getPrice(baseTokenPriceFeed),
            uint64(baseScale)
        );

        if (liquidity >= 0) {
            return true;
        }

        CollateralInfo memory collateralInfo = getCollateralInfo();

        // newAmount scaling factor: 1e8
        uint newAmount = mulPrice(
            agentCollateralSupply[_agent],
            getPrice(collateralInfo.priceFeed),
            collateralInfo.scale
        );

        // liquidity maintains 1e8 scaling factor
        liquidity += signed256(mulFactor(
            newAmount,
            collateralInfo.borrowCollateralFactor
        ));

        return liquidity >= 0;
    }

    /**
     * @notice Check whether an agent's position is undercollateralized and can be liquidated.
     * @param _agent The agent address to check
     * @return Whether the agent's position is undercollateralized and can be liquidated.
     */
    function isLiquidatable(address _agent) override public view returns (bool) {
        int104 principal = agentBasic[_agent].principal;

        if (principal >= 0) {
            return false;
        }

        // liquidity scaling factor: 1e8
        int liquidity = signedMulPrice(
            presentValue(principal),
            getPrice(baseTokenPriceFeed),
            uint64(baseScale)
        );

        if (liquidity >= 0) {
            return false;
        }

        CollateralInfo memory asset = getCollateralInfo();

        // newAmount scaling factor: 1e8
        uint newAmount = mulPrice(
            agentCollateralSupply[_agent],
            getPrice(asset.priceFeed),
            asset.scale
        );

        // liquidity maintains 1e8 scaling factor
        liquidity += signed256(mulFactor(
            newAmount,
            asset.liquidateCollateralFactor
        ));

        return liquidity < 0;
    }

    /**
     * @dev Query the total accrued base rewards for an agent.
     * @param _agent The agent to query
     * @return The accrued rewards, scaled by `BASE_ACCRUAL_SCALE`
     */
    function baseTrackingAccrued(address _agent) override external view returns (uint64) {
        return agentBasic[_agent].baseTrackingAccrued;
    }

    /**
     * @dev Get accrued interest indices for base token supply and borrows.
     * @return Accrued baseSupplyIndex and baseBorrowIndex.
     **/
    function getAccruedInterestIndices() external view returns (uint64, uint64) {
        return accruedInterestIndices(getNowInternal() - lastAccrualTime);
    }

    /**
     * @dev Calculates the total amount of protocol reserves of the base token.
     * @return The total amount of protocol reserves of the base token.
     */
    function getReserves() override public view returns (int) {
        (uint64 baseSupplyIndex_, uint64 baseBorrowIndex_) = accruedInterestIndices(getNowInternal() - lastAccrualTime);
        uint balance = IERC20NonStandard(baseToken).balanceOf(address(this));

        uint totalSupply_ = presentValueSupply(baseSupplyIndex_, totalSupplyBase);
        uint totalBorrow_ = presentValueBorrow(baseBorrowIndex_, totalBorrowBase);

        return signed256(balance) - signed256(totalSupply_) + signed256(totalBorrow_);
    }

    /**
     * @dev Gets the total balance of protocol collateral reserve for a collateral.
     * @return Available collateral in protocol reserves
     *
     * @notice 
     * - Note: Reverts if collateral reserve is somehow negative, which should not be possible
     */
    function getCollateralReserves() override public view returns (uint) {
        return IERC20NonStandard(collateralConfig.asset).balanceOf(address(this)) - totalCollateralSupply;
    }
    
    /**
     * @dev Query the current collateral balance of an agent
     * @param _agent The agent whose collateral balance to query
     * @return The collateral balance of the agent
     */
    function collateralBalanceOf(address _agent) override external view returns (uint128) {
        return agentCollateralSupply[_agent];
    }

    /**
     * @dev Get complete collateral configuration information.
     * @return The collateral config object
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
     * @dev Aggregate variables tracked for the entire market
     * @return TotalsBasic struct
     * @notice Used for protocol analytics, dashboard data display and Interest rate calculations
     **/
    function totalsBasic() public override view returns (TotalsBasic memory) {
        return TotalsBasic({
            baseSupplyIndex: baseSupplyIndex,
            baseBorrowIndex: baseBorrowIndex,
            trackingSupplyIndex: trackingSupplyIndex,
            trackingBorrowIndex: trackingBorrowIndex,
            totalSupplyBase: totalSupplyBase,
            totalBorrowBase: totalBorrowBase,
            lastAccrualTime: lastAccrualTime,
            pauseFlags: pauseFlags
        });
    }

    /**
     * @dev Get the current price from a feed.
     * @param _priceFeed The address of a price feed
     * @return The price, scaled by `PRICE_SCALE`
     */
    function getPrice(address _priceFeed) override public view returns (uint) {
        (, int price, , , ) = IPriceFeed(_priceFeed).latestRoundData();
        if (price <= 0) revert BadPrice();

        return uint(price);
    }

    /**
     * @dev Get the quote for the collateral asset in exchange for an amount of base asset.
     * @param baseAmount The amount of the base asset to get the quote for
     * @return Collateral amount received for given base tokens.
     */
    function quoteCollateral(uint baseAmount) override public view returns (uint) {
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

    /**
     * @dev Get the current allowance from `owner` for `spender`
     * @param owner The address of the account which owns the tokens to be spent
     * @param spender The address of the account which may transfer tokens
     * @return Either type(uint256).max (spender is allowed) or 0 (spender is disallowed)
     *
     * @notice 
     * - Note: this binary allowance is unlike most other ERC20 tokens
     * - Note: this allowance allows spender to manage *all* the owner's assets
     */
    function allowance(address owner, address spender) override external view returns (uint) {
        return hasPermission(owner, spender) ? type(uint256).max : 0;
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

    /** External getters for internal constants **/
    function baseAccrualScale() override external pure returns (uint64) { return BASE_ACCRUAL_SCALE; }
    function baseIndexScale() override external pure returns (uint64) { return BASE_INDEX_SCALE; }
    function factorScale() override external pure returns (uint64) { return FACTOR_SCALE; }
    function priceScale() override external pure returns (uint64) { return PRICE_SCALE; }
}