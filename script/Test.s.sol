// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Script, console2} from "forge-std/Script.sol";

/*
* @bash cmds: 
    - source .env
    - forge script script/Test.s.sol:TestScript --rpc-url $RPC_URL --broadcast --verify --slow --via-ir --contracts script/ -vvvv --aws
*/

contract TestScript is Script {
    uint64 internal constant PROTOCOL_FEE = 0.05e18;  // 5% protocol fee
    uint64 internal constant MAX_DISCOUNT = 0.3e18;  // 30% discount on protocol fee
    uint64 public constant SUPPLY_KINK = 0.8e18;  // 80%
    uint64 public constant BORROW_KINK = 0.8e18;  // 80%

    function run() external {

        vm.startBroadcast();
        address deployer = vm.envAddress("DEPLOYER_ADDRESS");

        console2.log("=== COMET DEPLOYMENT STARTED ===");
        console2.log("Deployer:", deployer);
        console2.log("Chain ID:", block.chainid);
        console2.log("");
    }
}
