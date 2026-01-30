// SPDX-License-Identifier: BUSL-1.1
pragma solidity ^0.8.20;

import "@openzeppelin/contracts/access/Ownable2Step.sol";

import "./Comet.sol";
import "./CometConfiguration.sol";

contract CometFactory is CometConfiguration, Ownable2Step {
    event NewMarketCreated(address base, address collateral, address market);

    /**
     * @dev Constructor to initialize the CometFactory contract
     * @param _owner Factory contract owner
     */
    constructor(address _owner) Ownable(_owner) {}

    function _requirePermission() private view {
        if (owner() == address(0)) return;

        if (msg.sender != owner()) revert Unauthorized(msg.sender);
    }

    /**
     * @dev Deploys a new Comet money market instance.
     * @param _config Complete market configuration
     * @return market Address of newly deployed Comet contract
     *
     * @notice 
     * - only the contract owner can call.
     * - can be made permissionless by renouncing the contract ownership.
     * 
     * Emits a {NewMarketCreated} event.
     */
    function deployNewMarket(Configuration calldata _config) external returns (address market) {
        _requirePermission();

        market = address(new Comet(_config));
        emit NewMarketCreated(_config.baseToken, _config.collateralConfig.asset, market);
    }
}