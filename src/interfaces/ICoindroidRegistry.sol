// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.38;

interface ICoindroidRegistry {
    struct TokenRecord {
        address creator;
        address service;
        uint64 createdAt;
        uint32 flags;
    }

    event TokenRegistered(address indexed token, address indexed creator, address indexed service, uint32 flags);

    function register(address token, address creator, uint32 flags) external;
    function isCoindroidToken(address token) external view returns (bool);
    function tokenInfo(address token) external view returns (address creator, uint64 createdAt, uint32 flags);
    function createdCount(address creator) external view returns (uint32);
    function totalTokens() external view returns (uint256);
}
