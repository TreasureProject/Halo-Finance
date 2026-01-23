// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Script, console2} from "forge-std/Script.sol";
import {TestUSDCToken} from "../forge/test/mocks/USDC.sol";

/*
* @bash cmds: 
    - export RPC_URL=<rpc_url>
    - export PRIVATE_KEY=<private_key>
    - export ETHERSCAN_API_KEY=<etherscan_api_key>
    - forge script script/DeployUSDCScript.s.sol:DeployUSDCScript --rpc-url $RPC_URL --broadcast --verify --slow --via-ir --contracts script/ -vvvv
*/

contract DeployUSDCScript is Script {
    function run() external {
        uint256 deployerPrivateKey = vm.envUint("PRIVATE_KEY");
        address deployer = vm.addr(deployerPrivateKey);

        console2.log("=== USDC TOKEN DEPLOYMENT STARTED ===");
        console2.log("Deployer:", deployer);
        console2.log("Chain ID:", block.chainid);
        console2.log("");

        vm.startBroadcast(deployerPrivateKey);

        TestUSDCToken usdcToken = new TestUSDCToken();
        usdcToken.mint(deployer, 10000e6);

        vm.stopBroadcast();

        console2.log("=== DEPLOYMENT SUCCESSFUL ===");
        console2.log("");
        console2.log("TOKEN INFORMATION:");
        console2.log("-> Address:", address(usdcToken));
        console2.log("-> Name:", usdcToken.name());
        console2.log("-> Symbol:", usdcToken.symbol());
        console2.log("-> Deployer USDC Balance:", usdcToken.balanceOf(deployer) / 1e6);
        console2.log("-> Total USDC Supply:", usdcToken.totalSupply() / 1e6);
        console2.log("");

        console2.log("SAVE THIS ADDRESS:");
        console2.log("USDC_TOKEN = ", address(usdcToken));
        console2.log("");
        console2.log("=== DEPLOYMENT COMPLETE ===");
    }
}