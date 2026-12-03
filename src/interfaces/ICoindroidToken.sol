// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.38;

/// @notice Initialization parameters shared by all token templates.
/// @dev    Level 1/2 templates require the privilege fields to be empty
///         (owner == 0, cap == 0, !mintable, !pausable).
struct TokenInit {
    string name;
    string symbol;
    uint8 decimals;
    address[] recipients;
    uint256[] amounts;
    address owner;
    uint256 cap;
    bool mintable;
    bool pausable;
    string contractURI;
}

/// @notice Clones are initialized by the LaunchFactory in the same transaction that deploys them.
interface ICoindroidTokenInit {
    function initialize(TokenInit calldata p) external;
}
