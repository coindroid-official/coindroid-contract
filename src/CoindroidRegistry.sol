// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.38;

import {ServiceAuthority} from "./ServiceAuthority.sol";
import {ICoindroidRegistry} from "./interfaces/ICoindroidRegistry.sol";
import {CoindroidConstants as C} from "./libraries/CoindroidConstants.sol";

/// @title CoindroidRegistry
/// @notice Permanent, append-only record of every token launched through an authorized
///         Coindroid service. Records can never be modified or removed (INV-I).
///         Enumeration helpers let a static frontend list tokens without an indexer.
contract CoindroidRegistry is ServiceAuthority, ICoindroidRegistry {
    string public constant VERSION = C.VERSION;

    mapping(address token => TokenRecord) private _records;
    address[] private _tokens;
    mapping(address creator => address[]) private _byCreator;

    error AlreadyRegistered(address token);
    error InvalidRecord();

    constructor(address initialOwner) ServiceAuthority(initialOwner) {}

    /// @inheritdoc ICoindroidRegistry
    function register(address token, address creator, uint32 flags) external onlyService {
        if (token == address(0) || creator == address(0)) revert InvalidRecord();
        if (_records[token].creator != address(0)) revert AlreadyRegistered(token);
        _records[token] =
            TokenRecord({creator: creator, service: msg.sender, createdAt: uint64(block.timestamp), flags: flags});
        _tokens.push(token);
        _byCreator[creator].push(token);
        emit TokenRegistered(token, creator, msg.sender, flags);
    }

    /// @inheritdoc ICoindroidRegistry
    function isCoindroidToken(address token) external view returns (bool) {
        return _records[token].creator != address(0);
    }

    /// @inheritdoc ICoindroidRegistry
    function tokenInfo(address token) external view returns (address creator, uint64 createdAt, uint32 flags) {
        TokenRecord storage r = _records[token];
        return (r.creator, r.createdAt, r.flags);
    }

    function recordOf(address token) external view returns (TokenRecord memory) {
        return _records[token];
    }

    /// @inheritdoc ICoindroidRegistry
    function createdCount(address creator) external view returns (uint32) {
        return uint32(_byCreator[creator].length);
    }

    /// @inheritdoc ICoindroidRegistry
    function totalTokens() external view returns (uint256) {
        return _tokens.length;
    }

    function tokenAt(uint256 index) external view returns (address) {
        return _tokens[index];
    }

    /// @notice Page through all tokens in registration order.
    function tokensPage(uint256 offset, uint256 limit) external view returns (address[] memory page) {
        return _page(_tokens, offset, limit);
    }

    /// @notice Page through the tokens launched by `creator` in registration order.
    function tokensOfCreatorPage(address creator, uint256 offset, uint256 limit)
        external
        view
        returns (address[] memory page)
    {
        return _page(_byCreator[creator], offset, limit);
    }

    function _page(address[] storage list, uint256 offset, uint256 limit) private view returns (address[] memory page) {
        uint256 len = list.length;
        if (offset >= len) return new address[](0);
        // Compare against the remaining length so `offset + limit` can never overflow.
        uint256 end = limit > len - offset ? len : offset + limit;
        page = new address[](end - offset);
        for (uint256 i = offset; i < end; ++i) {
            page[i - offset] = list[i];
        }
    }
}
