// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.38;

interface IFeeVault {
    event Credited(address indexed service, address indexed token, address indexed recipient, uint256 amount);
    event Withdrawn(address indexed recipient, address indexed token, uint256 amount, address caller);

    function credit(address token, address[] calldata to, uint256[] calldata amounts) external payable;
    function owed(address recipient, address token) external view returns (uint256);
    function withdraw(address recipient, address token) external;
}
