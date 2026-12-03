// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.38;

import {CoindroidOwnedERC20} from "./CoindroidOwnedERC20.sol";
import {TokenInit} from "../interfaces/ICoindroidToken.sol";

/// @title TokenOwned — Level 3/4
/// @notice Issuer-owned token: optionally mintable (with a finite cap) and/or pausable.
contract TokenOwned is CoindroidOwnedERC20 {
    function initialize(TokenInit calldata p) external initializer {
        __CoindroidERC20_init(p);
        __CoindroidOwnedERC20_init(p.owner, p.cap, p.mintable, p.pausable);
    }
}
