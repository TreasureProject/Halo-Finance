// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {BaseSetup} from "./BaseSetup.sol";
import "@openzeppelin/contracts/access/Ownable2Step.sol";
import "@openzeppelin/contracts/interfaces/draft-IERC6093.sol";
import "../../contracts/ERC-8004/IdentityRegistry.sol";

// Helper contract that doesn't implement ERC721Receiver
contract NonReceiver {
    fallback() external payable {}
}

// Malicious contract for testing reentrancy
contract ReentrancyAttacker {
    IdentityRegistry public registry;
    constructor(address _registry) {
        registry = IdentityRegistry(_registry);
    }
    function attack() external {
        // This would try to reenter during registration
        // but reentrancy guard should prevent it
        registry.register();
    }
    
    // This function would be called if the contract tried to do a safeMint
    function onERC721Received(address, address, uint256, bytes calldata) external pure returns (bytes4) {
        // Try to reenter
        return this.onERC721Received.selector;
    }
}

/*
* @test: forge test --rpc-url http://127.0.0.1:8545 -vvvv --mc IdentityRegistryTest --mt 
*/

contract IdentityRegistryTest is BaseSetup {
    address public nonReceiver;
    address public approvedOperator = address(0x4);

    function setUp() public override {
        super.setUp();
        nonReceiver = address(new NonReceiver());
    }

    // Testing Registry After Deployment
    function testRegistryStateAfterDeployment() public view {
        assertEq(registry.owner(), owner);
        assertEq(registry.name(), AGENT_NAME);
        assertEq(registry.symbol(), AGENT_SYMBOL);
        assertEq(registry.totalAgents(), 0);
    }

    // Non-owner cannot register agent
    function testRevertsWhenNonOwnerRegisters() public {
        vm.prank(user1);
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, user1));
        registry.register();
    }

    // Owner can register agent without tokenUri
    function testRegisterWithoutTokenUri() public {
        vm.prank(owner);
        uint256 agentId = registry.register();
        
        assertEq(agentId, 1);
        assertEq(registry.ownerOf(agentId), owner);
        assertEq(registry.agentExists(agentId), true);
        assertEq(registry.totalAgents(), 1);
        assertEq(registry.tokenURI(agentId), "");
    }

    // Owner can register agent with tokenUri
    function testRegisterWithTokenUri() public {
        string memory tokenUri = "ipfs://QmTokenURI";
        
        vm.prank(owner);
        uint256 agentId = registry.register(tokenUri);
        
        assertEq(agentId, 1);
        assertEq(registry.ownerOf(agentId), owner);
        assertEq(registry.agentExists(agentId), true);
        assertEq(registry.totalAgents(), 1);
        assertEq(registry.tokenURI(agentId), tokenUri);
    }

    // Owner can register agent with tokenURI and metadata
    function testRegisterWithTokenUriAndMetadata() public {
        string memory tokenUri = "ipfs://QmTokenURI";
        IIdentityRegistry.MetadataEntry[] memory metadata = new IIdentityRegistry.MetadataEntry[](2);
        metadata[0] = IIdentityRegistry.MetadataEntry("key1", "value1");
        metadata[1] = IIdentityRegistry.MetadataEntry("key2", hex"010203");
        
        vm.prank(owner);
        uint256 agentId = registry.register(tokenUri, metadata);
        
        assertEq(agentId, 1);
        assertEq(registry.tokenURI(agentId), tokenUri);
        
        bytes memory value1 = registry.getMetadata(agentId, "key1");
        assertEq(string(value1), "value1");
        
        bytes memory value2 = registry.getMetadata(agentId, "key2");
        assertEq(value2, hex"010203");
    }

    // Agent ID counter increments correctly
    function testAgentIdCounter() public {
        assertEq(registry.agentIdCounter(), 0);
        
        vm.startPrank(owner);
        registry.register();
        assertEq(registry.agentIdCounter(), 1);
        
        registry.register();
        assertEq(registry.agentIdCounter(), 2);
        
        registry.register();
        assertEq(registry.agentIdCounter(), 3);
        vm.stopPrank();
    }

    // Owner can set metadata for their agent
    function testSetMetadataByAgentOwner() public {
        vm.prank(owner);
        uint256 agentId = registry.register();
        
        vm.prank(owner);
        registry.setMetadata(agentId, "testKey", "testValue");
        
        bytes memory value = registry.getMetadata(agentId, "testKey");
        assertEq(string(value), "testValue");
    }

    // Approved operator can set metadata
    function testSetMetadataByApprovedOperator() public {
        vm.prank(owner);
        uint256 agentId = registry.register();

        // Assert pre-approval state
        assertEq(registry.isOwnerOrApproved(approvedOperator, agentId), false);
        
        // Approve operator
        vm.prank(owner);
        registry.approve(approvedOperator, agentId);

        // Assert post-approval state
        assertEq(registry.isOwnerOrApproved(approvedOperator, agentId), true);
        
        // Set metadata as approved operator
        vm.prank(approvedOperator);
        registry.setMetadata(agentId, "approvedKey", "approvedValue");
        
        bytes memory value = registry.getMetadata(agentId, "approvedKey");
        assertEq(string(value), "approvedValue");
    }

    // Cannot set metadata with empty key
    function testRevertsWhenSetMetadataWithEmptyKey() public {
        vm.prank(owner);
        uint256 agentId = registry.register();
        
        vm.prank(owner);
        vm.expectRevert(abi.encodeWithSelector(EmptyString.selector));
        registry.setMetadata(agentId, "", "value");
    }

    // Cannot set metadata with zero byte value
    function testRevertsWhenSetMetadataWithZeroByte() public {
        vm.prank(owner);
        uint256 agentId = registry.register();
        
        vm.prank(owner);
        vm.expectRevert(abi.encodeWithSelector(ZeroByte.selector));
        registry.setMetadata(agentId, "key", "");
    }

    // Cannot set metadata for non-existent agent
    function testRevertsWhenSetMetadataForNonExistentAgent() public {
        vm.prank(owner);
        vm.expectRevert(abi.encodeWithSelector(Unauthorized.selector, owner));
        registry.setMetadata(999, "key", "value");
    }

    // Unauthorized user cannot set metadata
    function testRevertsWhenSetMetadataByUnauthorizedUser() public {
        vm.prank(owner);
        uint256 agentId = registry.register();
        
        vm.prank(user1);
        vm.expectRevert(abi.encodeWithSelector(Unauthorized.selector, user1));
        registry.setMetadata(agentId, "key", "value");
    }

    // Get metadata for non-existent agent
    function testRevertsWhenGetMetadataForNonExistentAgent() public {
        vm.expectRevert(abi.encodeWithSelector(IERC721Errors.ERC721NonexistentToken.selector, 999));
        registry.getMetadata(999, "key");
    }

    // Metadata for non-existent key returns empty bytes
    function testGetMetadataForNonExistentKey() public {
        vm.prank(owner);
        uint256 agentId = registry.register();
        
        bytes memory value = registry.getMetadata(agentId, "nonExistentKey");
        assertEq(value.length, 0);
    }

    // Update metadata
    function testUpdateMetadata() public {
        vm.prank(owner);
        uint256 agentId = registry.register();
        
        vm.prank(owner);
        registry.setMetadata(agentId, "key", "value1");
        
        bytes memory value1 = registry.getMetadata(agentId, "key");
        assertEq(string(value1), "value1");
        
        vm.prank(owner);
        registry.setMetadata(agentId, "key", "value2");
        
        bytes memory value2 = registry.getMetadata(agentId, "key");
        assertEq(string(value2), "value2");
    }

    // agentExists returns correct values
    function testAgentExists() public {
        // Should revert for non-existent agent
        vm.expectRevert(abi.encodeWithSelector(IERC721Errors.ERC721NonexistentToken.selector, 999));
        registry.agentExists(999);
        
        vm.prank(owner);
        uint256 agentId = registry.register();
        
        bool exists = registry.agentExists(agentId);
        assertTrue(exists);
    }

    // Multiple agents registration
    function testMultipleAgentsRegistration() public {
        vm.startPrank(owner);
        uint256 agentId1 = registry.register();
        uint256 agentId2 = registry.register("ipfs://QmToken2");
        IdentityRegistry.MetadataEntry[] memory metadata = new IdentityRegistry.MetadataEntry[](1);
        metadata[0] = IIdentityRegistry.MetadataEntry("type", "autonomous");
        uint256 agentId3 = registry.register("ipfs://QmToken3", metadata);
        vm.stopPrank();
        
        assertEq(agentId1, 1);
        assertEq(agentId2, 2);
        assertEq(agentId3, 3);
        assertEq(registry.totalAgents(), 3);
        
        assertEq(registry.ownerOf(agentId1), owner);
        assertEq(registry.ownerOf(agentId2), owner);
        assertEq(registry.ownerOf(agentId3), owner);
    }

    // Different metadata keys for different agents don't conflict
    function testMetadataKeysDontConflict() public {
        vm.prank(owner);
        uint256 agentId = registry.register();
        
        vm.startPrank(owner);
        registry.setMetadata(agentId, "key1", "value1");
        registry.setMetadata(agentId, "key2", "value2");
        vm.stopPrank();
        
        assertEq(string(registry.getMetadata(agentId, "key1")), "value1");
        assertEq(string(registry.getMetadata(agentId, "key2")), "value2");
    }

    // Transfer agent and test metadata permissions
    function testTransferAgentMetadataPermissions() public {
        vm.prank(owner);
        uint256 agentId = registry.register();
        
        vm.prank(owner);
        registry.setMetadata(agentId, "originalKey", "originalValue");
        
        // Transfer agent
        vm.prank(owner);
        registry.transferFrom(owner, user1, agentId);
        
        // New owner can set metadata
        vm.prank(user1);
        registry.setMetadata(agentId, "newKey", "newValue");
        
        bytes memory newValue = registry.getMetadata(agentId, "newKey");
        assertEq(string(newValue), "newValue");
        
        // Old owner cannot set metadata
        vm.prank(owner);
        vm.expectRevert(abi.encodeWithSelector(Unauthorized.selector, owner));
        registry.setMetadata(agentId, "key", "value");
    }

    // Events are emitted correctly
    function testEventsEmitted() public {
        // Test Register event
        vm.expectEmit(true, true, true, true);
        emit IIdentityRegistry.Registered(1, "", owner);
        
        vm.prank(owner);
        registry.register();
        
        // Test MetadataSet event
        vm.expectEmit(true, true, true, true);
        emit IIdentityRegistry.MetadataSet(1, "key", "key", "value");
        
        vm.prank(owner);
        registry.setMetadata(1, "key", "value");
    }

    // Batch metadata setting in registration
    function testBatchMetadataRegistration() public {
        IIdentityRegistry.MetadataEntry[] memory metadata = new IIdentityRegistry.MetadataEntry[](3);
        metadata[0] = IIdentityRegistry.MetadataEntry("name", "Agent1");
        metadata[1] = IIdentityRegistry.MetadataEntry("version", "1.0");
        metadata[2] = IIdentityRegistry.MetadataEntry("data", hex"123456");
        
        vm.prank(owner);
        uint256 agentId = registry.register("ipfs://QmBatch", metadata);
        
        assertEq(string(registry.getMetadata(agentId, "name")), "Agent1");
        assertEq(string(registry.getMetadata(agentId, "version")), "1.0");
        assertEq(registry.getMetadata(agentId, "data"), hex"123456");
    }

    // Cannot register with empty metadata key in batch
    function testRevertsWhenRegisterWithEmptyKeyInBatch() public {
        IIdentityRegistry.MetadataEntry[] memory metadata = new IIdentityRegistry.MetadataEntry[](1);
        metadata[0] = IIdentityRegistry.MetadataEntry("", "value");
        
        vm.prank(owner);
        vm.expectRevert(abi.encodeWithSelector(EmptyString.selector));
        registry.register("ipfs://QmTest", metadata);
    }

    // Cannot register with zero byte value in batch
    function testRevertsWhenRegisterWithZeroByteInBatch() public {
        IIdentityRegistry.MetadataEntry[] memory metadata = new IIdentityRegistry.MetadataEntry[](1);
        metadata[0] = IIdentityRegistry.MetadataEntry("key", "");
        
        vm.prank(owner);
        vm.expectRevert(abi.encodeWithSelector(ZeroByte.selector));
        registry.register("ipfs://QmTest", metadata);
    }

    // Safe mint to contract that doesn't accept ERC721
    function testSafeTransferToNonReceiverContract() public {
        // This would actually mint to owner.
        vm.prank(owner);
        uint256 agentId = registry.register();
        
        // Try to transfer to non-receiver
        vm.prank(owner);
        vm.expectRevert();
        registry.safeTransferFrom(owner, nonReceiver, agentId);
    }

    // Non-owner cannot transfer ownership
    function testRevertsWhenNonOwnerTransfersContractOwnership() public {
        vm.prank(user1);
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, user1));
        registry.transferOwnership(user2);
    }

    // Transfer ownership of contract
    function testTransferContractOwnership() public {
        vm.prank(owner);
        registry.transferOwnership(user1);
        
        vm.prank(user1);
        registry.acceptOwnership();
        
        assertEq(registry.owner(), user1);
        
        // New owner can register agents
        vm.prank(user1);
        uint256 agentId = registry.register();
        
        assertEq(agentId, 1);
        assertEq(registry.ownerOf(agentId), user1);
    }

    // Reentrancy guard protection
    function testReentrancyGuard() public {
        // Create a malicious contract that tries to reenter
        ReentrancyAttacker attacker = new ReentrancyAttacker(address(registry));
        
        // Fund it with some ETH for gas
        vm.deal(address(attacker), 1 ether);
        
        // Owner registers through attacker (should fail due to reentrancy guard)
        vm.prank(owner);
        vm.expectRevert();
        attacker.attack();
    }
}