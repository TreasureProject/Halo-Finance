# Halo Finance Market Protocol Documentation
Halo Finance is a fork of Compound V3 that creates isolated lending markets where only registered agents (per ERC-8004: Trustless Agents) can borrow.

## Overview 
Halo Finance V1 is a decentralized money market protocol forked from Compound V3, featuring a single-collateral lending system with a unique agent reputation scoring mechanism. The protocol enables users to supply base assets (typically stablecoins) and borrow against collateral assets (like MAGIC), with built-in mechanisms like liquidation, reward distribution, protocol fee, discount on fee based on agent's reputation score etc. 

The Halo v1 deployment will launch with a single MAGIC ⇄ USD market on Abstract. This deliverable includes two components: the Compound fork and a light adjustment to ERC-8004 registries for our use case.

## Usage Flow
1. Supplying Assets:
```solidity
// Supply base token
comet.supply(baseToken, amount);

// Supply collateral
comet.supply(collateralAsset, collateralAmount);
```
2. Agent Registration
```solidity
agentId = agentRegistry.registerFor(to, tokenUri);
```
3. Borrowing
```solidity
// First supply collateral
comet.supply(collateralAsset, collateralAmount);

// Then borrow base token
comet.withdraw(baseToken, borrowAmount, agentId);
```
4. Repaying Debt
```solidity
// Repay full debt
comet.supply(baseToken, type(uint256).max);

// Repay specific amount
comet.supply(baseToken, repayAmount);
```
5. Liquidating Position
```solidity
// liquidate borrower's position
comet.absorb(liquidator, accounts);
```
6. Withdrawing base token with rewards
```solidity
comet.withdraw(baseToken, withdrawAmount, 0);
```
7. Withdrawing collateral
```solidity
comet.withdraw(collateralAsset, collateralAmount, 0);
```
8. Checking Borrow Position's Health
```solidity
// Check if position is healthy
bool healthy = comet.isBorrowCollateralized(agentAddress);

// Check if position can be liquidated
bool liquidatable = comet.isLiquidatable(agentAddress);
```
9. Checking agent's total debt(initial borrow balance + interest).
```solidity
uint totalDebt = comet.borrowBalanceOf(agentAddress);
```
10. Checking agent's total debt to pay(initial borrow balance + interest + protocolFee - discount).
```solidity
uint totalDebtToPay = comet.debtAfterProtocolFeeAndDiscount(agentAddress);
```
11. Checking agent's total base token supply(initial supply + rewards)
```solidity
comet.balanceOf(agentAddress);
```

## Architecture

### Key Features
1. Agent Reputation System
- 0 - 1 scoring based reputation system to incentivise good actors.
- Tracks agents behavior and provides fee discounts based on reputation.
- Agents with good reputation scores get discounts(up-to 100%) on protocol fees.
- Dynamic scoring based on utilization rates and position size.
- Rewards long-term, responsible market participants.

2. Single-Collateral Market
- Supports only one base token (e.g., USDC) to lend/borrow.
- Supports only one collateral token (e.g., MAGIC) to borrow against.
- Simplified risk management compared to multi-collateral systems.

3. Protocol Fees with Discounts
- Charged on borrowing activities.
- Discounts applied based on reputation score.
- Fees accrue to protocol reserves.

4. Interest Rate Model
- Kinked interest rate curves for both supply and borrow.
- Utilization-based rates that increase above optimal thresholds.
- Separate parameters for lenders(e.g. `supplyKink`) and borrowers(e.g. `borrowKink`).

### Core Contracts
- `Comet` - Main implementation contract to deploy money market. 
- `CometFactory` - Factory contract to deploy new money markets by the contract owner only. 
- `IdentityRegistry` - Identity registry contract to register borrowing agents.

### Core Components
#### Configuration:
```solidity
struct Configuration {
    address governor;           // Multi-sig governance
    address pauseGuardian;      // Emergency pauser
    address identityRegistry;   // Agent registry
    address baseToken;          // Borrowable asset (e.g., USDC)
    address baseTokenPriceFeed; // Price oracle
    address extensionDelegate;  // Upgrade delegate
    
    // Interest Rate Parameters
    uint64 supplyKink;
    uint64 supplyPerYearInterestRateSlopeLow;
    uint64 supplyPerYearInterestRateSlopeHigh;
    uint64 supplyPerYearInterestRateBase;
    
    uint64 borrowKink;
    uint64 borrowPerYearInterestRateSlopeLow;
    uint64 borrowPerYearInterestRateSlopeHigh;
    uint64 borrowPerYearInterestRateBase;
    
    // Collateral Parameters
    uint64 storeFrontPriceFactor;
    
    // Reward Parameters
    uint64 trackingIndexScale;
    uint64 baseTrackingSupplySpeed;
    uint64 baseTrackingBorrowSpeed;
    uint104 baseMinForRewards;
    
    // Fee Configuration
    uint64 protocolFee;
    uint64 maxDiscount;
    address protocolFeeRecipient;
    
    // Risk Parameters
    uint104 baseBorrowMin;
    uint104 targetReserves;
    
    // Collateral Configuration
    CollateralConfig collateralConfig;
}
```

