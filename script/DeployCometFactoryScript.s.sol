// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Script, console2} from "forge-std/Script.sol";
import {MockPriceFeed} from "../forge/test/mocks/MockPriceFeed.sol";

import "../contracts/CometFactory.sol";
import "../contracts/CometConfiguration.sol";

/*
* @bash cmds: 
    - source .env
    - forge script script/DeployCometFactoryScript.s.sol:DeployCometFactoryScript --rpc-url $RPC_URL --broadcast --verify --slow --via-ir --contracts script/ -vvvv
*/

contract DeployCometFactoryScript is Script {

    function run() external {
        uint256 deployerPrivateKey = vm.envUint("PRIVATE_KEY");
        address deployer = vm.addr(deployerPrivateKey);

        console2.log("=== COMET FACTORY CONTRACT DEPLOYMENT STARTED ===");
        console2.log("Deployer:", deployer);
        console2.log("Chain ID:", block.chainid);
        console2.log("");

        vm.startBroadcast(deployerPrivateKey);

        // Deploy Comet Factory Contract
        CometFactory factory = new CometFactory(deployer);

        vm.stopBroadcast();

        console2.log("=== COMET FACTORY CONTRACT DEPLOYMENT SUCCESSFUL ===");
        console2.log("");
        console2.log("COMET FACTORY CONTRACT INFORMATION:");
        console2.log("-> Address:", address(factory));
        console2.log("-> Owner:", factory.owner());

        console2.log("SAVE BELOW ADDRESSES:");
        console2.log("FACTORY = ", address(factory));
        console2.log("");
        console2.log("=== COMET FACTORY CONTRACT DEPLOYMENT COMPLETE ===");
    }
}