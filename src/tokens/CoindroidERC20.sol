// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.38;

import {Initializable} from "@openzeppelin/contracts-upgradeable/proxy/utils/Initializable.sol";
import {ERC20Upgradeable} from "@openzeppelin/contracts-upgradeable/token/ERC20/ERC20Upgradeable.sol";
import {
    ERC20BurnableUpgradeable
} from "@openzeppelin/contracts-upgradeable/token/ERC20/extensions/ERC20BurnableUpgradeable.sol";
import {TokenInit, ICoindroidTokenInit} from "../interfaces/ICoindroidToken.sol";

/// @title CoindroidERC20
/// @notice Common base of every Coindroid token template: plain ERC-20, fixed decimals,
///         holders may burn their own balance, an optional profile that can never change. No transfer hooks,
///         taxes, blacklists or rebasing.
/// @dev    Implementations are deployed once and used through EIP-1167 clones. The implementation
///         contracts themselves can never be initialized (constructor disables initializers).
abstract contract CoindroidERC20 is Initializable, ERC20Upgradeable, ERC20BurnableUpgradeable, ICoindroidTokenInit {
    /// @custom:storage-location erc7201:coindroid.storage.CoindroidERC20
    struct CoindroidERC20Storage {
        uint8 decimals;
        string contractURI;
    }

    // cast index-erc7201 coindroid.storage.CoindroidERC20
    bytes32 private constant STORAGE_LOCATION = 0x5ff12e19325201255d01c87ac74bd5c38d3e15c5e3798734cfab7cc89164d100;

    /// @notice ERC-7572. Emitted once, at launch, by a token that has a profile; it can never change afterwards.
    event ContractURIUpdated();

    error DistributionLengthMismatch();
    error EmptyDistribution();
    error UnexpectedPrivilege();

    /// @custom:oz-upgrades-unsafe-allow constructor
    constructor() {
        _disableInitializers();
    }

    function __CoindroidERC20_init(TokenInit calldata p) internal onlyInitializing {
        __ERC20_init(p.name, p.symbol);
        CoindroidERC20Storage storage $ = _getCoindroidERC20Storage();
        $.decimals = p.decimals;
        if (bytes(p.contractURI).length != 0) {
            $.contractURI = p.contractURI;
            emit ContractURIUpdated();
        }
        uint256 n = p.recipients.length;
        if (n == 0) revert EmptyDistribution();
        if (n != p.amounts.length) revert DistributionLengthMismatch();
        for (uint256 i; i < n; ++i) {
            _mint(p.recipients[i], p.amounts[i]);
        }
    }

    /// @dev Level 1/2 templates carry no privileges; reject any privilege input.
    function _requireNoPrivilege(TokenInit calldata p) internal pure {
        if (p.owner != address(0) || p.cap != 0 || p.mintable || p.pausable) revert UnexpectedPrivilege();
    }

    function decimals() public view virtual override returns (uint8) {
        return _getCoindroidERC20Storage().decimals;
    }

    /// @notice ERC-7572 profile written by the issuer at launch (usually a JSON data URI); empty when there is none.
    ///         There is no function to change it. Unverified: anyone can write anything here.
    function contractURI() external view returns (string memory) {
        return _getCoindroidERC20Storage().contractURI;
    }

    function _getCoindroidERC20Storage() private pure returns (CoindroidERC20Storage storage $) {
        assembly {
            $.slot := STORAGE_LOCATION
        }
    }
}
