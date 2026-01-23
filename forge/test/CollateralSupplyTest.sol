// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.20;

import {BaseSetup} from "./BaseSetup.sol";
import {MockERC20} from "./mocks/MockERC20.sol";
import {MockPriceFeed} from "./mocks/MockPriceFeed.sol";

import "../../contracts/Comet.sol";
import "../../contracts/CometConfiguration.sol";
import "../../contracts/interfaces/CometMainInterface.sol";

/*
* @test: forge test --rpc-url http://127.0.0.1:8545 -vvvv --mc CollateralSupplyTest --mt 
*/

contract CollateralSupplyTest is BaseSetup {
    function setUp() override public {
        super.setUp();
    }

    // Test: Basic supply functionality
    function testSupplyCollateral() public {
        uint256 collateralAmount = 500e18;  // 500 MAGIC

        // Pre-supply Assertion
        Portfolio memory p0Borrower = _getPortfolio(borrower);
        assertEq(p0Borrower._internal.COLLATERAL, 0, "p0Borrower internal MAGIC balance should be 0");
        uint256 currentSupply = _getTotalCollateralSupply();
        assertEq(currentSupply, 0, "Current supply should be 0");
        
        // Supply 500e18 MAGIC
        _supplyCollateral(borrower, collateralAmount);

        // Post-supply Assertion
        Portfolio memory p1Borrower = _getPortfolio(borrower);
        assertEq(p1Borrower._internal.COLLATERAL, collateralAmount, "p1Borrower internal MAGIC balance should be 500e18");
        assertEq(p1Borrower._external.COLLATERAL, 0, "p1Borrower external MAGIC balance should be 0");

        uint256 newSupply = _getTotalCollateralSupply();
        assertEq(newSupply, collateralAmount, "Current supply should be 500e18");
    }
    
    // ========== Edge Case Tests ========== 

    // Test: Supply exceed collateral - should revert
    function testSupplyExceedsCollateralCap() public {
        // Try to supply more than cap
        uint excessAmount = collateralConfig.supplyCap + 1;
        _allocateCollateral(excessAmount, borrower);
        
        
        // Supply `excessAmount` MAGIC
        vm.prank(borrower);
        vm.expectRevert(abi.encodeWithSelector(CometMainInterface.SupplyCapExceeded.selector, collateralConfig.supplyCap, excessAmount));
        comet.supply(address(collateralToken), excessAmount);
    }
}