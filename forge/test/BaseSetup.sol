// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.20;

import "forge-std/Test.sol";

import {MockERC20} from "./mocks/MockERC20.sol";
import {MockPriceFeed} from "./mocks/MockPriceFeed.sol";

import {Comet} from "../../contracts/Comet.sol";
import {CometConfiguration} from "../../contracts/CometConfiguration.sol";
import {IdentityRegistry} from "../../contracts/ERC-8004/IdentityRegistry.sol";
import {ScalingPriceFeed} from "../../contracts/pricefeeds/ScalingPriceFeed.sol";
import {CometMainInterface} from "../../contracts/interfaces/CometMainInterface.sol";

/*
* @test: forge test --rpc-url http://127.0.0.1:8545 -vvvv --mc BaseSetup --mt 
*/

abstract contract BaseSetup is Test {
    Comet public comet;
    MockERC20 public baseToken;
    MockERC20 public collateralToken;
    IdentityRegistry public registry;
    MockPriceFeed public basePriceFeed;
    MockPriceFeed public collateralPriceFeed;
    ScalingPriceFeed public scaledBasePriceFeed;
    ScalingPriceFeed public scaledCollateralPriceFeed;
    CometConfiguration.CollateralConfig public collateralConfig;
    
    address public owner = makeAddr("contract-owner");
    address public governor = makeAddr("governor");
    address public pauseGuardian = makeAddr("pauseGuardian");
    address public user1 = makeAddr("user1");
    address public user2 = makeAddr("user2");
    address public lender = makeAddr("lender");
    address public lender2 = makeAddr("lender2");
    address public lender3 = makeAddr("lender3");
    address public borrower = makeAddr("borrower");
    address public borrower2 = makeAddr("borrower2");
    address public borrower3 = makeAddr("borrower3");
    address public liquidator = makeAddr("liquidator");
    address public liquidator2 = makeAddr("liquidator2");
    address public liquidator3 = makeAddr("liquidator3");
    address public protocolFeeRecipient = makeAddr("protocolFeeRecipient");
    
    /// @dev The scale for base index (depends on time/rate scales, not base token)
    uint64 public constant BASE_INDEX_SCALE = 1e15;
    /// @dev The scale for factors
    uint64 internal constant SCALING_FACTOR = 1e18;
    uint64 internal constant PROTOCOL_FEE = 0.05e18;  // 5% protocol fee
    uint64 internal constant MAX_DISCOUNT = 0.3e18;  // 30% discount on protocol fee
    uint256 public constant INITIAL_SUPPLY = 1_000_000e6;
    uint256 public constant BASE_PRICE = 1e8; // $1 in 8 decimals
    uint64 public constant SUPPLY_KINK = 0.8e18;  // 80%
    uint64 public constant BORROW_KINK = 0.8e18;  // 80%
    uint256 public constant COLLATERAL_PRICE = 0.10e8; // $0.10 in 8 decimals
    string public constant AGENT_NAME = "Halo Finance Autonomous Agent";
    string public constant AGENT_SYMBOL = "NEAR";

    string name = "Test Comet Token";
    string symbol = "TCT";

    struct AssetInternalBalances {
        int BASE;
        uint COLLATERAL;
    }
    struct AssetExternalBalances {
        uint BASE;
        uint COLLATERAL;
    }
    struct Portfolio {
        AssetInternalBalances _internal;
        AssetExternalBalances _external;
    }

    function setUp() virtual public {
        vm.prank(owner);
        registry = new IdentityRegistry(owner, AGENT_NAME, AGENT_SYMBOL);

        // Deploy tokens and price feeds
        baseToken = new MockERC20("Mock USD Coin", "USDC", 6);
        collateralToken = new MockERC20("Mock MAGIC Token", "MAGIC", 18);
        basePriceFeed = new MockPriceFeed(8, int256(BASE_PRICE));   // https://etherscan.io/address/0x8fFfFfd4AfB6115b954Bd326cbe7B4BA576818f6#readContract
        collateralPriceFeed = new MockPriceFeed(8, int256(COLLATERAL_PRICE));   // https://arbiscan.io/address/0x47E55cCec6582838E173f252D08Afd8116c2202d#readContract 

        // Setup Comet configuration
        collateralConfig = CometConfiguration.CollateralConfig({
            asset: address(collateralToken),    
            priceFeed: address(collateralPriceFeed),    
            decimals: 18,
            borrowCollateralFactor: 0.8e18, // 80%
            liquidateCollateralFactor: 0.9e18, // 90%
            liquidationFactor: 0.93e18, // 93%(7% discount)
            supplyCap: 10_000 * 1e18 
        });

        CometConfiguration.Configuration memory config = CometConfiguration.Configuration({
            name: name,
            symbol: symbol,
            governor: governor,
            pauseGuardian: pauseGuardian,   
            identityRegistry: address(registry),
            baseToken: address(baseToken),  
            baseTokenPriceFeed: address(basePriceFeed),     
            supplyKink: SUPPLY_KINK,     // Below kink = lower rates, above kink = higher rates
            supplyPerYearInterestRateSlopeLow: 0.1e18,  // 10%
            supplyPerYearInterestRateSlopeHigh: 1.5e18, // 150%
            supplyPerYearInterestRateBase: 0.02e18,     // 2%
            borrowKink: BORROW_KINK, 
            borrowPerYearInterestRateSlopeLow: 0.1e18,  
            borrowPerYearInterestRateSlopeHigh: 1.5e18, 
            borrowPerYearInterestRateBase: 0.02e18, 
            storeFrontPriceFactor: 0.1e18,  // 10% discount
            trackingIndexScale: 1e15,   // 0.001 precision for reward calculations
            baseTrackingSupplySpeed: 1e3, // 0.001 reward tokens per second 
            baseTrackingBorrowSpeed: 2e3,  // 0.002 reward tokens per second 
            baseMinForRewards: 1e6, // $1.00 for 6-decimal base token
            protocolFee: PROTOCOL_FEE,
            maxDiscount: MAX_DISCOUNT,
            protocolFeeRecipient: protocolFeeRecipient,
            baseBorrowMin: 1e6, // $1.00 for 6-decimal base token
            targetReserves: 1000 * 1e6, // $1,000 target reserves
            collateralConfig: collateralConfig  // An approved collateral asset for this market. This collateral asset has its own risk parameters.
        });

        // Deploy Comet
        comet = new Comet(config);
        
        // Initialize storage
        comet.initializeStorage();

        // Allocate 9_900e6 USDC to the deployer (6 decimals)
        baseToken.mint(address(this), 9_900e6);
        
        // Set approvals
        vm.prank(lender);
        baseToken.approve(address(comet), type(uint256).max);
        vm.prank(lender2);
        baseToken.approve(address(comet), type(uint256).max);
        vm.prank(lender3);
        baseToken.approve(address(comet), type(uint256).max);
        
        vm.prank(borrower);
        baseToken.approve(address(comet), type(uint256).max);
        vm.prank(borrower);
        collateralToken.approve(address(comet), type(uint256).max);
    }

    // =============== Internal Functions ===============
    function _allocateBaseToken(uint _baseAmount) internal {
        // Allocate {_baseAmount} USDC to the Lender (6 decimals)
        baseToken.mint(lender, _baseAmount);
    }
    function _allocateBaseToken(uint _baseAmount, address _agent) internal {
        uint balanceBefore = baseToken.balanceOf(_agent);
        // Allocate {_baseAmount} USDC to the Lender (6 decimals)
        baseToken.mint(_agent, _baseAmount);
        assert(baseToken.balanceOf(_agent) == _baseAmount + balanceBefore);
    }

    function _allocateCollateral(uint _collateralAmount) internal {
        // Allocate {_collateralAmount} MAGIC to the Borrower (18 decimals)
        collateralToken.mint(borrower, _collateralAmount);
    }
    function _allocateCollateral(uint _collateralAmount, address _agent) internal {
        uint balanceBefore = collateralToken.balanceOf(_agent);
        // Allocate {_collateralAmount} MAGIC to the Borrower (18 decimals)
        collateralToken.mint(_agent, _collateralAmount);
        assert(collateralToken.balanceOf(_agent) == _collateralAmount + balanceBefore);
    }
    
    /**
    * @param _to Address the agent NFT will be minted to
    */
    function _registerAgent(address _to) internal returns (uint agentId) {
        string memory tokenUri = "ipfs://QmTokenURI";
        
        vm.prank(owner);
        agentId = registry.registerFor(_to, tokenUri);
        
        assertEq(agentId, 1);
        assertEq(registry.ownerOf(agentId), _to);
        assertEq(registry.agentExists(agentId), true);
        assertEq(registry.tokenURI(agentId), tokenUri);
    }
    function _baseBalanceOf(address _account) internal view returns (int256 internalBaseBalance) {
        uint supplyBalance = comet.balanceOf(_account);
        uint borrowBalance = comet.borrowBalanceOf(_account);

        if (supplyBalance >= borrowBalance) {
            internalBaseBalance = int256(supplyBalance - borrowBalance);
        } else {
            internalBaseBalance = -(int256(borrowBalance) - int256(supplyBalance));
        }
    }

    function _collateralBalanceOf(address _account) internal view returns (uint256) {
        return comet.agentCollateralSupply(_account);
    }

    function _getPortfolio(address _account) internal view returns (Portfolio memory) {
        return Portfolio({
            _internal: AssetInternalBalances(_baseBalanceOf(_account), _collateralBalanceOf(_account)),
            _external: AssetExternalBalances(baseToken.balanceOf(_account), collateralToken.balanceOf(_account))
        });
    }

    function _getTotalBaseSupply() internal view returns (uint256) { 
        return comet.totalSupply();
    }

    function _getTotalCollateralSupply() internal view returns (uint256) { 
        return comet.totalCollateralSupply();
    }

    function _getTotalBorrow() internal view returns (uint256) { 
        return comet.totalBorrow();
    }

    // helper to warp time and accrue interest
    function _accrueInterest(address _account, uint _time) internal {
        vm.warp(block.timestamp + _time);

        // Trigger accrual by calling any state-changing function
        // We'll use a no-op like supply 0
        vm.prank(_account);
        comet.accrueAccount(_account);
    }

    // helper function to create a lending position
    function _supplyBaseToken(address _lender, uint _supplyAmount) internal {
        uint existingBalance = baseToken.balanceOf(_lender);
        if (_supplyAmount > existingBalance) {
            // mint the missing amount
            _allocateBaseToken(_supplyAmount - existingBalance, _lender);
        }

        // Pre-supply Assertion
        Portfolio memory p0Lender = _getPortfolio(_lender);
        assertGe(p0Lender._external.BASE, _supplyAmount, "p0Lender external USDC balance should be >= _supplyAmount");
        uint marketBaseBalanceBefore = _getTotalBaseSupply();
        assertGe(marketBaseBalanceBefore, 0, "marketBaseBalanceBefore should be >= 0");
        
        // Expect events
        vm.expectEmit(true, true, true, true);
        emit CometMainInterface.Supply(_lender, _lender, _supplyAmount);
        vm.expectEmit(true, true, true, true);
        emit CometMainInterface.Transfer(address(0), _lender, _supplyAmount);

        // Supply `_supplyAmount` USDC
        vm.prank(_lender);
        comet.supply(address(baseToken), _supplyAmount);
        
        // Post-supply Assertion
        Portfolio memory p1Lender = _getPortfolio(_lender);
        assertEq(p1Lender._internal.BASE, p0Lender._internal.BASE + int256(_supplyAmount), "p1Lender internal USDC balance should increase");
        assertGe(p1Lender._external.BASE, 0, "p1Lender external USDC balance should be >= 0");
        uint marketBaseBalanceAfter = _getTotalBaseSupply();
        assertEq(marketBaseBalanceAfter, marketBaseBalanceBefore + _supplyAmount, "marketBaseBalanceAfter should increase");
    }

    // helper function to supply collateral to create a borrowable position 
    function _supplyCollateral(address _borrower, uint _collateralAmount) public {
        _allocateCollateral(_collateralAmount, _borrower);

        // Pre-supply Assertion
        Portfolio memory p0Borrower = _getPortfolio(_borrower);
        assertEq(p0Borrower._internal.COLLATERAL, 0, "p0Borrower internal MAGIC balance should be 0");
        assertEq(p0Borrower._external.COLLATERAL, _collateralAmount, "p0Borrower external MAGIC balance should be _collateralAmount");
        uint marketCollateralBalanceBefore = _getTotalCollateralSupply();
        assertGe(marketCollateralBalanceBefore, 0, "marketCollateralBalanceBefore should be greater then or equal to zero");

        // Expect events
        vm.expectEmit(true, true, true, true);
        emit CometMainInterface.SupplyCollateral(_borrower, _borrower, _collateralAmount);
        
        // Supply `_collateralAmount` MAGIC
        vm.prank(_borrower);
        comet.supply(address(collateralToken), _collateralAmount);

        // Post-supply Assertion
        Portfolio memory p1Borrower = _getPortfolio(_borrower);
        assertEq(p1Borrower._internal.COLLATERAL, _collateralAmount + p0Borrower._internal.COLLATERAL, "p1Borrower internal MAGIC balance should increase");
        assertEq(p1Borrower._external.COLLATERAL, 0, "p1Borrower external MAGIC balance should be 0");

        uint256 marketCollateralBalanceAfter = _getTotalCollateralSupply();
        assertEq(marketCollateralBalanceAfter, marketCollateralBalanceBefore + _collateralAmount, "marketCollateralBalanceAfter should be increase");
    }

    // helper function to create a borrow position
    function _borrowBaseToken(address _borrower, uint _borrowAmount, uint _agentId) public {
        // Pre-borrow Assertion
        uint totalBaseBalanceBeforeBorrow = baseToken.balanceOf(_borrower);
        uint totalBaseSupplyBeforeBorrow = baseToken.balanceOf(address(comet));
        assertGt(totalBaseSupplyBeforeBorrow, 0);
        uint256 totalBorrowBefore = _getTotalBorrow();
        assertGe(totalBorrowBefore, 0);
        uint borrowBalanceBefore = comet.borrowBalanceOf(_borrower);
        assertGe(borrowBalanceBefore, 0);

        // Expect event
        vm.expectEmit(true, true, true, true);
        emit CometMainInterface.Withdraw(_borrower, _borrower, _borrowAmount);

        // Borrower borrows base token - should be successful
        vm.prank(_borrower);
        comet.withdraw(address(baseToken), _borrowAmount, _agentId);
        
        // Post-borrow Assertion
        uint borrowBalance = comet.borrowBalanceOf(_borrower);
        assertEq(borrowBalance, borrowBalanceBefore + _borrowAmount, "Borrow balance should increase");
        uint totalBaseBalanceAfterBorrow = baseToken.balanceOf(_borrower);
        assertEq(totalBaseBalanceAfterBorrow, totalBaseBalanceBeforeBorrow + _borrowAmount);
        uint totalBaseSupplyAfterBorrow = baseToken.balanceOf(address(comet));
        assertEq(totalBaseSupplyAfterBorrow, totalBaseSupplyBeforeBorrow - _borrowAmount);
        uint256 totalBorrow = _getTotalBorrow();
        assertEq(totalBorrow, totalBorrowBefore + _borrowAmount, "Total borrow should increase");
    }

    // helper function to create a borrowable position
    function _createBorrowablePosition() internal returns (uint agentId, uint baseSupplyAmount, uint collateralAmount) {
        // Setup: Lender supplies base token; Borrower supplies collateral.
        collateralAmount = 1000e18; // 1000 MAGIC tokens worth ~$100
        baseSupplyAmount = 100e6;   // 100 USDC tokens

        // Lender supplies base token - should be successful
        _supplyBaseToken(lender, baseSupplyAmount);

        // Borrower supplies collateral - should be successful
        _supplyCollateral(borrower, collateralAmount);

        // Register `borrower` as agent.
        agentId = _registerAgent(borrower);
    }

    // helper function to create a debt repayble position
    function _createLoanRepayblePosition() internal returns (uint agentId, uint borrowAmount, uint baseSupplyAmount, uint collateralAmount) {
        borrowAmount = 80e6;    // borrow 80 USDC 

        // Setup: Lender supplies base token; Borrower supplies collateral and borrows base token.
        (agentId, baseSupplyAmount, collateralAmount) = _createBorrowablePosition();

        _borrowBaseToken(borrower, borrowAmount, agentId);
    }

    // helper function to create a liquidatable position
    function _createLiquidatablePosition() internal returns (uint agentId, uint borrowAmount, uint baseSupplyAmount, uint collateralAmount) {
        // Setup: Lender supplies liquidity, Borrower borrows by supplying collateral, borrower position becomes liquidable when collateral price drops.
        borrowAmount = 80e6;    // borrow 80 USDC 

        // Setup: Lender supplies base token; Borrower supplies collateral and borrows base token.
        (agentId, baseSupplyAmount, collateralAmount) = _createBorrowablePosition();

        _borrowBaseToken(borrower, borrowAmount, agentId);
        
        // Make position liquidatable by dropping collateral price from 0.1e8 to 0.088e8 (~12%)
        collateralPriceFeed.setPrice(0.088e8);   // ~$0.09 in 8 decimals

        // Loan should be undercollateralized
        assertFalse(comet.isBorrowCollateralized(borrower));
        // Loan should be liquidable 
        assertTrue(comet.isLiquidatable(borrower));
    }

    // ========== Common Tests ========== 

    // Test: Comet Contract Post Deployment Assertions
    function testInitialization() public view {
        assertEq(comet.name(), name);
        assertEq(comet.symbol(), symbol);

        assertEq(comet.governor(), governor);
        assertEq(comet.baseToken(), address(baseToken));
        assertEq(comet.baseTokenPriceFeed(), address(basePriceFeed));
        assertEq(comet.decimals(), 6);
        
        // Check asset info
        Comet.CollateralInfo memory collateralInfo = comet.getCollateralInfo();
        assertEq(collateralInfo.asset, address(collateralToken));
        assertEq(collateralInfo.priceFeed, address(collateralPriceFeed));
        assertEq(collateralInfo.scale, 10 ** collateralConfig.decimals);
        assertEq(collateralInfo.supplyCap, collateralConfig.supplyCap);
        assertEq(collateralInfo.liquidationFactor, collateralConfig.liquidationFactor);
        assertEq(collateralInfo.liquidateCollateralFactor, collateralConfig.liquidateCollateralFactor);
        assertEq(collateralInfo.borrowCollateralFactor, collateralConfig.borrowCollateralFactor);
    }

    // Test: Supply a token that is neither base nor collateral
    function testSupplyUnmatchedTokenReverts() public {
        // Trying to supply a token that is neither base nor collateral - should revert 
        address token = makeAddr("unmatched-token");
        vm.expectRevert(abi.encodeWithSelector(CometMainInterface.UnmatchedTokenSupplied.selector, token));
        comet.supply(address(token), 1);
    }

    // Test: Withdraw a token that is neither base nor collateral
    function testWithdrawUnmatchedTokenReverts() public {
        // Trying to withdraw a token that is neither base nor collateral - should revert 
        address token = makeAddr("unmatched-token");
        vm.expectRevert(abi.encodeWithSelector(CometMainInterface.UnmatchedTokenWithdraw.selector, token));
        comet.withdraw(address(token), 1e6, 1);
    }
    
}