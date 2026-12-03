// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.38;

import {CoindroidERC20} from "./CoindroidERC20.sol";
import {TokenInit} from "../interfaces/ICoindroidToken.sol";

/// @title TokenBasic — Level 1 (default)
/// @notice Standard ERC-20 with a fixed supply. There is no owner, no mint, no pause.
contract TokenBasic is CoindroidERC20 {
    function initialize(TokenInit calldata p) external initializer {
        _requireNoPrivilege(p);
        __CoindroidERC20_init(p);
    }
}
