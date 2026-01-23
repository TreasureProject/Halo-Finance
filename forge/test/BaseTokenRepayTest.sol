// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.20;

import "forge-std/console.sol";

import {BaseSetup} from "./BaseSetup.sol";
import {MockERC20} from "./mocks/MockERC20.sol";
import {MockPriceFeed} from "./mocks/MockPriceFeed.sol";

import "../../contracts/Comet.sol";
import "../../contracts/CometConfiguration.sol";
import {CometMainInterface} from "../../contracts/interfaces/CometMainInterface.sol";

/*
* @test: forge test --rpc-url http://127.0.0.1:8545 -vvvv --mc BaseTokenRepayTest --mt 
*/

contract BaseTokenRepayTest is BaseSetup {
    function setUp() override public {
        super.setUp();
    }

    // Test: Partial repayment without interest
    function testPartialRepaymentWithoutInterest() public {
        // Setup: Lender supplies base token; Borrower supplies collateral and borrows base token.
        (, uint borrowAmount,,) = _createLoanRepayblePosition();
        uint repayAmount = borrowAmount / 2;

        // Pre-repay Assertion
        uint totalBaseSupplyBeforeRepay = baseToken.balanceOf(address(comet));
        assertGe(totalBaseSupplyBeforeRepay, 0);
        uint totalBorrowBefore = _getTotalBorrow();
        assertGe(totalBorrowBefore, borrowAmount);
        uint borrowBalanceBefore = comet.borrowBalanceOf(borrower);
        assertEq(borrowBalanceBefore, borrowAmount);

        // Expect event
        vm.expectEmit(true, true, true, true);
        emit CometMainInterface.Supply(borrower, borrower, repayAmount);

        // Borrower repays base token - should be successful
        vm.prank(borrower);
        comet.supply(address(baseToken), repayAmount);

        // Post-repay Assertion
        uint borrowBalance = comet.borrowBalanceOf(borrower);
        assertEq(borrowBalance, borrowBalanceBefore - repayAmount, "Borrow balance should be 0");
        uint baseBalanceAfterRepay = baseToken.balanceOf(borrower);
        assertEq(baseBalanceAfterRepay, borrowAmount - repayAmount);
        uint totalBorrowAfter = _getTotalBorrow();
        assertEq(totalBorrowAfter, totalBorrowBefore - repayAmount);
    }
        
    // Test: Full repayment without interest
    function testFullRepaymentWithoutInterest() public {
        // Setup: Lender supplies base token; Borrower supplies collateral and borrows base token.
        (, uint borrowAmount,,) = _createLoanRepayblePosition();

        // Pre-repay Assertion
        uint totalBaseSupplyBeforeRepay = baseToken.balanceOf(address(comet));
        assertGe(totalBaseSupplyBeforeRepay, 0);
        uint totalBorrowBefore = _getTotalBorrow();
        assertGe(totalBorrowBefore, borrowAmount);
        uint borrowBalanceBefore = comet.borrowBalanceOf(borrower);
        assertEq(borrowBalanceBefore, borrowAmount);

        // Expect event
        vm.expectEmit(true, true, true, true);
        emit CometMainInterface.Supply(borrower, borrower, borrowAmount);

        // Borrower repays base token - should be successful
        vm.prank(borrower);
        comet.supply(address(baseToken), borrowAmount);

        // Post-repay Assertion
        uint borrowBalance = comet.borrowBalanceOf(borrower);
        assertEq(borrowBalance, 0, "Borrow balance should be 0");
        uint baseBalanceAfterRepay = baseToken.balanceOf(borrower);
        assertEq(baseBalanceAfterRepay, 0);
        uint totalBorrowAfter = _getTotalBorrow();
        assertEq(totalBorrowAfter, totalBorrowBefore - borrowAmount);
    }

    // Test: Repayment with accrued interest
    function testFullRepaymentWithAccruedInterest() public {
        // Setup: Lender supplies base token; Borrower supplies collateral and borrows base token.
        (, uint borrowAmount,,) = _createLoanRepayblePosition();
        
        // Accrue interest for 1 year
        _accrueInterest(borrower, 365 days);
        
        uint debtWithInterest = comet.borrowBalanceOf(borrower);
        assertGt(debtWithInterest, borrowAmount, "Debt should increase with interest");
        
        // Calculate interest accrued
        uint interestAccrued = debtWithInterest - borrowAmount;
        assertGt(interestAccrued, 0, "Interest should be positive");

        uint totalDebtToPay = comet.debtAfterProtocolFeeAndDiscount(borrower);
        assertGt(totalDebtToPay, debtWithInterest, "Total debt should increase with protocol fee");

        // Calculate protocol fee
        uint totalProtocolFee = totalDebtToPay - debtWithInterest;
        assertGt(totalProtocolFee, 0, "Total protocol fee should be positive");

        // mint interestAccrued + totalProtocolFee
        _allocateBaseToken(interestAccrued + totalProtocolFee, borrower);
        
        // Repay total debt at once 
        vm.prank(borrower);
        comet.supply(address(baseToken), totalDebtToPay);
        
        // there should be no remaining debt 
        assertEq(comet.borrowBalanceOf(borrower), 0, "All debt should be repaid");
    }

    // Test: Repayment with accrued interest
    function testMultipleRepaymentWithAccruedInterest() public {
        // Setup: Lender supplies base token; Borrower supplies collateral and borrows base token.
        (, uint borrowAmount,,) = _createLoanRepayblePosition();
        
        // Accrue interest for 1 year
        _accrueInterest(borrower, 365 days);
        
        uint debtWithInterest = comet.borrowBalanceOf(borrower);
        assertGt(debtWithInterest, borrowAmount, "Debt should increase with interest");
        
        // Calculate interest accrued
        uint interestAccrued = debtWithInterest - borrowAmount;
        assertGt(interestAccrued, 0, "Interest should be positive");

        uint totalDebtToPay = comet.debtAfterProtocolFeeAndDiscount(borrower);
        assertGt(totalDebtToPay, debtWithInterest, "Total debt should increase with protocol fee");
        
        // Repay original principal only
        vm.prank(borrower);
        comet.supply(address(baseToken), borrowAmount);
        
        // Should still have remaining debt
        uint remainingDebt = comet.borrowBalanceOf(borrower);
        assertGt(remainingDebt, 0);

        uint finalDebtToPay = comet.debtAfterProtocolFeeAndDiscount(borrower);
        assertGt(finalDebtToPay, 0);

        // mint interest interest amount
        _allocateBaseToken(finalDebtToPay, borrower);
        
        // Repay the interest
        vm.prank(borrower);
        comet.supply(address(baseToken), finalDebtToPay);
        
        assertEq(comet.borrowBalanceOf(borrower), 0, "All debt should be repaid");
    }
}