// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.38;

import {ERC20Upgradeable} from "@openzeppelin/contracts-upgradeable/token/ERC20/ERC20Upgradeable.sol";
import {
    ERC20PermitUpgradeable
} from "@openzeppelin/contracts-upgradeable/token/ERC20/extensions/ERC20PermitUpgradeable.sol";
import {CoindroidOwnedERC20} from "./CoindroidOwnedERC20.sol";
import {TokenInit} from "../interfaces/ICoindroidToken.sol";

/// @title TokenOwnedPermit — Level 3/4 with EIP-2612 permit
contract TokenOwnedPermit is CoindroidOwnedERC20, ERC20PermitUpgradeable {
    function initialize(TokenInit calldata p) external initializer {
        __CoindroidERC20_init(p);
        __CoindroidOwnedERC20_init(p.owner, p.cap, p.mintable, p.pausable);
        __ERC20Permit_init(p.name);
    }

    function decimals() public view override(ERC20Upgradeable, CoindroidOwnedERC20) returns (uint8) {
        return CoindroidOwnedERC20.decimals();
    }

    function _update(address from, address to, uint256 value) internal override(ERC20Upgradeable, CoindroidOwnedERC20) {
        CoindroidOwnedERC20._update(from, to, value);
    }
}
