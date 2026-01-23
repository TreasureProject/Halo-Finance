// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Script, console2} from "forge-std/Script.sol";
import {TestMagicToken} from "../forge/test/mocks/MAGIC.sol";

/*
* @bash cmds: 
    - export RPC_URL=<rpc_url>
    - export PRIVATE_KEY=<private_key>
    - export ETHERSCAN_API_KEY=<etherscan_api_key>
    - forge script script/DeployMagicScript.s.sol:DeployMagicScript --rpc-url $RPC_URL --broadcast --verify --slow --via-ir --contracts script/ -vvvv
*/

contract DeployMagicScript is Script {
    function run() external {
        uint256 deployerPrivateKey = vm.envUint("PRIVATE_KEY");
        address deployer = vm.addr(deployerPrivateKey);

        console2.log("=== MAGIC TOKEN DEPLOYMENT STARTED ===");
        console2.log("Deployer:", deployer);
        console2.log("Chain ID:", block.chainid);
        console2.log("");

        vm.startBroadcast(deployerPrivateKey);

        TestMagicToken magicToken = new TestMagicToken();
        magicToken.mint(deployer, 10000e18);

        vm.stopBroadcast();

        console2.log("=== DEPLOYMENT SUCCESSFUL ===");
        console2.log("");
        console2.log("TOKEN INFORMATION:");
        console2.log("-> Address:", address(magicToken));
        console2.log("-> Name:", magicToken.name());
        console2.log("-> Symbol:", magicToken.symbol());
        console2.log("-> Deployer MAGIC Balance:", magicToken.balanceOf(deployer) / 1e18);
        console2.log("-> Total MAGIC Supply:", magicToken.totalSupply() / 1e18);
        console2.log("");

        console2.log("SAVE THIS ADDRESS:");
        console2.log("MAGIC_TOKEN = ", address(magicToken));
        console2.log("");
        console2.log("=== DEPLOYMENT COMPLETE ===");
    }
}