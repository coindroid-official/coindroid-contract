// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.38;

/// @title CoindroidConstants
/// @notice Shared constants, token flag bits and feature ids.
library CoindroidConstants {
    /// @notice Release identifier baked into every Coindroid core contract.
    string internal constant VERSION = "1.0.0";

    /// @notice Delay for timelocked operator actions (docs/04 §8).
    uint256 internal constant TIMELOCK_DELAY = 48 hours;

    /// @notice How long a due proposal may be executed. A forgotten one must not stay executable forever, nor outlive
    ///         the owner who made it: after this it can only be cancelled and proposed again (D103).
    uint256 internal constant PROPOSAL_WINDOW = 7 days;

    uint256 internal constant BPS = 10_000;

    // ── Token flags (stored in the Registry and emitted in TokenCreated) ──
    uint32 internal constant FLAG_PERMIT = 1 << 0;
    uint32 internal constant FLAG_MINTABLE = 1 << 1;
    uint32 internal constant FLAG_PAUSABLE = 1 << 2;
    uint32 internal constant FLAG_OWNED = 1 << 3;
    uint32 internal constant FLAG_MULTI_RECIPIENT = 1 << 4;
    uint32 internal constant FLAG_VOTES = 1 << 5;
}
