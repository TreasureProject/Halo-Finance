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
* @test: forge test --rpc-url http://127.0.0.1:8545 -vvvv --mc RepayAppliesDiscountTest --mt 
*/

contract RepayAppliesDiscountTest is BaseSetup {
    function setUp() override public {
        super.setUp();
    }

    // ========== Testing Reputation Score Changes During Repay ========== 

}