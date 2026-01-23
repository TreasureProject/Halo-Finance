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
* @test: forge test --rpc-url http://127.0.0.1:8545 -vvvv --mc SupplyAffectsRepScoreTest --mt 
*/

contract SupplyAffectsRepScoreTest is BaseSetup {
    function setUp() override public {
        super.setUp();
    }

    // ========== Testing Reputation Score Changes During Base Token Supply ========== 

    // Test: Supply with basic reputation score change functionality
    function testRepScoreWhenSupplied() public {
        // Setup: Lender supplies base token
        uint256 baseSupplyAmount = 100e6;   // 100 USDC tokens

        // Pre-Supply Assertions
        (uint scoreMultiplier, uint baseSupplyOrBorrowRatio) = comet.getAgentReputationConfig(lender);
        assertEq(scoreMultiplier, 0);
        assertEq(baseSupplyOrBorrowRatio, 0);

        // Lender supplies base token - should be successful
        _supplyBaseToken(lender, baseSupplyAmount);

        // Post-Supply Assertions
        (uint score, uint scoreLastUpdatedAt) = comet.getAgentReputationScore(lender);
        assertEq(score, 0);
        assertEq(scoreLastUpdatedAt, block.timestamp);
        (scoreMultiplier, baseSupplyOrBorrowRatio) = comet.getAgentReputationConfig(lender);
        assertGt(scoreMultiplier, 0);
        assertGt(baseSupplyOrBorrowRatio, 0);
        

        // Fast forward 30 days
        vm.warp(block.timestamp + 30 days);

        // Assertions after skipping 30 days
        (score, scoreLastUpdatedAt) = comet.getAgentReputationScore(lender);
        assertGt(score, 0);
        assertEq(scoreLastUpdatedAt, block.timestamp);
        (scoreMultiplier, baseSupplyOrBorrowRatio) = comet.getAgentReputationConfig(lender);
        assertGt(scoreMultiplier, 0);
        assertGt(baseSupplyOrBorrowRatio, 0);
    }

    // Test: Lend 1% of total base token supply for 12 months
    function testRepScoreWhenSupplied1Pct() public {
        // Setup: Lender supplies 1% of total base token
        uint256 baseSupplyAmount = 100e6;   // 100 USDC tokens

        // Pre-Supply Assertions
        (uint scoreMultiplier, uint baseSupplyOrBorrowRatio) = comet.getAgentReputationConfig(lender);
        assertEq(scoreMultiplier, 0);
        assertEq(baseSupplyOrBorrowRatio, 0);

        // Lender supplies base token - should be successful
        _supplyBaseToken(lender, baseSupplyAmount);

        // Post-Supply Assertions
        (scoreMultiplier, baseSupplyOrBorrowRatio) = comet.getAgentReputationConfig(lender);
        assertEq(scoreMultiplier, 1e18);
        assertEq(baseSupplyOrBorrowRatio, 1e18);
        
        // Fast forward 365 days
        vm.warp(block.timestamp + 365 days);

        // Assertions after skipping 365 days
        (uint score, uint scoreLastUpdatedAt) = comet.getAgentReputationScore(lender);
        assertEq(score, 1e18);
        assertEq(scoreLastUpdatedAt, block.timestamp);
    }

    // Test: Lend more than 1% of total base token supply for 12 months
    function testRepScoreWhenSuppliedMoreThan1Pct() public {
        // Setup: Lender supplies more than 1% of total base token
        uint256 baseSupplyAmount = 1000e6;   // 1000 USDC tokens

        // Lender supplies base token - should be successful
        _supplyBaseToken(lender, baseSupplyAmount);

        // Post-Supply Assertions
        (,uint baseSupplyOrBorrowRatio) = comet.getAgentReputationConfig(lender);
        assertEq(baseSupplyOrBorrowRatio, 1e18);
        
        // Fast forward 365 days
        vm.warp(block.timestamp + 365 days);

        // Assertions after skipping 365 days
        (uint score,) = comet.getAgentReputationScore(lender);
        assertEq(score, 1e18);
    }

    // Test: Supply when utilization is 0
    function testRepScoreMultiplierAtZeroUtilization() public view {
        // Check initial utilization (should be 0)
        uint256 utilization = comet.getUtilization();
        assertEq(utilization, 0);
        
        // Multiplier should be SCALING_FACTOR when utilization is 0
        uint multiplier = comet.calculateRepScoreMultiplier(true);
        assertEq(multiplier, SCALING_FACTOR);
    }

    // Test: Supply with low utilization affects reputation multiplier
    function testRepScoreMultiplierAtLowUtilization() public {
        // Lender#1 supplies 50 USDC
        _supplyBaseToken(lender, 50e6);

        // Borrower supplies 1000 MAGIC as collateral
        _supplyCollateral(borrower, 1000e18);

        // Register `borrower` as agent.
        uint agentId = _registerAgent(borrower);

        // borrower borrows 5 USDC
        _borrowBaseToken(borrower, 5e6, agentId);

        // check initial utilization (should be 10%)
        uint256 utilization = comet.getUtilization();
        assertEq(utilization, 0.1e18);
        // check utilization is low
        assertLt(utilization, comet.supplyKink());
        
        // multiplier should be < SCALING_FACTOR when utilization < kink
        uint multiplier = comet.calculateRepScoreMultiplier(true);
        assertLt(multiplier, SCALING_FACTOR);
    }

    // Test: Supply with high utilization affects reputation multiplier
    function testRepScoreMultiplierAtHighUtilization() public {
        // Lender#1 supplies 50 USDC
        _supplyBaseToken(lender, 50e6);

        // Borrower supplies 1000 MAGIC as collateral
        _supplyCollateral(borrower, 1000e18);

        // Register `borrower` as agent.
        uint agentId = _registerAgent(borrower);

        // borrower borrows 45 USDC
        _borrowBaseToken(borrower, 45e6, agentId);

        // check initial utilization (should be 90%)
        uint256 utilization = comet.getUtilization();
        assertEq(utilization, 0.9e18);
        // check utilization is higher than kink
        assertGt(utilization, comet.supplyKink());
        
        // multiplier should be > SCALING_FACTOR when utilization > kink
        uint multiplier = comet.calculateRepScoreMultiplier(true);
        assertGt(multiplier, SCALING_FACTOR);
    }

    // Test: Supply with highest utilization affects reputation multiplier
    function testRepScoreMultiplierAtHighestUtilization() public {
        // Lender#1 supplies 50 USDC
        _supplyBaseToken(lender, 50e6);

        // Borrower supplies 1000 MAGIC as collateral
        _supplyCollateral(borrower, 1000e18);

        // Register `borrower` as agent.
        uint agentId = _registerAgent(borrower);

        // borrower borrows 50 USDC
        _borrowBaseToken(borrower, 50e6, agentId);

        // check initial utilization (should be 100%)
        uint256 utilization = comet.getUtilization();
        assertEq(utilization, 1e18);
        // check utilization is higher than kink
        assertGt(utilization, comet.supplyKink());
        
        // multiplier should be 3 times of SCALING_FACTOR when utilization is 100%
        uint multiplier = comet.calculateRepScoreMultiplier(true);
        assertEq(multiplier, 3 * SCALING_FACTOR);
    }

    // Test: Supply 1% of total base token at 90% utilization rate for 183 days
    function testRepScoreAt90PctUtilizationRate() public {
        // Lender#1 supplies 50 USDC
        _supplyBaseToken(lender, 50e6);

        // Borrower supplies 1000 MAGIC as collateral
        _supplyCollateral(borrower, 1000e18);

        // Register `borrower` as agent.
        uint agentId = _registerAgent(borrower);

        // borrower borrows 45 USDC
        _borrowBaseToken(borrower, 45e6, agentId);

        // Utilization rate should be 90%
        uint utilizationRate = comet.getUtilization();
        assertEq(utilizationRate, 0.9e18);

        // Lender supplies ~1% of total base token
        _supplyBaseToken(lender, 111e6);

        // Post-Supply Assertions
        (uint scoreMultiplier, uint baseSupplyOrBorrowRatio) = comet.getAgentReputationConfig(lender);
        assertEq(scoreMultiplier, 2e18);    // 2x scoreMultiplier
        assertEq(baseSupplyOrBorrowRatio, 1e18);
        
        // Fast forward 183 days
        vm.warp(block.timestamp + 183 days);

        // Assertions after skipping 183 days
        (uint score,) = comet.getAgentReputationScore(lender);
        assertGe(score, 1e18);
    }

    // Test: Lend 1% of total base token supply at 100% utilization rate for 122 days
    function testRepScoreAt100PctUtilizationRate() public {
        // Lender#1 supplies 50 USDC
        _supplyBaseToken(lender, 50e6);

        // Borrower supplies 1000 MAGIC as collateral
        _supplyCollateral(borrower, 1000e18);

        // Register `borrower` as agent.
        uint agentId = _registerAgent(borrower);

        // borrower borrows 50 USDC
        _borrowBaseToken(borrower, 50e6, agentId);

        // Utilization rate should be 100%
        uint utilizationRate = comet.getUtilization();
        assertEq(utilizationRate, 1e18);

        // Lender supplies ~1% of total base token
        _supplyBaseToken(lender, 111e6);

        // Post-Supply Assertions
        (uint scoreMultiplier, uint baseSupplyOrBorrowRatio) = comet.getAgentReputationConfig(lender);
        assertEq(scoreMultiplier, 3e18);    // 3x scoreMultiplier
        assertEq(baseSupplyOrBorrowRatio, 1e18);
        
        // Fast forward 122 days
        vm.warp(block.timestamp + 122 days);

        // Assertions after skipping 122 days
        (uint score,) = comet.getAgentReputationScore(lender);
        assertGe(score, 1e18);
    }
}