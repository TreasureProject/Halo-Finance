// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Script, console2} from "forge-std/Script.sol";
import "../contracts/ERC-8004/IdentityRegistry.sol";

/*
* @bash cmds: 
    - source .env
    - forge script script/DeployIdentityRegistryScript.s.sol:DeployIdentityRegistryScript --rpc-url $RPC_URL --broadcast --verify --slow --via-ir --contracts script/ -vvvv
*/

contract DeployIdentityRegistryScript is Script {
    string public constant AGENT_NAME = "Halo Finance Autonomous Agent";
    string public constant AGENT_SYMBOL = "NEAR";

    function run() external {
        uint256 deployerPrivateKey = vm.envUint("PRIVATE_KEY");
        address deployer = vm.addr(deployerPrivateKey);

        console2.log("=== IDENTITY REGISTRY DEPLOYMENT STARTED ===");
        console2.log("Deployer:", deployer);
        console2.log("Chain ID:", block.chainid);
        console2.log("");

        vm.startBroadcast(deployerPrivateKey);

        IdentityRegistry identityRegistry = new IdentityRegistry(deployer, AGENT_NAME, AGENT_SYMBOL);

        vm.stopBroadcast();

        console2.log("=== DEPLOYMENT SUCCESSFUL ===");
        console2.log("");
        console2.log("IDENTITY REGISTRY INFORMATION:");
        console2.log("-> Address:", address(identityRegistry));
        console2.log("-> Owner:", identityRegistry.owner());
        console2.log("-> Name:", identityRegistry.name());
        console2.log("-> Symbol:", identityRegistry.symbol());
        console2.log("");

        console2.log("SAVE THIS ADDRESS:");
        console2.log("IDENTITY_REGISTRY = ", address(identityRegistry));
        console2.log("");
        console2.log("=== DEPLOYMENT COMPLETE ===");
    }
}