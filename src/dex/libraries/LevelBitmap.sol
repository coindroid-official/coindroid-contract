// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.38;

import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";

/// @title LevelBitmap
/// @notice Three-level bitmap over 2^24 price levels (docs/16 §14.2 "找最佳價位"). Finding the best,
///         next or previous non-empty level reads at most three storage words, no matter how many
///         levels are in use or how many were emptied before.
/// @dev    Index layout: bits 23..16 pick a bit of `root`, bits 15..8 a bit of `mids[a]`, bits 7..0 a bit
///         of `leaves[a << 8 | b]`. A parent bit is set exactly when the child word is non-zero.
library LevelBitmap {
    struct Bitmap {
        uint256 root;
        mapping(uint256 => uint256) mids;
        mapping(uint256 => uint256) leaves;
    }

    uint256 internal constant NONE = type(uint256).max;

    function set(Bitmap storage bm, uint256 idx) internal {
        (uint256 a, uint256 ab, uint256 b, uint256 c) = _split(idx);
        uint256 leaf = bm.leaves[ab];
        if (leaf == 0) {
            uint256 mid = bm.mids[a];
            if (mid == 0) bm.root |= 1 << a;
            bm.mids[a] = mid | (1 << b);
        }
        bm.leaves[ab] = leaf | (1 << c);
    }

    function clear(Bitmap storage bm, uint256 idx) internal {
        (uint256 a, uint256 ab, uint256 b, uint256 c) = _split(idx);
        uint256 leaf = bm.leaves[ab] & ~(1 << c);
        bm.leaves[ab] = leaf;
        if (leaf == 0) {
            uint256 mid = bm.mids[a] & ~(1 << b);
            bm.mids[a] = mid;
            if (mid == 0) bm.root &= ~(1 << a);
        }
    }

    function isSet(Bitmap storage bm, uint256 idx) internal view returns (bool) {
        (, uint256 ab,, uint256 c) = _split(idx);
        return bm.leaves[ab] & (1 << c) != 0;
    }

    /// @return The highest set index, or NONE.
    function highest(Bitmap storage bm) internal view returns (uint256) {
        uint256 r = bm.root;
        if (r == 0) return NONE;
        uint256 a = _msb(r);
        uint256 b = _msb(bm.mids[a]);
        return (a << 16) | (b << 8) | _msb(bm.leaves[(a << 8) | b]);
    }

    /// @return The lowest set index, or NONE.
    function lowest(Bitmap storage bm) internal view returns (uint256) {
        uint256 r = bm.root;
        if (r == 0) return NONE;
        uint256 a = _lsb(r);
        uint256 b = _lsb(bm.mids[a]);
        return (a << 16) | (b << 8) | _lsb(bm.leaves[(a << 8) | b]);
    }

    /// @return The lowest set index strictly above `idx`, or NONE.
    function nextAbove(Bitmap storage bm, uint256 idx) internal view returns (uint256) {
        (uint256 a, uint256 ab, uint256 b, uint256 c) = _split(idx);
        uint256 m = bm.leaves[ab] & _above(c);
        if (m != 0) return (ab << 8) | _lsb(m);
        m = bm.mids[a] & _above(b);
        if (m != 0) {
            uint256 b2 = _lsb(m);
            return (a << 16) | (b2 << 8) | _lsb(bm.leaves[(a << 8) | b2]);
        }
        m = bm.root & _above(a);
        if (m == 0) return NONE;
        uint256 a2 = _lsb(m);
        uint256 b3 = _lsb(bm.mids[a2]);
        return (a2 << 16) | (b3 << 8) | _lsb(bm.leaves[(a2 << 8) | b3]);
    }

    /// @return The highest set index strictly below `idx`, or NONE.
    function nextBelow(Bitmap storage bm, uint256 idx) internal view returns (uint256) {
        (uint256 a, uint256 ab, uint256 b, uint256 c) = _split(idx);
        uint256 m = bm.leaves[ab] & _below(c);
        if (m != 0) return (ab << 8) | _msb(m);
        m = bm.mids[a] & _below(b);
        if (m != 0) {
            uint256 b2 = _msb(m);
            return (a << 16) | (b2 << 8) | _msb(bm.leaves[(a << 8) | b2]);
        }
        m = bm.root & _below(a);
        if (m == 0) return NONE;
        uint256 a2 = _msb(m);
        uint256 b3 = _msb(bm.mids[a2]);
        return (a2 << 16) | (b3 << 8) | _msb(bm.leaves[(a2 << 8) | b3]);
    }

    function _split(uint256 idx) private pure returns (uint256 a, uint256 ab, uint256 b, uint256 c) {
        a = (idx >> 16) & 0xff;
        ab = (idx >> 8) & 0xffff;
        b = ab & 0xff;
        c = idx & 0xff;
    }

    /// Bits strictly above position x.
    function _above(uint256 x) private pure returns (uint256) {
        unchecked {
            return ~((uint256(2) << x) - 1); // x = 255: 2 << 255 == 0, so the mask is 0
        }
    }

    /// Bits strictly below position x.
    function _below(uint256 x) private pure returns (uint256) {
        unchecked {
            return (uint256(1) << x) - 1;
        }
    }

    function _msb(uint256 x) private pure returns (uint256) {
        return Math.log2(x);
    }

    function _lsb(uint256 x) private pure returns (uint256) {
        unchecked {
            return Math.log2(x & (~x + 1));
        }
    }
}
