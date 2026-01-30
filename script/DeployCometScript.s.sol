// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Script, console2} from "forge-std/Script.sol";
import {MockPriceFeed} from "../forge/test/mocks/MockPriceFeed.sol";

import "../contracts/Comet.sol";
import "../contracts/CometConfiguration.sol";

/*
* @bash cmds: 
    - source .env
    - forge script script/DeployCometScript.s.sol:DeployCometScript --rpc-url $RPC_URL --broadcast --verify --slow --via-ir --contracts script/ -vvvv
*/

contract DeployCometScript is Script {
    uint64 internal constant PROTOCOL_FEE = 0.05e18;  // 5% protocol fee
    uint64 internal constant MAX_DISCOUNT = 0.3e18;  // 30% discount on protocol fee
    uint64 public constant SUPPLY_KINK = 0.8e18;  // 80%
    uint64 public constant BORROW_KINK = 0.8e18;  // 80%

    function run() external {
        string memory name = "Test Comet Token";
        string memory symbol = "TCT";

        address baseToken = vm.envAddress("BASE_TOKEN");
        address collateralToken = vm.envAddress("COLLATERAL");
        address identityRegistry = vm.envAddress("IDENTITY_REGISTRY");
        address basePriceFeed = vm.envAddress("BASE_PRICE_FEED");
        address collateralPriceFeed = vm.envAddress("COLLATERAL_PRICE_FEED");
        address governor = vm.envAddress("GOVERNOR_ADDRESS");
        address pauseGuardian = vm.envAddress("PAUSE_GUARDIAN_ADDRESS");
        address protocolFeeRecipient = vm.envAddress("PROTOCOL_FEE_RECIPIENT");

        uint256 deployerPrivateKey = vm.envUint("PRIVATE_KEY");
        address deployer = vm.addr(deployerPrivateKey);

        console2.log("=== COMET DEPLOYMENT STARTED ===");
        console2.log("Deployer:", deployer);
        console2.log("Chain ID:", block.chainid);
        console2.log("");

        vm.startBroadcast(deployerPrivateKey);

        // Setup Comet configuration
        CometConfiguration.CollateralConfig memory collateralConfig = CometConfiguration.CollateralConfig({
            asset: collateralToken,    
            priceFeed: collateralPriceFeed,    
            decimals: 18,
            borrowCollateralFactor: 0.8e18, // 80%
            liquidateCollateralFactor: 0.9e18, // 90%
            liquidationFactor: 0.93e18, // 93%(7% discount)
            supplyCap: 100_000 * 1e18 
        });

        CometConfiguration.Configuration memory config = CometConfiguration.Configuration({
            name: name,
            symbol: symbol,
            governor: governor,
            pauseGuardian: pauseGuardian,   
            identityRegistry: address(identityRegistry),
            baseToken: address(baseToken),  
            baseTokenPriceFeed: address(basePriceFeed),     
            supplyKink: SUPPLY_KINK,     // Below kink = lower rates, above kink = higher rates
            supplyPerYearInterestRateSlopeLow: 0.1e18,  // 10%
            supplyPerYearInterestRateSlopeHigh: 1.5e18, // 150%
            supplyPerYearInterestRateBase: 0.02e18,     // 2%
            borrowKink: BORROW_KINK, 
            borrowPerYearInterestRateSlopeLow: 0.1e18,  
            borrowPerYearInterestRateSlopeHigh: 1.5e18, 
            borrowPerYearInterestRateBase: 0.02e18, 
            storeFrontPriceFactor: 0.1e18,  // 10% discount
            trackingIndexScale: 1e15,   // 0.001 precision for reward calculations
            baseTrackingSupplySpeed: 1e3, // 0.001 reward tokens per second 
            baseTrackingBorrowSpeed: 2e3,  // 0.002 reward tokens per second 
            baseMinForRewards: 1e6, // $1.00 for 6-decimal base token
            protocolFee: PROTOCOL_FEE,
            maxDiscount: MAX_DISCOUNT,
            protocolFeeRecipient: protocolFeeRecipient,
            baseBorrowMin: 1e6, // $1.00 for 6-decimal base token
            targetReserves: 1000 * 1e6, // $1,000 target reserves
            collateralConfig: collateralConfig  // An approved collateral asset for this market. This collateral asset has its own risk parameters.
        });

        // Deploy Comet
        Comet comet = new Comet(config);
        
        // Initialize storage
        comet.initializeStorage();

        vm.stopBroadcast();

        console2.log("=== COMET DEPLOYMENT SUCCESSFUL ===");
        console2.log("");
        console2.log("COMET INFORMATION:");
        console2.log("-> Address:", address(comet));
        console2.log("-> Base Token:", comet.baseToken());
        console2.log("-> baseTokenPriceFeed:", comet.baseTokenPriceFeed());
        console2.log("-> Identity Registry:", comet.identityRegistry());
        console2.log("-> decimals:", comet.decimals());

        // Check asset info
        Comet.CollateralInfo memory collateralInfo = comet.getCollateralInfo();
        console2.log("-> Collateral Token:", collateralInfo.asset);
        console2.log("-> Collateral priceFeed:", collateralInfo.priceFeed);
        console2.log("-> Collateral Scale:", collateralInfo.scale);
        console2.log("-> Collateral SupplyCap:", collateralInfo.supplyCap);
        console2.log("-> Collateral borrowCollateralFactor:", collateralInfo.borrowCollateralFactor);
        console2.log("-> Collateral liquidateCollateralFactor:", collateralInfo.liquidateCollateralFactor);
        console2.log("-> Collateral liquidationFactor:", collateralInfo.liquidationFactor);
        console2.log("");

        console2.log("SAVE THIS ADDRESS:");
        console2.log("COMET = ", address(comet));
        console2.log("");
        console2.log("=== COMET DEPLOYMENT COMPLETE ===");
    }
}