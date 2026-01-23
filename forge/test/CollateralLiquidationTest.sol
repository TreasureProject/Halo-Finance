// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.20;

import {BaseSetup} from "./BaseSetup.sol";
import {MockERC20} from "./mocks/MockERC20.sol";
import {MockPriceFeed} from "./mocks/MockPriceFeed.sol";

import "../../contracts/Comet.sol";
import "../../contracts/CometConfiguration.sol";
import "../../contracts/interfaces/CometMainInterface.sol";

/*
* @test: forge test --rpc-url http://127.0.0.1:8545 -vvvv --mc CollateralLiquidationTest --mt 
*/

contract CollateralLiquidationTest is BaseSetup {
    function setUp() override public {
        super.setUp();
    }

    // Test: Basic liquidation via absorb
    function testBasicLiquidation() public {
        // Setup: Lender supplies liquidity, Borrower borrows by supplying collateral, borrower position becomes liquidable when collateral price drops.
        (,,, uint collateralAmount) = _createLiquidatablePosition();
        
        // Verify position is liquidatable
        assertTrue(comet.isLiquidatable(borrower));

        uint totalCollateralSupplyBefore = comet.totalCollateralSupply();

        address[] memory accounts = new address[](1);
        accounts[0] = borrower;

        // expect events
        vm.expectEmit(true, true, true, true);
        emit CometMainInterface.AbsorbCollateral(liquidator, borrower, address(collateralToken), collateralAmount, 8800000000);
        
        // liquidate borrower's position
        vm.prank(liquidator);
        comet.absorb(liquidator, accounts);

        // Verify liquidation effects
        uint remainingDebt = comet.borrowBalanceOf(borrower);
        uint remainingCollateral = comet.agentCollateralSupply(borrower);
        uint totalCollateralSupplyAfter = comet.totalCollateralSupply();

        // Debt should be reduced 
        assertEq(remainingDebt, 0);

        // Collateral should be seized
        assertEq(remainingCollateral, 0);

        // Total collateral supply should decrease
        assertEq(totalCollateralSupplyAfter, totalCollateralSupplyBefore - collateralAmount);

        // Liquidator points should be updated
        (uint32 numAbsorbs, uint64 numAbsorbed, uint128 approxSpend,) = comet.liquidatorPoints(liquidator);
        assertEq(numAbsorbs, 1);
        assertEq(numAbsorbed, 1);
        assertGt(approxSpend, 0);
    }
}