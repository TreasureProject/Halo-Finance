// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.20;

import {BaseSetup} from "./BaseSetup.sol";
import {MockERC20} from "./mocks/MockERC20.sol";
import {MockPriceFeed} from "./mocks/MockPriceFeed.sol";

import "../../contracts/Comet.sol";
import "../../contracts/CometConfiguration.sol";
import "../../contracts/interfaces/CometMainInterface.sol";

/*
* @test: forge test --rpc-url http://127.0.0.1:8545 -vvvv --mc BaseTokenBorrowTest --mt 
*/

contract BaseTokenBorrowTest is BaseSetup {
    function setUp() override public {
        super.setUp();
    }

    // Test: Basic borrow functionality - should succeed
    function testBorrowBaseToken() public {
        uint borrowAmount = 70e6;    // borrow 70 USDC 
        // Setup: Lender supplies base token; Borrower supplies collateral.
        (uint agentId,,) = _createBorrowablePosition();

        // Pre-borrow Assertion
        uint totalBaseBalanceBeforeBorrow = baseToken.balanceOf(borrower);
        uint totalBaseSupplyBeforeBorrow = baseToken.balanceOf(address(comet));
        assertGt(totalBaseSupplyBeforeBorrow, 0);
        assertEq(totalBaseBalanceBeforeBorrow, 0);

        // Expect events
        vm.expectEmit(true, true, true, true);
        emit CometMainInterface.Transfer(address(comet), borrower, borrowAmount);

        vm.expectEmit(true, true, true, true);
        emit CometMainInterface.Withdraw(borrower, borrower, borrowAmount);

        // Borrower borrows base token - should be successful
        vm.prank(borrower);
        comet.withdraw(address(baseToken), borrowAmount, agentId);
        
        // Post-borrow Assertion
        uint borrowBalance = comet.borrowBalanceOf(borrower);
        assertEq(borrowBalance, borrowAmount, "Should have borrow balance");
        uint totalBaseBalanceAfterBorrow = baseToken.balanceOf(borrower);
        assertEq(totalBaseBalanceAfterBorrow, borrowAmount);
        uint totalBaseSupplyAfterBorrow = baseToken.balanceOf(address(comet));
        assertEq(totalBaseSupplyAfterBorrow, totalBaseSupplyBeforeBorrow - borrowAmount);
        uint256 totalBorrow = _getTotalBorrow();
        assertEq(totalBorrow, borrowAmount, "Total borrow should be 70e6");
    }

    // Test: Borrow max amount (all available) - should succeed
    function testBorrowMaxAmount() public {
        // Value of collateral in USD: 0.10 * 1000 = $100
        // Borrow capacity at 80%: $100 * 0.8 = $80 = 80 USDC

        uint borrowAmount = 80e6;    // borrow 80 USDC 
        // Setup: Lender supplies base token; Borrower supplies collateral.
        (uint agentId,,) = _createBorrowablePosition();
        
        // Borrower borrows base token - should be successful
        _borrowBaseToken(borrower, borrowAmount, agentId);
        
        // Should be exactly at borrow limit
        assertTrue(comet.isBorrowCollateralized(borrower));
        assertFalse(comet.isLiquidatable(borrower));
    }

    // Test: Borrow with interest accrual
    function testBorrowAccruesInterest() public {
        uint borrowAmount = 70e6;    // borrow 70 USDC 
        // Setup: Lender supplies base token; Borrower supplies collateral.
        (uint agentId,,) = _createBorrowablePosition();
        
        // Borrower borrows base token - should be successful
        _borrowBaseToken(borrower, borrowAmount, agentId);

        // Check tracking index
        (, uint64 trackingBorrowIndex) = comet.getAccruedInterestIndices();
        assertGt(trackingBorrowIndex, 0);
        
        uint initialDebt = comet.borrowBalanceOf(borrower);
        
        // Fast forward 365 days to accrue interest
        vm.warp(block.timestamp + 365 days);
        
        uint debtAfterYear = comet.borrowBalanceOf(borrower);
        assertGt(debtAfterYear, initialDebt, "Borrower debt should be more than initial debt");
        
        // Check borrow index increased
        (, uint64 borrowIndex) = comet.getAccruedInterestIndices();
        assertGt(borrowIndex, BASE_INDEX_SCALE);
    }
        
    // Test: Accrue account rewards 
    function testAccrueAccountRewards() public {
        uint borrowAmount = 80e6;    // borrow 80 USDC 
        // Setup: Lender supplies base token; Borrower supplies collateral.
        (uint agentId,,) = _createBorrowablePosition();
        
        // Borrower borrows base token - should be successful
        _borrowBaseToken(borrower, borrowAmount, agentId);

        // Check tracking index
        (, uint64 trackingBorrowIndex) = comet.getAccruedInterestIndices();
        assertGt(trackingBorrowIndex, 0);
        
        // Fast forward 7 days to accrue more rewards
        vm.warp(block.timestamp + 7 days);

        // Accrue account to update rewards
        vm.prank(borrower);
        comet.accrueAccount(borrower);
        
        // Check rewards accrued
        (,uint64 baseTrackingIndex, uint64 baseTrackingAccrued,) = comet.agentBasic(borrower);
        assertGt(baseTrackingIndex, 0);
        assertGt(baseTrackingAccrued, 0);
    }

    // Test: Multiple borrows aggregate correctly
    function testMultipleBorrows() public {
        uint borrowAmount1 = 30e6;    // borrow 30 USDC 
        uint borrowAmount2 = 35e6;    // borrow 30 USDC 

        // Setup: Lender supplies base token; Borrower supplies collateral.
        (uint agentId,,) = _createBorrowablePosition();
        
        // Borrower borrows 30 base token - should be successful
        _borrowBaseToken(borrower, borrowAmount1, agentId);

        uint totalInitialDebt = comet.totalBorrow();
        assertEq(totalInitialDebt, borrowAmount1);

        // Fast forward 6 months 
        vm.warp(block.timestamp + 365 days / 2);

        // Debt accrual assertions after 6 months
        uint256 debtAfterHalfYear = comet.borrowBalanceOf(borrower);
        assertGt(debtAfterHalfYear, borrowAmount1, "Borrower debt should be more than 30 USDC");
        uint totalDebtAfterHalfYear = comet.totalBorrow();
        assertGt(totalDebtAfterHalfYear, totalInitialDebt, "Total debt should be more than 30 USDC");
        
        // Borrower borrows 35 base token - should be successful
        _borrowBaseToken(borrower, borrowAmount2, agentId);
        
        // Fast forward another 6 months 
        vm.warp(block.timestamp + 365 days / 2);
        
        // Debt accrual assertions after 12 months
        uint256 debtAfterFullYear = comet.borrowBalanceOf(borrower);
        assertGt(debtAfterFullYear, borrowAmount1 + borrowAmount2, "Borrower debt should be more than 65 USDC");
        uint totalDebtAfterFullYear = comet.totalBorrow();
        assertGt(totalDebtAfterFullYear, totalInitialDebt, "Total debt should be more than 65 USDC");
        // Check borrow index increased
        (, uint64 borrowIndex) = comet.getAccruedInterestIndices();
        assertGt(borrowIndex, BASE_INDEX_SCALE);
    }

    // Test: Borrow below liquidation threshold
    function testBorrowBelowLiquidationThreshold() public {
        uint borrowAmount = 80e6;    // borrow 80 USDC 
        // Setup: Lender supplies base token; Borrower supplies collateral.
        (uint agentId,,) = _createBorrowablePosition();
        
        // Borrower borrows base token - should be successful
        _borrowBaseToken(borrower, borrowAmount, agentId);

        // collateral price drops from 0.1e8 to 0.089e8 (~11%) 
        collateralPriceFeed.setPrice(0.089e8);   // ~$0.09 in 8 decimals
        // Value of collateral in USD: 0.089 * 1000 = $89
        // Borrow capacity at 80%: $89 * 0.8 = $71.2 = 71.2 USDC
        // Liquidatable at 90%: $89 * 0.9 = ~$80.1 = ~80.1 USDC
        
        // Debt should exceed Borrow capacity
        assertFalse(comet.isBorrowCollateralized(borrower));

        // Debt is just below liquidation
        assertFalse(comet.isLiquidatable(borrower));
    }

    // Test: Borrow over liquidation threshold
    function testBorrowOverLiquidationThreshold() public {
        uint borrowAmount = 80e6;    // borrow 80 USDC 
        // Setup: Lender supplies base token; Borrower supplies collateral.
        (uint agentId,,) = _createBorrowablePosition();
        
        // Borrower borrows base token - should be successful
        _borrowBaseToken(borrower, borrowAmount, agentId);

        // collateral price drops from 0.1e8 to 0.088e8 (~12%)
        collateralPriceFeed.setPrice(0.088e8);   // ~$0.09 in 8 decimals
        
        // Value of collateral in USD: 0.089 * 1000 = $88
        // Borrow capacity at 80%: $89 * 0.8 = $70.4 = 70.4 USDC
        // Liquidatable at 90%: $88 * 0.9 = ~$79.2 = ~80.1 USDC
        
        // Debt should exceed Borrow capacity
        assertFalse(comet.isBorrowCollateralized(borrower));

        // Debt should be liquidable
        assertTrue(comet.isLiquidatable(borrower));
    }

    // Test: Borrow with low health factor
    function testBorrowWithLowHealthFactor() public {
        // Calculate maximum borrow at 80% LTV
        // Collateral value: 1000 * 0.1 = $100
        // Max borrow: $100 * 0.8 = $80 = 80 USDC
        
        // Borrow 95% of max (80 * 0.95)
        uint borrowAmount = 76e6;    // borrow 80 USDC 

        // Setup: Lender supplies base token; Borrower supplies collateral.
        (uint agentId,,) = _createBorrowablePosition();

        // Borrower borrows base token - should be successful
        _borrowBaseToken(borrower, borrowAmount, agentId);
        
        // Health factor should be low but loan is still overcollateralized
        assertTrue(comet.isBorrowCollateralized(borrower));
        
        // collateral price drops from 0.1e8 to 0.088e8 (~12%)
        collateralPriceFeed.setPrice(0.088e8);   // ~$0.09 in 8 decimals
        
        // Loan is undercollateralized
        assertFalse(comet.isBorrowCollateralized(borrower));
        // Loan is not liquidable yet 
        assertFalse(comet.isLiquidatable(borrower));
    }

    // ========== Edge Case Tests ========== 

    // Test: Borrow when paused - should revert
    function testBorrowRevertsWhenPaused() public {
        // Expect event
        vm.expectEmit(true, true, true, true);
        emit CometMainInterface.PauseAction(false, false, true, false, false);

        // Pause withdraw (which includes borrow)
        vm.prank(governor);
        comet.pause(false, false, true, false, false);
        
        vm.prank(borrower);
        vm.expectRevert(abi.encodeWithSelector(CometMainInterface.Paused.selector));
        comet.withdraw(address(baseToken), 1, 1);
    }

    // Test: Borrow from without allowance - should revert
    function testBorrowFromWithoutAllowance() public {
        uint256 borrowAmount = 100e6;
        address manager = address(0x500);
        
        vm.prank(manager);
        vm.expectRevert(abi.encodeWithSelector(CometMainInterface.Unauthorized.selector));
        comet.withdrawFrom(borrower, borrower, address(baseToken), borrowAmount, 1);
    }

    // Test: Borrow without agent being registered - should revert
    function testRevertsWhenBorrowByNotRegisteredAgent() public {
        uint256 collateralAmount = 1e18;
        _allocateCollateral(collateralAmount);
        uint256 agentId = 100;
        
        // First supply collateral
        vm.prank(borrower);
        comet.supply(address(collateralToken), collateralAmount);
        
        // Trying to borrow small BASE token - should revert.
        vm.prank(borrower);
        vm.expectRevert(abi.encodeWithSelector(CometMainInterface.AgentNotRegistered.selector, 100));
        comet.withdraw(address(baseToken), 100, agentId);
    }

    // Test: Borrow zero amount - does not revert
    function testBorrowingZeroAmountDoesNotRevert() public {
        // Setup: Lender supplies base token; Borrower supplies collateral.
        (uint agentId,,) = _createBorrowablePosition();

        // Expect events
        vm.expectEmit(true, true, true, true);
        emit CometMainInterface.Transfer(address(comet), borrower, 0);

        vm.expectEmit(true, true, true, true);
        emit CometMainInterface.Withdraw(borrower, borrower, 0);
        
        // Borrow zero amount - does not revert
        vm.prank(borrower);
        comet.withdraw(address(baseToken), 0, agentId);
    }

    // Test: Borrow below minimum amount - should revert
    function testBorrowRevertsWhenLoanTooSmall() public {
        uint smallBorrow = 0.1e6;    // borrow 0.1 USDC 
        // Setup: Lender supplies base token; Borrower supplies collateral.
        (uint agentId,,) = _createBorrowablePosition();
        
        // Should revert due to insufficient collateral
        vm.prank(borrower);
        vm.expectRevert(abi.encodeWithSelector(CometMainInterface.BorrowTooSmall.selector, smallBorrow));
        comet.withdraw(address(baseToken), smallBorrow, agentId);
    }

    // Test: Borrow with insufficient collateral - should revert
    function testBorrowRevertsWithInsufficientCollateral() public {
        uint largeBorrow = 81e6;    // borrow 81.1 USDC 
        // Setup: Lender supplies base token; Borrower supplies collateral.
        (uint agentId,,) = _createBorrowablePosition();
        
        // Should revert due to insufficient collateral
        vm.prank(borrower);
        vm.expectRevert(abi.encodeWithSelector(CometMainInterface.NotCollateralized.selector));
        comet.withdraw(address(baseToken), largeBorrow, agentId);
    }
}