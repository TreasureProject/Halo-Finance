// SPDX-License-Identifier: AGPL-3.0-only
pragma solidity ^0.8.20;

import "./ERC20.sol";

contract TestMagicToken is ERC20 {
    constructor() ERC20("TEST MAGIC", "MAGIC", 18) {}

    function mint(address to, uint256 value) public virtual {
        _mint(to, value);
    }

    function burn(address from, uint256 value) public virtual {
        _burn(from, value);
    }
}