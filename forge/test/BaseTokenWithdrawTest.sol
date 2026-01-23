// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.20;

import {BaseSetup} from "./BaseSetup.sol";
import {MockERC20} from "./mocks/MockERC20.sol";
import {MockPriceFeed} from "./mocks/MockPriceFeed.sol";

import "../../contracts/Comet.sol";
import "../../contracts/CometConfiguration.sol";
import "../../contracts/interfaces/CometMainInterface.sol";

/*
* @test: forge test --rpc-url http://127.0.0.1:8545 -vvvv --mc BaseTokenWithdrawTest --mt 
*/

contract BaseTokenWithdrawTest is BaseSetup {
    function setUp() override public {
        super.setUp();
    }

    // Test: Supply and immediately withdraw
    function testSupplyAndWithdraw() public {
        uint baseSupplyAmount = 100e6;   // 100 USDC tokens

        // Lender supplies base token - should be successful
        _supplyBaseToken(lender, baseSupplyAmount);
        
        // Withdraw
        vm.prank(lender);
        comet.withdraw(address(baseToken), baseSupplyAmount, 0);
        
        // Balance should be back to original
        assertEq(baseToken.balanceOf(lender), baseSupplyAmount);
        assertEq(comet.balanceOf(lender), 0);
    }

    // ========== Edge Case Tests ========== 

}