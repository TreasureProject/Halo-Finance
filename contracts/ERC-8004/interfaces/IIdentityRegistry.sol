// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts/token/ERC721/IERC721.sol";
import "@openzeppelin/contracts/token/ERC721/extensions/IERC721Metadata.sol";

/**
 * @title IIdentityRegistry
 * @dev https://eips.ethereum.org/EIPS/eip-8004#identity-registry 
 */
interface IIdentityRegistry is IERC721, IERC721Metadata {
    
    // ============ Structs ============
    
    /**
     * @dev Metadata entry structure for batch metadata setting
     * @param key The metadata key
     * @param value The metadata value as bytes
     */
    struct MetadataEntry {
        string key;
        bytes value;
    }

    // ============ Events ============
    
    /**
     * @dev Emitted when a new agent is registered
     * @param agentId The newly assigned agent ID (tokenId)
     * @param tokenURI The URI pointing to the agent's registration file
     * @param owner The address that owns the agent NFT
     */
    event Registered(uint256 indexed agentId, string tokenURI, address indexed owner);
    
    /**
     * @dev Emitted when metadata is set for an agent
     * @param agentId The agent ID
     * @param indexedKey Indexed version of the key for filtering
     * @param key The metadata key
     * @param value The metadata value
     */
    event MetadataSet(
        uint256 indexed agentId, 
        string indexed indexedKey, 
        string key, 
        bytes value
    );

    // ============ Registration Functions ============
    
    /**
     * @notice Register a new agent with tokenURI and metadata
     * @param _tokenUri The URI pointing to the agent's registration JSON file
     * @param _metadata Array of metadata entries to set for the agent
     * @return agentId The newly assigned agent ID
     */
    function register(
        string calldata _tokenUri, 
        MetadataEntry[] calldata _metadata
    ) external returns (uint256 agentId);
    
    /**
     * @notice Register a new agent with tokenURI only
     * @param _tokenUri The URI pointing to the agent's registration JSON file
     * @return agentId The newly assigned agent ID
     */
    function register(string calldata _tokenUri) external returns (uint256 agentId);
    
    /**
     * @notice Register a new agent without tokenURI (can be set later)
     * @dev The tokenURI can be set later using _setTokenURI() by the owner
     * @return agentId The newly assigned agent ID
     */
    function register() external returns (uint256 agentId);

    /**
     * @dev Register a new agent for address `_to`
     * @param _to Address the agent NFT will be minted to.
     * @return agentId The newly assigned agent ID
     */
    function registerFor(address _to) external returns (uint256 agentId);

    /**
     * @dev Register a new agent for address `_to`
     * @param _to Address the agent NFT will be minted to.
     * @param _tokenUri The URI pointing to the agent's registration JSON file
     * @return agentId The newly assigned agent ID
     */
    function registerFor(address _to, string calldata _tokenUri) external returns (uint256 agentId);

    // ============ Metadata Functions ============

    /**
     * @dev Returns whether `_caller` is allowed to manage `owner`'s all agents, or `_agentId`
     * @param _ownerOrSpender Either agent owner or approved address.
     * @param _agentId Agent ID to check
     *
     * Requirements:
     * - `_agentId` must exists.
     */
    function isOwnerOrApproved(address _ownerOrSpender, uint256 _agentId ) external view returns (bool);
    
    /**
     * @notice Set metadata for an agent
     * @dev Only the owner or approved operator can set metadata
     * @param _agentId The agent ID
     * @param _key The metadata key
     * @param _value The metadata value as bytes
     */
    function setMetadata(
        uint256 _agentId, 
        string calldata _key, 
        bytes calldata _value
    ) external;
    
    /**
     * @notice Get metadata for an agent
     * @param _agentId The agent ID
     * @param _key The metadata key
     * @return value The metadata value as bytes
     */
    function getMetadata(
        uint256 _agentId, 
        string calldata _key
    ) external view returns (bytes memory value);

    // ============ View Functions ============
    
    /**
     * @notice Get the total number of registered agents
     * @return count The total number of agents
     */
    function totalAgents() external view returns (uint256 count);
    
    /**
     * @notice Check if an agent exists
     * @param _agentId The agent ID to check
     * @return exists True if the agent exists
     */
    function agentExists(uint256 _agentId) external view returns (bool exists);
}