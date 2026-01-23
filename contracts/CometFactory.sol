// SPDX-License-Identifier: BUSL-1.1
pragma solidity ^0.8.20;

import "./Comet.sol";
import "./CometConfiguration.sol";
import {Ownable, Ownable2Step} from "@openzeppelin/contracts/access/Ownable2Step.sol";

contract CometFactory is CometConfiguration, Ownable2Step {

    /**
     * @dev Constructor to initialize the CometFactory contract
     * @param _owner Factory contract owner
     */
    constructor(address _owner) Ownable(_owner) {}

    function _requirePermission() private view {
        if (owner() == address(0)) return;

        if (msg.sender != owner()) revert Unauthorized(msg.sender);
    }

    function deployNewMarket(Configuration calldata config) external returns (address) {
        _requirePermission();

        return address(new Comet(config));
    }
}