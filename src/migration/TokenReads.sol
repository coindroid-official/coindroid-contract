// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.38;

/// @title TokenReads — the few things the migration contracts ask any old token (docs/24 §5.2, §5.3)
/// @notice Read with plain static calls: an old token may be any contract, and one that has no such function, answers
///         with something that is not an address or a bool, or reverts, is read as "no answer" instead of reverting
///         the caller. `abi.decode` would revert outside a try/catch on malformed return data, so it is not used.
library TokenReads {
    /// First ten bytes of every B20 address (Base's native tokens, docs/22): 0xb2 and nine zero bytes.
    uint256 private constant B20_PREFIX = 0xb2 << 72;

    /// @notice `owner()`; `ok` is false when the token has no such function or answers something else.
    function ownerOf(address token) internal view returns (bool ok, address owner) {
        return _address(token, 0x8da5cb5b); // owner()
    }

    /// @notice `pendingOwner()` of an Ownable2Step token.
    function pendingOwnerOf(address token) internal view returns (bool ok, address pending) {
        return _address(token, 0xe30c3978); // pendingOwner()
    }

    /// @notice `paused()`; a token without the function is not paused.
    function isPaused(address token) internal view returns (bool) {
        (bool ok, bytes memory ret) = token.staticcall(abi.encodeWithSelector(0x5c975abb)); // paused()
        if (!ok || ret.length < 32) return false;
        return uint256(bytes32(ret)) != 0;
    }

    /// @notice Whether `token` is a B20 by its address (docs/22 §2): the node answers for these, not a contract.
    function isB20(address token) internal pure returns (bool) {
        return uint160(token) >> 80 == B20_PREFIX;
    }

    function _address(address token, bytes4 selector) private view returns (bool ok, address value) {
        bytes memory ret;
        (ok, ret) = token.staticcall(abi.encodeWithSelector(selector));
        if (!ok || ret.length < 32) return (false, address(0));
        uint256 word = uint256(bytes32(ret));
        if (word >> 160 != 0) return (false, address(0));
        return (true, address(uint160(word)));
    }
}
