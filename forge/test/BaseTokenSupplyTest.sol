// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.20;

import "forge-std/console.sol";

import {BaseSetup} from "./BaseSetup.sol";
import {MockERC20} from "./mocks/MockERC20.sol";
import {MockPriceFeed} from "./mocks/MockPriceFeed.sol";

import "../../contracts/Comet.sol";
import "../../contracts/CometConfiguration.sol";
import "../../contracts/interfaces/CometMainInterface.sol";

/*
* @test: forge test --rpc-url http://127.0.0.1:8545 -vvvv --mc BaseTokenSupplyTest --mt 
*/

contract BaseTokenSupplyTest is BaseSetup {
    function setUp() override public {
        super.setUp();
    }

    // Test: Basic supply functionality
    function testSupplyBase() public {
        uint256 supplyAmount = 100e6;

        // Pre-supply Assertion
        Portfolio memory p0Lender = _getPortfolio(lender);
        assertEq(p0Lender._internal.BASE, 0, "p0Lender internal USDC balance should be 0");
        uint256 currentSupply = _getTotalBaseSupply();
        assertEq(currentSupply, 0, "Current supply should be 0");

        // Supply 100 USDC
        _supplyBaseToken(lender, supplyAmount);
        
        // Post-supply Assertion
        Portfolio memory p1Lender = _getPortfolio(lender);
        assertEq(uint(p1Lender._internal.BASE), supplyAmount, "p1Lender internal USDC balance should be 100e6");
        assertEq(p1Lender._external.BASE, 0, "p1Lender external USDC balance should be 0");
        uint256 newSupply = _getTotalBaseSupply();
        assertEq(newSupply, supplyAmount, "New supply should be 100e6");
    }

    // Test: Multiple supplies aggregate correctly
    function testMultipleSupplies() public {
        uint256 supply1 = 1000e6;
        uint256 supply2 = 2000e6;
        uint256 supply3 = 3000e6;
        
        // Supply 1000e6 USDC
        _supplyBaseToken(lender, supply1);

        // Supply 2000e6 USDC
        _supplyBaseToken(lender, supply2);
        
        // Supply 3000e6 USDC
        _supplyBaseToken(lender, supply3);

        // Post-supply Assertion
        Portfolio memory p1Lender = _getPortfolio(lender);
        assertEq(uint(p1Lender._internal.BASE), supply1 + supply2 + supply3, "p1Lender internal USDC balance should be 6000e6");
        
        uint256 newSupply = _getTotalBaseSupply();
        assertEq(newSupply, supply1 + supply2 + supply3, "New supply should be 6000e6");
    }

    // Test: Supply with interest accrual
    function testSupplyWithInterestAccrual() public {
        uint supplyAmount = 1000e6;

        // Initial supply
        _supplyBaseToken(lender, supplyAmount);

        // Fast forward 365 days to accrue interest
        uint timeElapsed = 365 days;
        vm.warp(block.timestamp + timeElapsed);

        // Check balance with interest
        uint balanceWithInterest = uint(_baseBalanceOf(lender));
        assertGt(balanceWithInterest, supplyAmount);

        // Check supply index increased
        (uint64 supplyIndex,) = comet.getAccruedInterestIndices();
        assertGt(supplyIndex, BASE_INDEX_SCALE);
    }

    // Test: Supply to another address
    function testSupplyToAnotherAccount() public {
        uint256 supplyAmount = 100e6;
        _allocateBaseToken(supplyAmount, lender);
        address recipient = address(0x500);

        // Pre-supply Assertion
        Portfolio memory p0Recipient = _getPortfolio(recipient);
        assertEq(uint(p0Recipient._internal.BASE), 0, "p0Recipient internal USDC balance should be 0");
        Portfolio memory p0Lender = _getPortfolio(lender);
        assertEq(p0Lender._external.BASE, supplyAmount, "p0Lender external USDC balance should be 100e6");

        // Expect events
        vm.expectEmit(true, true, true, true);
        emit CometMainInterface.Supply(lender, recipient, supplyAmount);
        vm.expectEmit(true, true, true, true);
        emit CometMainInterface.Transfer(address(0), recipient, supplyAmount);

        // Supply 100e6 USDC
        vm.prank(lender);
        comet.supplyTo(recipient, address(baseToken), supplyAmount);
        
        // Post-supply Assertion
        Portfolio memory p1Recipient = _getPortfolio(recipient);
        assertEq(uint(p1Recipient._internal.BASE), supplyAmount, "p1Recipient internal USDC balance should be 100e6");
        Portfolio memory p1Lender = _getPortfolio(lender);
        assertEq(p1Lender._external.BASE, 0, "p1Lender external USDC balance should be 0");
    }
        
    // Test: Supply to from address
    function testSupplyFromAnotherAccount() public {
        uint256 supplyAmount = 100e6;
        _allocateBaseToken(supplyAmount, lender);
        address manager = address(0x500);

        // Pre-supply Assertion
        Portfolio memory p0Lender = _getPortfolio(lender);
        assertEq(uint(p0Lender._internal.BASE), 0, "p0Lender internal USDC balance should be 0");
        assertEq(p0Lender._external.BASE, supplyAmount, "p0Lender external USDC balance should be 100e6");

        // Setup allowance
        vm.prank(lender);
        baseToken.approve(manager, supplyAmount);

        // Expect events
        vm.expectEmit(true, true, true, true);
        emit CometMainInterface.Supply(lender, lender, supplyAmount);
        vm.expectEmit(true, true, true, true);
        emit CometMainInterface.Transfer(address(0), lender, supplyAmount);

        // Supply 100e6 USDC
        vm.prank(lender);
        comet.supplyFrom(lender, lender, address(baseToken), supplyAmount);
        
        // Post-supply Assertion
        Portfolio memory p1Lender = _getPortfolio(lender);
        assertEq(uint(p1Lender._internal.BASE), supplyAmount, "p1Lender internal USDC balance should be 100e6");
        assertEq(p1Lender._external.BASE, 0, "p1Lender external USDC balance should be 0");
    }

    // Test: Supply from without allowance - should revert
    function testSupplyFromWithoutAllowance() public {
        uint256 supplyAmount = 100e6;
        address manager = address(0x500);
        
        vm.prank(manager);
        vm.expectRevert(abi.encodeWithSelector(CometMainInterface.Unauthorized.selector));
        comet.supplyFrom(lender, lender, address(baseToken), supplyAmount);
    }
}