// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.38;

import {ERC20Upgradeable} from "@openzeppelin/contracts-upgradeable/token/ERC20/ERC20Upgradeable.sol";
import {
    ERC20PermitUpgradeable
} from "@openzeppelin/contracts-upgradeable/token/ERC20/extensions/ERC20PermitUpgradeable.sol";
import {
    ERC20VotesUpgradeable
} from "@openzeppelin/contracts-upgradeable/token/ERC20/extensions/ERC20VotesUpgradeable.sol";
import {NoncesUpgradeable} from "@openzeppelin/contracts-upgradeable/utils/NoncesUpgradeable.sol";
import {CoindroidERC20} from "./CoindroidERC20.sol";
import {TokenInit} from "../interfaces/ICoindroidToken.sol";

/// @title TokenVotes — Level 2 with voting power
/// @notice Fixed supply, no owner, EIP-2612 permit and ERC-5805 votes for governance. A balance
///         counts as votes only after its holder delegates (to themselves or anybody else).
/// @dev    Votes are counted in time, not in blocks: blocks differ per chain and change over time
///         (docs/23 §4.1), and every Coindroid deadline is a timestamp (D60).
contract TokenVotes is CoindroidERC20, ERC20PermitUpgradeable, ERC20VotesUpgradeable {
    function initialize(TokenInit calldata p) external initializer {
        _requireNoPrivilege(p);
        __ERC20Permit_init(p.name);
        __ERC20Votes_init();
        __CoindroidERC20_init(p);
    }

    /// @notice ERC-6372 clock: seconds since 1970.
    function clock() public view override returns (uint48) {
        return uint48(block.timestamp);
    }

    /// @notice ERC-6372 clock description.
    // solhint-disable-next-line func-name-mixedcase
    function CLOCK_MODE() public pure override returns (string memory) {
        return "mode=timestamp";
    }

    function decimals() public view override(ERC20Upgradeable, CoindroidERC20) returns (uint8) {
        return CoindroidERC20.decimals();
    }

    function nonces(address owner) public view override(ERC20PermitUpgradeable, NoncesUpgradeable) returns (uint256) {
        return super.nonces(owner);
    }

    function _update(address from, address to, uint256 value)
        internal
        override(ERC20Upgradeable, ERC20VotesUpgradeable)
    {
        super._update(from, to, value);
    }
}