#### Agent Positions:
```solidity
struct AgentBasic {
    int104 principal;           // Net base position (+supplied, -borrowed)
    uint64 baseTrackingIndex;   // Reward snapshot index
    uint64 baseTrackingAccrued; // Unclaimed rewards
    uint8 _reserved;
}

// Single base token balance(+supplied, -borrowed) per agent and other basic data
mapping(address => AgentBasic) public agentBasic;

// Single collateral balance per agent
mapping(address => uint128) public agentCollateralSupply;
```

#### Reputation System:
```solidity
struct AgentRepScore {
    uint score;                 // Accumulated reputation points
    uint scoreMultiplier;       // Current multiplier (based on utilization)
    uint baseSupplyOrBorrowRatio; // Position size relative to expected maximum
    uint lastScoreUpdatedAt;    // Last update timestamp
}

// Tracking agent's reputation score based on their lending/borrowing activities.
mapping(address => AgentRepScore) internal agentsReputationScores;
```

### Key Mechanisms
1. Supply & Borrow
- Base Asset Operations:
  - Supply: Deposit base token to earn interest.
  - Borrow: Take out loans against collateral.
  - Withdraw: Remove base token from supply.
- Collateral Operations:
  - Supply Collateral: Deposit collateral to enable borrowing.
  - Withdraw Collateral: Remove collateral (if position remains healthy).

2. Interest/Rewards Accrual
- Base Indices:
  - `baseSupplyIndex`: Tracks accumulated interest for suppliers.
  - `baseBorrowIndex`: Tracks accumulated interest for borrowers.
  - Updates continuously based on utilization rate.
- Reward Indices: 
  - `trackingSupplyIndex`: Tracks reward distribution for suppliers.
  - `trackingBorrowIndex`: Tracks reward distribution for borrowers.
  - Updates based on reward speeds and eligible balances.

3. Interest Rate Models
- Supply Rates:
```solidity
if utilization ≤ supplyKink:
    rate = supplyPerSecondInterestRateBase + 
           (supplyPerSecondInterestRateSlopeLow × utilization)
else:
    rate = supplyPerSecondInterestRateBase + 
           (supplyPerSecondInterestRateSlopeLow × supplyKink) +
           (supplyPerSecondInterestRateSlopeHigh × (utilization - supplyKink))
```
- Borrow Rates:
```solidity
if utilization ≤ borrowKink:
    rate = borrowPerSecondInterestRateBase + 
           (borrowPerSecondInterestRateSlopeLow × utilization)
else:
    rate = borrowPerSecondInterestRateBase + 
           (borrowPerSecondInterestRateSlopeLow × borrowKink) +
           (borrowPerSecondInterestRateSlopeHigh × (utilization - borrowKink))
```

4. Reputation Scoring
- Score Calculation:
```solidity
repScore = (baseSupplyOrBorrowRatio × scoreMultiplier × elapsedTime) / SECONDS_PER_YEAR;
```
- Multiplier Logic:
  - For Lenders: Increases with utilization up to kink, then accelerates.
  - For Borrowers: Increases with utilization up to kink, then accelerates.
  - Scoring: up-to 1x multiplier at optimal utilization, up-to 2x at 100%, up-to 3x at 100%.

5. Protocol Fees
- Fee Calculation:
```solidity
totalFee = (debt × protocolFeeInPct) / FACTOR_SCALE;
discount = (totalFee × reputationScore × maxDiscountInPct) / FACTOR_SCALE²;
finalFee = totalFee - discount;
```

<!-- Early User Incentives
Enhanced rewards for early adopters (first 26 weeks)
Encourages protocol bootstrapping -->

6. Liquidations
- Conditions for Liquidation:
  - Agent's borrow position exceeds liquidation collateral factor.
  - Protocol absorbs underwater positions.
  - Liquidators can buy collateral at a discount.
- Absorption Process:
  - Protocol takes over agent's collateral.
  - Debt is added to protocol reserves.
  - Liquidators earn points for participating. 

### Important Functions
- Agent Operations:
  - `supply()` / `supplyTo()` / `supplyFrom()` - Supply assets
  - `withdraw()` / `withdrawTo()` / `withdrawFrom()` - Withdraw assets
  - `transfer()` / `transferFrom()` - Transfer base token
  - `transferAsset()` / `transferAssetFrom()` - Transfer collateral
