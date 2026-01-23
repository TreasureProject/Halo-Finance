// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts/utils/Context.sol";
import "@openzeppelin/contracts/access/Ownable2Step.sol";
import "@openzeppelin/contracts/token/ERC721/extensions/ERC721URIStorage.sol";
import "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

import "../Errors.sol";
import "./interfaces/IIdentityRegistry.sol";

/**
 * @title IdentityRegistry
 * @dev https://eips.ethereum.org/EIPS/eip-8004#identity-registry 
 */
contract IdentityRegistry is Context, ReentrancyGuard, IIdentityRegistry, ERC721URIStorage, Ownable2Step {    
    /// @dev counter for agent IDs (tokenIds)
    uint public agentIdCounter;
    
    /// @dev Mapping from agentId to metadata key to metadata value
    mapping(uint256 => mapping(string => bytes)) public metadata;
    
    /**
     * @dev Initializes the ERC-721 contract with name and symbol
     * @param _owner Contract owner
     * @param _name Agent name
     * @param _symbol Agent symbol
     * 
     * Requirements:
     * - 
     */
    constructor(
        address _owner,
        string memory _name,    // Halo Finance Autonomous Agent
        string memory _symbol  // NEAR
    ) ERC721(_name, _symbol) Ownable(_owner) {}

    /********************************************* STATE MUTATING FUNCTIONS( PERMISSIONED ) *********************************************/
    
    /**
     * @dev Register a new agent without tokenURI
     * @notice The tokenURI can be set later using _setTokenURI() by the agent owner
     * @return agentId The newly assigned agent ID
     *
     * Requirements:
     * - Only the contract owner can register a new agent.
     * 
     * Emits a {Transfer} event.
     * Emits a {Registered} event.
     */
    function register() external override nonReentrant onlyOwner returns (uint256 agentId) {
        agentId = _mintAgent(_msgSender(), "");
    }
    
    /**
     * @notice Register a new agent with tokenURI only
     * @param _tokenUri The URI pointing to the agent's registration JSON file
     * @return agentId The newly assigned agent ID
     *
     * Requirements:
     * - Only the contract owner can register a new agent.
     * 
     * Emits a {Transfer} event.
     * Emits a {Registered} event.
     */
    function register(string calldata _tokenUri) external override nonReentrant onlyOwner returns (uint256 agentId) {
        agentId = _mintAgent(_msgSender(), _tokenUri);
    }

    /**
     * @notice Register a new agent with tokenURI and metadata
     * @param _tokenUri The URI pointing to the agent's registration JSON file
     * @param _metadata Array of metadata entries to set for the agent
     * @return agentId The newly assigned agent ID
     *
     * Requirements:
     * - Only the contract owner can register a new agent.
     * 
     * Emits a {Transfer} event.
     * Emits a {Registered} event.
     * Emits a {MetadataSet} event.
     */
    function register(
        string calldata _tokenUri, 
        MetadataEntry[] calldata _metadata
    ) external override nonReentrant onlyOwner returns (uint256 agentId) {
        agentId = _mintAgent(_msgSender(), _tokenUri);
        
        // Set metadata if provided
        if (_metadata.length > 0) {
            _setMetadataBatch(agentId, _metadata);
        }
    }
        
    /**
     * @dev Register a new agent without tokenUri for account `_to`
     * @notice The tokenURI can be set later using _setTokenURI() by the agent owner
     * @param _to Address the agent NFT will be minted to
     * @return agentId The newly assigned agent ID
     *
     * Requirements:
     * - Only the contract owner can register a new agent.
     * 
     * Emits a {Transfer} event.
     * Emits a {Registered} event.
     */
    function registerFor(address _to) external override nonReentrant onlyOwner returns (uint256 agentId) {
        agentId = _mintAgent(_to, "");
    }

    /**
     * @dev Register a new agent with tokenUri for account `_to`
     * @notice The tokenURI can be set later using _setTokenURI() by the agent owner
     * @param _to Address the agent NFT will be minted to 
     * @param _tokenUri The URI pointing to the agent's registration JSON file
     * @return agentId The newly assigned agent ID
     *
     * Requirements:
     * - Only the contract owner can register a new agent.
     * 
     * Emits a {Transfer} event.
     * Emits a {Registered} event.
     */
    function registerFor(address _to, string calldata _tokenUri) external override nonReentrant onlyOwner returns (uint256 agentId) {
        agentId = _mintAgent(_to, _tokenUri);
    }
    
    /**
     * @dev Mints a new agent NFT
     * @param _to The address to mint the agent to
     * @param _tokenUri The token URI
     * @return agentId The newly minted agent ID
     *
     * Requirements:
     * - `_to` must be a non-zero address.
     * 
     * Emits a {Transfer} event.
     * Emits a {Registered} event.
     */
    function _mintAgent(
        address _to, 
        string memory _tokenUri
    ) internal returns (uint256 agentId) {
        agentIdCounter++;  // Agent IDs start from 1 (0 is reserved for non-existent agents)
        agentId = agentIdCounter;
        
        _safeMint(_to, agentId);
        
        if (bytes(_tokenUri).length > 0) {
            _setTokenURI(agentId, _tokenUri);
        }
        
        emit Registered(agentId, _tokenUri, _to);
    }

    /**
     * @dev Sets multiple metadata entries in batch
     * @param _agentId The agent ID
     * @param _metadata Array of metadata entries
     *
     * Requirements:
     * - `_metadata[i].key` must be a non-empty string.
     * - `_metadata[i].value` must be a non-zero byte.
     * 
     * Emits a {MetadataSet} event.
     */
    function _setMetadataBatch(
        uint256 _agentId, 
        MetadataEntry[] calldata _metadata
    ) internal {
        uint metadataLen = _metadata.length;
        for (uint256 i = 0; i < metadataLen; i++) {
            if (bytes(_metadata[i].key).length == 0) revert EmptyString();
            if (_metadata[i].value.length == 0) revert ZeroByte();

            metadata[_agentId][_metadata[i].key] = _metadata[i].value;

            emit MetadataSet(
                _agentId, 
                _metadata[i].key, 
                _metadata[i].key, 
                _metadata[i].value
            );
        }
    }

    /********************************************* STATE MUTATING FUNCTIONS( @note PUBLICLY-ACCESSIBLE ) *********************************************/

    /**
     * @dev Set metadata for an agent
     * @param _agentId The agent ID
     * @param _key The metadata key
     * @param _value The metadata value as bytes
     *
     * Requirements:
     * - `msg.sender` must be either agent owner or approved spender.
     * - `_agentId` must exists.
     * - `_key` must be a non-empty string.
     * - `_value` must be a non-zero byte.
     * 
     * Emits a {MetadataSet} event.
     */
    function setMetadata(
        uint256 _agentId, 
        string calldata _key, 
        bytes calldata _value
    ) external override {
        if (!_isOwnerOrApproved(_msgSender(), _agentId)) revert Unauthorized(_msgSender());

        if (bytes(_key).length == 0) revert EmptyString();
        if (_value.length == 0) revert ZeroByte();
        
        metadata[_agentId][_key] = _value;
        
        emit MetadataSet(_agentId, _key, _key, _value);
    }

    /********************************************* READ-ONLY FUNCTIONS *********************************************/

    /**
     * @dev Returns whether `_caller` is allowed to manage `owner`'s all agents, or `_agentId`
     * @param _ownerOrSpender Either agent owner or approved address.
     * @param _agentId Agent ID to check
     */
    function _isOwnerOrApproved(address _ownerOrSpender, uint256 _agentId ) internal view returns (bool) {
        return _isAuthorized(_ownerOf(_agentId), _ownerOrSpender, _agentId);
    }

    /**
     * @dev Returns whether `_caller` is allowed to manage `owner`'s all agents, or `_agentId`
     * @param _ownerOrSpender Either agent owner or approved address.
     * @param _agentId Agent ID to check
     *
     * Requirements:
     * - `_agentId` must exists.
     */
    function isOwnerOrApproved(address _ownerOrSpender, uint256 _agentId ) external override view returns (bool) {
        return _isOwnerOrApproved(_ownerOrSpender, _agentId);
    }
    
    /**
     * @dev Get metadata for an agent
     * @param _agentId The agent ID
     * @param _key The metadata key
     * @return value The metadata value as bytes
     *
     * Requirements:
     * - `_agentId` must exists.
     */
    function getMetadata(
        uint256 _agentId, 
        string calldata _key
    ) external override view returns (bytes memory value) {
        _requireOwned(_agentId);
        value = metadata[_agentId][_key];
    }

    // ============ View Functions ============
    
    /**
     * @dev Get the total number of registered agents
     */
    function totalAgents() external override view returns (uint256) {
        return agentIdCounter;
    }
    
    /**
     * @dev Check if an agent exists
     * @param _agentId The agent ID to check
     * @return exists True if the agent exists
     */
    function agentExists(uint256 _agentId) external override view returns (bool exists) {
        _requireOwned(_agentId);
        exists = true;
    }
}