// SPDX-License-Identifier: BUSL-1.1
pragma solidity ^0.8.20;

/**
 * @title Compound's Comet Storage Interface
 * @dev Versions can enforce append-only storage slots via inheritance.
 * @author Compound
 */
contract CometStorage {
    // 512 bits total = 2 slots
    struct TotalsBasic {
        // 1st slot
        uint64 baseSupplyIndex;
        uint64 baseBorrowIndex;
        uint64 trackingSupplyIndex;
        uint64 trackingBorrowIndex;
        // 2nd slot
        uint104 totalSupplyBase;
        uint104 totalBorrowBase;
        uint40 lastAccrualTime;
        uint8 pauseFlags;
    }

    // Tracks agent's base asset position and rewards
    struct AgentBasic {
        int104 principal;   // Agent's net position in the base asset. Positive if supplied, Negative if borrowed, Zero when no position.
        uint64 baseTrackingIndex;   // Snapshot of the tracking index when agent last interacted. Used to calculate pending COMP rewards.
        uint64 baseTrackingAccrued; // Accumulated but not-claimed-yet COMP rewards. Tracks COMP rewards that have been calculated but not withdrawn yet.
        uint8 _reserved;    // Reserved for future use.
    }

    struct LiquidatorPoints {
        uint32 numAbsorbs;
        uint64 numAbsorbed;
        uint128 approxSpend;
        uint32 _reserved;
    }

    struct AgentRepScore {
        uint score;
        uint scoreMultiplier;
        uint baseSupplyOrBorrowRatio;
        uint lastScoreUpdatedAt;
    }

    /// @dev Aggregate variables tracked for the entire market
    uint64 internal baseSupplyIndex;    // Accumulated interest index for suppliers of the base asset. Used to calculate how much a user's supply balance has grown. Increases over time as interest accrues to suppliers.
    uint64 internal baseBorrowIndex;    // Accumulated interest index for borrowers of the base asset. Used to calculate how much a user's borrow balance has grown. Increases over time as interest accrues from borrowers. 
    uint64 internal trackingSupplyIndex;    // Tracks rewards/COMP distribution for suppliers. Used to calculate COMP rewards earned by suppliers.
    uint64 internal trackingBorrowIndex;    // Tracks rewards/COMP distribution for borrowers. Used to calculate COMP rewards earned by borrowers. 
    uint104 internal totalSupplyBase;   // Total amount of base asset supplied to the protocol by all users. 
    uint104 internal totalBorrowBase;   // Total amount of base asset borrowed from the protocol by all users. 
    uint40 internal lastAccrualTime;    // Timestamp when interest was last accrued. Used to calculate time-based interest accrual. 
    uint8 internal pauseFlags;  // Bit flags representing different paused states (supply, borrow, transfer, etc). Emergency mechanism to pause protocol operations. 

    // Total amount of the collateral asset supplied to the protocol by all users.
    uint256 public totalCollateralSupply;

    /// @notice Mapping of users to accounts which may be permitted to manage the user account
    mapping(address => mapping(address => bool)) public isAllowed;

    /// @notice The next expected nonce for an address, for validating authorizations via signature
    mapping(address => uint) public userNonce;

    /// @notice Mapping of agents to base principal and other basic data
    mapping(address => AgentBasic) public agentBasic;

    // Total amount of the collateral asset supplied to the protocol. Used for calculating collateral factors and utilization.
    mapping(address => uint128) public agentCollateralSupply;

    // tracking agent's reputation score based on their lending/borrowing activities.
    mapping(address => AgentRepScore) internal agentsReputationScores;

    /// @notice Mapping of magic liquidator points
    mapping(address => LiquidatorPoints) public liquidatorPoints;
}
