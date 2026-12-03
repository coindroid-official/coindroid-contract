// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.38;

import {ERC20Upgradeable} from "@openzeppelin/contracts-upgradeable/token/ERC20/ERC20Upgradeable.sol";
import {
    ERC20PermitUpgradeable
} from "@openzeppelin/contracts-upgradeable/token/ERC20/extensions/ERC20PermitUpgradeable.sol";
import {CoindroidERC20} from "./CoindroidERC20.sol";
import {TokenInit} from "../interfaces/ICoindroidToken.sol";

/// @title TokenBasicPermit — Level 2
/// @notice Level 1 plus EIP-2612 permit. Permit grants nobody any privilege.
contract TokenBasicPermit is CoindroidERC20, ERC20PermitUpgradeable {
    function initialize(TokenInit calldata p) external initializer {
        _requireNoPrivilege(p);
        __CoindroidERC20_init(p);
        __ERC20Permit_init(p.name);
    }

    function decimals() public view override(ERC20Upgradeable, CoindroidERC20) returns (uint8) {
        return CoindroidERC20.decimals();
    }
}
