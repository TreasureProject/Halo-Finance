// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.20;

import {BaseSetup} from "./BaseSetup.sol";
import {MockERC20} from "./mocks/MockERC20.sol";
import {MockPriceFeed} from "./mocks/MockPriceFeed.sol";

import "../../contracts/Comet.sol";
import "../../contracts/CometConfiguration.sol";
import "../../contracts/interfaces/CometMainInterface.sol";

/*
* @test: forge test --rpc-url http://127.0.0.1:8545 -vvvv --mc LiquidationResetsRepScoreTest --mt 
*/

contract LiquidationResetsRepScoreTest is BaseSetup {
    function setUp() override public {
        super.setUp();
    }

    // Test: Reputation score configs get reset via absorb
    function testBasicLiquidationResetsRepConfigs() public {
        // Setup: Lender supplies liquidity, Borrower borrows by supplying collateral, borrower position becomes liquidable when collateral price drops.
        _createLiquidatablePosition();

        // Pre-Liquidation Assertions
        (uint scoreMultiplier, uint baseSupplyOrBorrowRatio) = comet.getAgentReputationConfig(borrower);
        assertGt(scoreMultiplier, 0);
        assertGt(baseSupplyOrBorrowRatio, 0);

        address[] memory accounts = new address[](1);
        accounts[0] = borrower;
        
        // liquidate borrower's position
        vm.prank(liquidator);
        comet.absorb(liquidator, accounts);

        // Pre-Liquidation Assertions
        (scoreMultiplier, baseSupplyOrBorrowRatio) = comet.getAgentReputationConfig(borrower);
        assertEq(scoreMultiplier, 0);
        assertEq(baseSupplyOrBorrowRatio, 0);
    }
}