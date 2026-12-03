// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.38;

/// @title LockSchedule — the release curve of a lock (docs/19 §5.2)
/// @notice One parameterized curve covers plain time locks and linear or stepped vesting:
///
///             rest = amount − unlockAtStart − unlockAtCliff
///             vested(t) = amount                                                       t ≥ end
///                       = 0                                                            t < start
///                       = unlockAtStart                                                start ≤ t < cliff
///                       = unlockAtStart + unlockAtCliff
///                         + rest × (⌊(t − cliff) / step⌋ × step) / (end − cliff)       cliff ≤ t < end
///
///         Rounds down, so it can only release less, never more; it never decreases in `t` and equals `amount` from
///         `end` on (LK-F, docs/19 §8.1).
library LockSchedule {
    struct Schedule {
        uint40 start; // may be before the lock is created (a vesting that already started)
        uint40 cliff;
        uint40 end;
        uint32 step; // seconds between unlocks after the cliff; 1 = continuous
        uint128 unlockAtStart;
        uint128 unlockAtCliff;
    }

    /// @notice `start ≤ cliff ≤ end`, `step > 0` dividing `end − cliff`, and the two one-off unlocks within `amount`.
    ///         Times against the clock (end in the future, duration cap) are the locker's to check.
    function isValid(Schedule memory s, uint128 amount) internal pure returns (bool) {
        if (s.start > s.cliff || s.cliff > s.end) return false;
        if (s.step == 0 || (s.end - s.cliff) % s.step != 0) return false;
        return uint256(s.unlockAtStart) + s.unlockAtCliff <= amount;
    }

    /// @notice How much of `amount` has unlocked at time `t`. Only meaningful for a schedule that `isValid`.
    function vestedAt(Schedule memory s, uint128 amount, uint256 t) internal pure returns (uint128) {
        if (t >= s.end) return amount;
        if (t < s.start) return 0;
        if (t < s.cliff) return s.unlockAtStart;
        // Here cliff ≤ t < end, so end − cliff > 0 and the elapsed steps stay below it.
        uint256 rest = uint256(amount) - s.unlockAtStart - s.unlockAtCliff;
        // Rounding down to whole steps is the point: a stepped schedule unlocks nothing between two steps.
        // slither-disable-next-line divide-before-multiply
        uint256 elapsed = (t - s.cliff) / s.step * s.step;
        // At most `amount`: rest × elapsed / (end − cliff) ≤ rest because elapsed < end − cliff.
        // forge-lint: disable-next-line(unsafe-typecast)
        return uint128(uint256(s.unlockAtStart) + s.unlockAtCliff + rest * elapsed / (s.end - s.cliff));
    }
}
