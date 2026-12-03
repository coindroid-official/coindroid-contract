// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.38;

import {ERC20Upgradeable} from "@openzeppelin/contracts-upgradeable/token/ERC20/ERC20Upgradeable.sol";
import {
    ERC20PausableUpgradeable
} from "@openzeppelin/contracts-upgradeable/token/ERC20/extensions/ERC20PausableUpgradeable.sol";
import {Ownable2StepUpgradeable} from "@openzeppelin/contracts-upgradeable/access/Ownable2StepUpgradeable.sol";
import {CoindroidERC20} from "./CoindroidERC20.sol";

/// @title CoindroidOwnedERC20
/// @notice Base for Level 3/4 templates. The issuer-chosen token owner may, depending on
///         flags frozen at deployment, mint up to a finite cap and/or pause transfers.
///         Privileges can only be dropped (renounceOwnership), never added.
///         The Coindroid operator has no role here whatsoever.
abstract contract CoindroidOwnedERC20 is CoindroidERC20, Ownable2StepUpgradeable, ERC20PausableUpgradeable {
    /// @custom:storage-location erc7201:coindroid.storage.CoindroidOwnedERC20
    struct OwnedStorage {
        uint256 cap;
        bool mintable;
        bool pausable;
    }

    // cast index-erc7201 coindroid.storage.CoindroidOwnedERC20
    bytes32 private constant OWNED_STORAGE_LOCATION =
        0x062aea5bd076eb02f98ada6e5eb8bfa07427931b65c416318bb5768892a12000;

    error MintingDisabled();
    error PausingDisabled();
    error CapExceeded(uint256 cap, uint256 newSupply);
    error InvalidCap();
    error NoPrivilege();
    error RenounceWhilePaused();

    function __CoindroidOwnedERC20_init(address owner_, uint256 cap_, bool mintable_, bool pausable_)
        internal
        onlyInitializing
    {
        if (!mintable_ && !pausable_) revert NoPrivilege();
        __Ownable_init(owner_);
        __Pausable_init();
        if (mintable_) {
            if (cap_ <= totalSupply()) revert InvalidCap();
        } else if (cap_ != 0) {
            revert InvalidCap();
        }
        OwnedStorage storage $ = _getOwnedStorage();
        $.cap = cap_;
        $.mintable = mintable_;
        $.pausable = pausable_;
    }

    /// @notice Mint new tokens. Only if the token was launched as mintable; never above `cap()`.
    function mint(address to, uint256 amount) external onlyOwner {
        OwnedStorage storage $ = _getOwnedStorage();
        if (!$.mintable) revert MintingDisabled();
        uint256 newSupply = totalSupply() + amount;
        if (newSupply > $.cap) revert CapExceeded($.cap, newSupply);
        _mint(to, amount);
    }

    /// @notice Pause all transfers. Only if the token was launched as pausable.
    function pause() external onlyOwner {
        if (!_getOwnedStorage().pausable) revert PausingDisabled();
        _pause();
    }

    function unpause() external onlyOwner {
        _unpause();
    }

    /// @notice Give up every privilege forever. Not allowed while paused: nobody could unpause the
    ///         token afterwards. (An owner can still lose the key of a paused token.)
    function renounceOwnership() public override onlyOwner {
        if (paused()) revert RenounceWhilePaused();
        super.renounceOwnership();
    }

    /// @notice Maximum supply for mintable tokens; 0 when the token is not mintable.
    function cap() external view returns (uint256) {
        return _getOwnedStorage().cap;
    }

    /// @notice Whether minting is possible right now (flag set at launch AND owner not renounced).
    function isMintable() external view returns (bool) {
        return _getOwnedStorage().mintable && owner() != address(0);
    }

    /// @notice Whether pausing is possible right now (flag set at launch AND owner not renounced).
    function isPausable() external view returns (bool) {
        return _getOwnedStorage().pausable && owner() != address(0);
    }

    function decimals() public view virtual override(ERC20Upgradeable, CoindroidERC20) returns (uint8) {
        return CoindroidERC20.decimals();
    }

    function _update(address from, address to, uint256 value)
        internal
        virtual
        override(ERC20Upgradeable, ERC20PausableUpgradeable)
    {
        super._update(from, to, value);
    }

    function _getOwnedStorage() private pure returns (OwnedStorage storage $) {
        assembly {
            $.slot := OWNED_STORAGE_LOCATION
        }
    }
}
