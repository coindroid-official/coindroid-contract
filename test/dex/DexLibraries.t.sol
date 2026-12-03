// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.38;

import {Test} from "forge-std/Test.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {TickPrice} from "../../src/dex/libraries/TickPrice.sol";
import {LevelBitmap} from "../../src/dex/libraries/LevelBitmap.sol";

contract TickPriceHarness {
    function price(int24 t) external pure returns (uint256) {
        return TickPrice.priceX128(t);
    }
}

contract TickPriceTest is Test {
    TickPriceHarness internal h = new TickPriceHarness();

    function test_zeroIsOne() public view {
        assertEq(h.price(0), 1 << 128);
    }

    function test_extremesDoNotOverflow() public view {
        assertGt(h.price(TickPrice.MIN_TICK), 0);
        assertGt(h.price(TickPrice.MAX_TICK), h.price(TickPrice.MAX_TICK - 1));
    }

    function test_outOfRange() public {
        vm.expectRevert(abi.encodeWithSelector(TickPrice.TickOutOfRange.selector, TickPrice.MAX_TICK + 1));
        h.price(TickPrice.MAX_TICK + 1);
    }

    /// Neighbouring ticks differ by 0.01% (to 1e-9 relative).
    function testFuzz_stepIsOneBasisPoint(int24 t) public view {
        t = int24(bound(t, TickPrice.MIN_TICK, TickPrice.MAX_TICK - 1));
        uint256 a = h.price(t);
        uint256 b = h.price(t + 1);
        assertApproxEqRel(b * 10_000, a * 10_001, 1e9);
    }

    /// price(t) * price(-t) == 1 (to 1e-12 relative where precision allows).
    function testFuzz_symmetric(int24 t) public view {
        t = int24(bound(t, 0, 300_000));
        assertApproxEqRel(Math.mulDiv(h.price(t), h.price(-t), 1 << 128), 1 << 128, 1e6);
    }

    function test_knownValue() public view {
        // floor(1.0001^-299350 * 2^128), 1.0001^-299350 = 1.00010286...e-13 (80-digit decimal, off-chain).
        assertApproxEqAbs(h.price(-299_350), 34_031_736_987_500_801_492_954_016, 1);
        // Positive side goes through the inversion; floor(1.0001^100000 * 2^128) to 1e-15 relative.
        assertApproxEqRel(h.price(100_000), 7_491_471_493_045_233_295_460_405_875_225_302_951_953_303, 1e3);
    }
}

contract BitmapHarness {
    using LevelBitmap for LevelBitmap.Bitmap;

    LevelBitmap.Bitmap internal bm;

    function set(uint256 i) external {
        bm.set(i);
    }

    function clear(uint256 i) external {
        bm.clear(i);
    }

    function highest() external view returns (uint256) {
        return bm.highest();
    }

    function lowest() external view returns (uint256) {
        return bm.lowest();
    }

    function nextAbove(uint256 i) external view returns (uint256) {
        return bm.nextAbove(i);
    }

    function nextBelow(uint256 i) external view returns (uint256) {
        return bm.nextBelow(i);
    }
}

contract LevelBitmapTest is Test {
    uint256 internal constant NONE = type(uint256).max;

    /// Compare against a sorted reference set over random sets and clears spread across all three levels.
    function testFuzz_matchesReference(uint256 seed) public {
        BitmapHarness h = new BitmapHarness();
        uint256[] memory ref = new uint256[](24);
        bool[] memory live = new bool[](24);
        for (uint256 i; i < 24; ++i) {
            // Mix nearby and far indices so words at every level are exercised.
            uint256 r = uint256(keccak256(abi.encode(seed, i)));
            ref[i] = i % 3 == 0 ? r % (1 << 24) : (8_388_608 + (r % 600)) - 300;
        }
        for (uint256 step; step < 60; ++step) {
            uint256 r = uint256(keccak256(abi.encode(seed, "op", step)));
            uint256 k = r % 24;
            if ((r >> 8) % 3 == 0 && live[k]) {
                h.clear(ref[k]);
                live[k] = false;
                for (uint256 j; j < 24; ++j) {
                    if (ref[j] == ref[k]) live[j] = false;
                }
            } else {
                h.set(ref[k]);
                for (uint256 j; j < 24; ++j) {
                    if (ref[j] == ref[k]) live[j] = true;
                }
            }
            uint256 probe = ref[(r >> 16) % 24];
            (uint256 lo, uint256 hi, uint256 above, uint256 below) = _expect(ref, live, probe);
            assertEq(h.lowest(), lo, "lowest");
            assertEq(h.highest(), hi, "highest");
            assertEq(h.nextAbove(probe), above, "nextAbove");
            assertEq(h.nextBelow(probe), below, "nextBelow");
        }
    }

    function _expect(uint256[] memory ref, bool[] memory live, uint256 probe)
        private
        pure
        returns (uint256 lo, uint256 hi, uint256 above, uint256 below)
    {
        lo = NONE;
        hi = NONE;
        above = NONE;
        below = NONE;
        for (uint256 j; j < ref.length; ++j) {
            if (!live[j]) continue;
            uint256 v = ref[j];
            if (lo == NONE || v < lo) lo = v;
            if (hi == NONE || v > hi) hi = v;
            if (v > probe && (above == NONE || v < above)) above = v;
            if (v < probe && (below == NONE || v > below)) below = v;
        }
    }

    function test_edges() public {
        BitmapHarness h = new BitmapHarness();
        assertEq(h.highest(), NONE);
        h.set(0);
        h.set((1 << 24) - 1);
        assertEq(h.lowest(), 0);
        assertEq(h.highest(), (1 << 24) - 1);
        assertEq(h.nextAbove(0), (1 << 24) - 1);
        assertEq(h.nextBelow((1 << 24) - 1), 0);
        assertEq(h.nextAbove((1 << 24) - 1), NONE);
        assertEq(h.nextBelow(0), NONE);
        h.clear(0);
        assertEq(h.lowest(), (1 << 24) - 1);
    }
}