- Protocol Management:
  - `pause()` - Pause specific operations
  - `withdrawReserves()` - Withdraw protocol reserves (governor only)
  - `approveThis()` - Grant token approvals (governor only)
- Liquidation:
  - `absorb()` - Liquidate underwater accounts
  - `buyCollateral()` - Purchase collateral from protocol
- Queries (Read-Only)
  - `balanceOf()` - Get agent's inital base token supply + rewards
  - `borrowBalanceOf()` - Get agent's inital borrow balance + interest 
  - `isBorrowCollateralized()` - Check if agent's borrow position is healthy
  - `isLiquidatable()` - Check if agent's borrow position can be liquidated
  - `getUtilization()` - Get current market utilization
  - `getAgentReputationScore()` - Get agent's reputation score

<!-- ### Important Function Details
``
- Permission: 
- Description: 
- Parameters: 
  - 
  - 
  - 
  - 
  - 
- Requirements: 
  - 
  - 
  - 
  - 
  - 
- Emits: 
- Important Notes:
  - 
  - 
  -  -->


### Safety/Security Features
- Collateral Factors:
  - Borrow Collateral Factor: Maximum borrow against collateral (e.g., 80%, expressed in `0.8e18`)
  - Liquidate Collateral Factor: Threshold for liquidation (e.g., 90%, expressed in `0.9e18`)
  - Liquidation Factor: Discount applied during liquidations (e.g., 93%, expressed in `0.93e18`) 
- Protocol Limits:
  - `baseBorrowMin`: Minimum borrow amount (to prevent micro-borrows)
  - `baseMinForRewards`: Minimum balance to earn rewards
  - `targetReserves`: Target protocol reserves
  - `supplyCap`: Maximum collateral supply 
- Reentrancy Protection
  - Non-reentrant modifier on all state-changing functions.
  - Prevents recursive calls during execution.

- Pause Mechanism
  - Governor or pause guardian can pause specific operations:
    - Supply
    - Transfer
    - Withdraw
    - Absorb (liquidations)
    - Buy collateral

- Access Control
  - Governor: Administrative rights (withdraw reserves, approve managers).
  - Pause Guardian: Emergency pausing rights.
  - Identity Registry: Manages agent registration and permissions.

- Input Validation
  - Safe math operations to prevent overflows.
  - Boundary checks on all user inputs.
  - Price feed sanity checks.

## Security Considerations
1. Economic Security
- Utilization rates affect interest rates
- Protocol fees must balance incentives
- Reputation system should align with protocol health

2. Oracle Security
- Relies on external price feeds
- Price feed manipulation could affect liquidations
- Use decentralized, resilient oracle solutions(e.g. chanlink)

3. Collateral Risk
- Single collateral system concentrates risk
- Collateral token volatility affects system health
- Regular monitoring of collateral quality required

4. Governance Risks
- Governor controls critical functions
- Timelocks and multi-sig recommended for production
- Emergency pause guardian provides safety

## Halo V1 Main Contracts

