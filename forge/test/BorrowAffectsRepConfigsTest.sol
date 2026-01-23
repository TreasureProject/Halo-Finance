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
* @test: forge test --rpc-url http://127.0.0.1:8545 -vvvv --mc BorrowAffectsRepConfigsTest --mt 
*/

contract BorrowAffectsRepConfigsTest is BaseSetup {
    function setUp() override public {
        super.setUp();
    }

    // ========== Testing Reputation Configs Changes During Borrow ========== 

    // Test: Basic reputation config change functionality
    function testRepConfigChangeWhenBorrowed() public {
        // Setup: Lender supplies base token; Borrower supplies collateral.
        (uint agentId,,) = _createBorrowablePosition();

        // Pre-Borrow Assertions
        (uint scoreMultiplier, uint baseSupplyOrBorrowRatio) = comet.getAgentReputationConfig(borrower);
        assertEq(scoreMultiplier, 0);
        assertEq(baseSupplyOrBorrowRatio, 0);
        
        // Borrower borrows 80 USDC
        _borrowBaseToken(borrower, 80e6, agentId);

        // Post-Borrow Assertions
        (uint score, uint scoreLastUpdatedAt) = comet.getAgentReputationScore(borrower);
        assertEq(score, 0);
        assertEq(scoreLastUpdatedAt, block.timestamp);
        (scoreMultiplier, baseSupplyOrBorrowRatio) = comet.getAgentReputationConfig(borrower);
        assertGt(scoreMultiplier, 0);
        assertGt(baseSupplyOrBorrowRatio, 0);
    }

    // Test: Reputation config change when borrowed multiple times
    function testRepConfigChangeWhenMultipleBorrowed() public {
        // Setup: Lender supplies base token; Borrower supplies collateral.
        (uint agentId,,) = _createBorrowablePosition();

        // Pre-Borrow Assertions
        (uint scoreMultiplier, uint baseSupplyOrBorrowRatio) = comet.getAgentReputationConfig(borrower);
        assertEq(scoreMultiplier, 0);
        assertEq(baseSupplyOrBorrowRatio, 0);
        
        // Borrower borrows 50 USDC
        _borrowBaseToken(borrower, 50e6, agentId);

        // Assertions for 1st borrow
        (scoreMultiplier, baseSupplyOrBorrowRatio) = comet.getAgentReputationConfig(borrower);
        assertGt(scoreMultiplier, 0);
        assertGt(baseSupplyOrBorrowRatio, 0);

        // Borrower borrows 30 more USDC
        _borrowBaseToken(borrower, 30e6, agentId);

        // Assertions for 2nd borrow
        (uint scoreMultiplierNew, uint baseSupplyOrBorrowRatioNew) = comet.getAgentReputationConfig(borrower);
        assertLt(scoreMultiplierNew, scoreMultiplier);
        assertGt(baseSupplyOrBorrowRatioNew, baseSupplyOrBorrowRatio);
    }
}