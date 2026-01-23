// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.20;

import {BaseSetup} from "./BaseSetup.sol";
import {MockERC20} from "./mocks/MockERC20.sol";
import {MockPriceFeed} from "./mocks/MockPriceFeed.sol";

import "../../contracts/Comet.sol";
import "../../contracts/CometConfiguration.sol";
import "../../contracts/interfaces/CometMainInterface.sol";

/*
* @test: forge test --rpc-url http://127.0.0.1:8545 -vvvv --mc CollateralWithdrawTest --mt 
*/

contract CollateralWithdrawTest is BaseSetup {
    function setUp() override public {
        super.setUp();
    }

    function testWithdrawCollateral() public {
        uint256 collateralAmount = 500e18;  // 500 MAGIC
        _allocateCollateral(collateralAmount);

        // Supply 500e18 MAGIC
        vm.prank(borrower);
        comet.supply(address(collateralToken), collateralAmount);

        // Pre-Withdraw Assertion
        Portfolio memory p0Borrower = _getPortfolio(borrower);
        assertEq(p0Borrower._internal.COLLATERAL, collateralAmount, "p0Borrower internal MAGIC balance should be 500e18");
        assertEq(p0Borrower._external.COLLATERAL, 0, "p0Borrower external MAGIC balance should be 0");
        assertEq(_getTotalCollateralSupply(), collateralAmount, "Current supply should be 500e18");

        // Withdraw 500e18 MAGIC
        vm.prank(borrower);
        comet.withdraw(address(collateralToken), collateralAmount, 0);

        // Post-Withdraw Assertion
        Portfolio memory p1Borrower = _getPortfolio(borrower);
        assertEq(p1Borrower._internal.COLLATERAL, 0, "p1Borrower internal MAGIC balance should be 0");
        assertEq(p1Borrower._external.COLLATERAL, collateralAmount, "p1Borrower external MAGIC balance should be 500e18");
        assertEq(_getTotalCollateralSupply(), 0, "New supply should be 0");
    }
}