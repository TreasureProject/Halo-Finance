// SPDX-License-Identifier: BUSL-1.1
pragma solidity ^0.8.20;

/**
 * @title Compound's Comet Configuration Interface
 * @author Compound
 */
contract CometConfiguration {
    struct Configuration {
        // copied from ExtConfiguration
        string name;
        string symbol;

        // =============== Core Protocol Addresseses ===============
        address governor;   // a Multi-sig wallet controlled by Halo governance.
        address pauseGuardian;  // a Security team address for rapid response, Can pause supply/withdraw/transfer/absorb/buy functions. 
        address identityRegistry;   // an identity reegistry contract controlled by Halo governance.
        address baseToken;  // The primary borrowable asset in this market, Usually a stablecoin like USDC, USDT.
        address baseTokenPriceFeed; // Oracle for base token price (usually $1 for stablecoins).

        // =============== Interest Rate Model Parameters ===============
        // Supply Rate Parameters(for Lenders). 
        uint64 supplyKink;  // The utilization rate threshold at which the supply interest rate model/slope changes (in wei, where 1e18 = 100%, 0.8e18 = 80% utilization).
        uint64 supplyPerYearInterestRateSlopeLow;   // interest rate slope when utilization < kink (per year, in wei, where 0.1e18 = 10% APR slope below kink).
        uint64 supplyPerYearInterestRateSlopeHigh;  // interest rate slope when utilization > kink (per year, in wei, where 1.5e18 = 150% APR slope above kink).
        uint64 supplyPerYearInterestRateBase;   // The annual base supply interest rate (at 0% utilization, in wei, where 0.02e18 = 2% APR base rate). Even with no borrowing, suppliers earn minimum yield.

        // Borrow Rate Parameters: 
        // Same concepts as supply rates but for borrowers. Borrow rates are typically higher than supply rates (spread). 
        // Example: Supply rate at 50% util: 5% APR, Borrow rate at 50% util: 7% APR, Spread: 2% APR goes to protocol reserves. 
        uint64 borrowKink;
        uint64 borrowPerYearInterestRateSlopeLow;   
        uint64 borrowPerYearInterestRateSlopeHigh;
        uint64 borrowPerYearInterestRateBase;   // The base borrow interest rate (per year, in wei).

        // =============== Collateral & Liquidation Parameters ===============
        uint64 storeFrontPriceFactor;   // Discount factor for buying collateral during liquidations (in wei, where 0.1e18 = 10% discount). 

        // =============== Reward System Parameters ===============
        uint64 trackingIndexScale;  // Scaling factor for reward tracking indices (used for rewards, in wei, where 1e15 = 0.001 precision for reward calculations). Prevents rounding errors in reward distribution. 
        uint64 baseTrackingSupplySpeed; // The speed at which supply rewards are tracked (per second, in trackingIndexScale, in wei, where 1e15 = 0.001 reward tokens per second). Higher speed = faster reward accumulation.
        uint64 baseTrackingBorrowSpeed; // The speed at which borrow rewards are tracked (per second, in trackingIndexScale, in wei, where 2e15 = 0.002 reward tokens per second). Higher speed = faster reward accumulation.
        uint104 baseMinForRewards;  // The minimum base token balance (in wei, where 1e6 = $1.00 for 6-decimal base token) required to be eligible for rewards. Prevents dust accounts from claiming rewards.

        // =============== Protocol Fee Configuration ===============
        uint64 protocolFee;
        uint64 maxDiscount;
        address protocolFeeRecipient;

        // =============== Risk Management Parameters ===============
        uint104 baseBorrowMin;  // The minimum amount of base token that can be borrowed to prevent micro-borrows (in wei). Gas costs make small borrows uneconomical.
        uint104 targetReserves; // Target amount of base token reserves(in wei, where 1000 * 1e6 = $1,000 target reserves) the protocol should maintain. When reserves exceed target, collateral becomes available for purchase.

        // =============== Collateral Asset Configuration ===============
        CollateralConfig collateralConfig;   // An approved collateral asset for this market. This collateral asset has its own risk parameters.
    }

    // =============== Collateral Asset Configuration ===============
    struct CollateralConfig {
        address asset;  // The address of the collateral token.
        address priceFeed;  // The address of the price feed for the collateral token. 
        uint8 decimals; // The number of decimals of the collateral token (e.g. 18 for MAGIC)
        uint64 borrowCollateralFactor;  // The factor (in wei, e.g., 0.8e18 for 80%) determining how much value of the collateral can be borrowed against. 
        uint64 liquidateCollateralFactor;   // The factor (in wei, e.g., 0.9e18 for 90%) at which a position can be liquidated (must be higher than borrowCollateralFactor). 
        uint64 liquidationFactor;   // The factor (in wei, e.g., 0.93e18 for 93%) used in liquidation to determine the discount(0.93e18 = 7% discount) when buying collateral. 
        uint128 supplyCap;  // The maximum amount of the collateral token that can be supplied (in wei). 
    }
}