**[Comet.sol](https://github.com/TreasureProject/Halo-Finance/blob/main/contracts/ERC-8004/IdentityRegistry.sol)** - Contract that inherits `CometMainInterface.sol` and is the implementation for most of Comet's core functionalities. 

**[Comet.sol](https://github.com/TreasureProject/Halo-Finance/blob/main/contracts/Comet.sol)** - Contract that inherits `CometMainInterface.sol` and is the implementation for most of Comet's core functionalities. 

**[CometFactory.sol](https://github.com/compound-finance/comet/blob/main/contracts/CometFactory.sol)** - Contract that inherits `CometConfiguration.sol` and `Ownable2Step.sol` and is used to deploy new versions of `Comet.sol`. This contract will mainly be called by the Configurator during the governance upgrade process.

**[CometMainInterface.sol](https://github.com/compound-finance/comet/blob/main/contracts/CometMainInterface.sol)** - Abstract contract that inherits `CometCore.sol` and contains all the functions and events for `Comet.sol`.

**[CometCore.sol](https://github.com/compound-finance/comet/blob/main/contracts/CometCore.sol)** - Abstract contract that inherits `CometStorage.sol`, `CometConfiguration.sol`, and `CometMath.sol`. This contracts contains functions and constants that are shared between `Comet.sol` and `CometExt.sol`.

**[CometStorage.sol](https://github.com/compound-finance/comet/blob/main/contracts/CometStorage.sol)** - Contract that defines the storage variables used for the Comet protocol.

**[CometConfiguration.sol](https://github.com/compound-finance/comet/blob/main/contracts/CometConfiguration.sol)** - Contract that defines the configuration structs passed into the constructors for `Comet.sol` and `CometExt.sol`.

**[CometMath.sol](https://github.com/compound-finance/comet/blob/main/contracts/CometMath.sol)** - Contract that defines math functions that are used throughout the Comet codebase.

## Getting started

1. Clone the repo
2. Run `yarn install`

## Env variables

The following env variables are used in the repo. One way to set up these env
variables is to create a `.env` in the root directory of this repo.

Required env variables:

```
RPC_MAINNET=
RPC_ARBITRUM=
RPC_BASE=
RPC_SEPOLIA=

PRIVATE_KEY=
RPC_URL=
ETHERSCAN_API_KEY=

BASE_TOKEN=""
COLLATERAL=""
IDENTITY_REGISTRY=""
BASE_PRICE_FEED=""
COLLATERAL_PRICE_FEED=""
GOVERNOR_ADDRESS=""
PAUSE_GUARDIAN_ADDRESS=""
PROTOCOL_FEE_RECIPIENT=""
```

### Build contracts

Compiles contracts.

`yarn build`

### Lint contracts

Contract linting is done via [Solhint](https://github.com/protofire/solhint).

```
yarn lint-contracts
yarn lint-contracts:fix // will attempt to automatically fix errors
```

Solhint configuration is saved in `.solhint.json`.

<!-- ### Run tests

Runs all tests in the `test` directory.

`yarn test`

### Run tests with coverage tool

Runs all tests while also evaluating code coverage.

`yarn test:coverage`

The coverage report will be saved in the `coverage` directory.

### Run tests with gas profiler

Set up the following env variables:

- `REPORT_GAS=true`
- `COINMARKETCAP_API_KEY=your_coinmarket_api_key`
  optional, only if you want to see cost in USD -->

## Run forge tests

### Running All Test Suites
 - `source .env` 
 - `forge test --contracts forge/test --rpc-url http://127.0.0.1:8545 -vvv` 

### Running Test Suites Separately
 - `source .env` 
 - `forge test --contracts forge/test --rpc-url http://127.0.0.1:8545 -vvv --mc IdentityRegistryTest`
 - `forge test --contracts forge/test --rpc-url http://127.0.0.1:8545 -vvv --mc BaseTokenSupplyTest`
 - `forge test --contracts forge/test --rpc-url http://127.0.0.1:8545 -vvv --mc CollateralSupplyTest`
 - `forge test --contracts forge/test --rpc-url http://127.0.0.1:8545 -vvv --mc BaseTokenBorrowTest`
 - `forge test --contracts forge/test --rpc-url http://127.0.0.1:8545 -vvv --mc BaseTokenRepayTest`
 - `forge test --contracts forge/test --rpc-url http://127.0.0.1:8545 -vvv --mc BaseTokenWithdrawTest`
 - `forge test --contracts forge/test --rpc-url http://127.0.0.1:8545 -vvv --mc CollateralWithdrawTest`
 - `forge test --contracts forge/test --rpc-url http://127.0.0.1:8545 -vvv --mc CollateralLiquidationTest`
 - `forge test --contracts forge/test --rpc-url http://127.0.0.1:8545 -vvv --mc SupplyAffectsRepScoreTest`
 - `forge test --contracts forge/test --rpc-url http://127.0.0.1:8545 -vvv --mc BorrowAffectsRepConfigsTest`
 - `forge test --contracts forge/test --rpc-url http://127.0.0.1:8545 -vvv --mc RepayAppliesDiscountTest`
 - `forge test --contracts forge/test --rpc-url http://127.0.0.1:8545 -vvv --mc LiquidationResetsRepScoreTest`


## Deploy contracts
- `source .env`
- `forge script script/DeployIdentityRegistryScript.s.sol:DeployIdentityRegistryScript --rpc-url $RPC_URL --broadcast --verify --slow --via-ir --contracts script/ -vvvv`
- `forge script script/DeployCometScript.s.sol:DeployCometScript --rpc-url $RPC_URL --broadcast --verify --slow --via-ir --contracts script/ -vvvv`
- `forge script script/DeployCometFactoryScript.s.sol:DeployCometFactoryScript --rpc-url $RPC_URL --broadcast --verify --slow --via-ir --contracts script/ -vvvv`

<!-- ### Liquidation Bot

This repo includes a contract (Liquidator.sol) that will absorb an underwater
position, purchase the absorbed collateral, and then attempt to sell it on
Uniswap for a profit.

To run the bot, you'll need the address of a deployed version of the Liquidator
contract (or you can deploy a new instance of it yourself):

`LIQUIDATOR_ADDRESS="0xABC..." DEPLOYMENT="usdc" yarn liquidation-bot --network sepolia`

Initiating transactions this way via the public mempool will
[almost certainly get frontrun](https://youtu.be/UZ-NNd6yjFM), but you might be
able to use [flashbots](https://docs.flashbots.net/) to mask your transactions
from frontrunners. -->

## License
MIT License