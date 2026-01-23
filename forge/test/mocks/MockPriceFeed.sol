// test/mocks/MockPriceFeed.sol
pragma solidity ^0.8.20;

import "../../../contracts/interfaces/IPriceFeed.sol";

contract MockPriceFeed is IPriceFeed {
    uint8 public _decimals;
    int256 public price;
    
    constructor(uint8 decimals_, int256 initialPrice) {
        _decimals = decimals_;
        price = initialPrice;
    }
    function description() external pure override returns (string memory) {
        return "";
    }
    function version() external pure override returns (uint256) {
        return 1;
    }
    function decimals() external view override returns (uint8) {
        return _decimals;
    }
    function latestRoundData() external view override returns (uint80, int256, uint256, uint256, uint80) {
        return (0, price, 0, 0, 0);
    }
    function setPrice(int256 newPrice) external {
        price = newPrice;
    }
}