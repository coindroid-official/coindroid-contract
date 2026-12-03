// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.38;

import {ERC721} from "@openzeppelin/contracts/token/ERC721/ERC721.sol";
import {ERC721Enumerable} from "@openzeppelin/contracts/token/ERC721/extensions/ERC721Enumerable.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {ReentrancyGuardTransient} from "@openzeppelin/contracts/utils/ReentrancyGuardTransient.sol";
import {Base64} from "@openzeppelin/contracts/utils/Base64.sol";
import {Strings} from "@openzeppelin/contracts/utils/Strings.sol";
import {ServiceAuthority} from "../ServiceAuthority.sol";
import {CoindroidConstants as C} from "../libraries/CoindroidConstants.sol";
import {LockSchedule} from "./LockSchedule.sol";

/// @title TokenLocker — every Coindroid token lock and vesting position (docs/19)
/// @notice Holds the tokens of all locks. Each lock is an ERC-721 position ("Coindroid Lock") whose holder may
///         withdraw what has unlocked; the release curve is fixed at creation (docs/19 §5.2):
///
///             unlockAtStart at `start`, unlockAtCliff more at `cliff`, the rest from `cliff` to `end` in steps of
///             `step` seconds (1 = continuous). A plain time lock is `cliff == end`.
///
///         Accounting is per lock only: deposited, withdrawn, refunded. No shares, no counter shared between locks
///         (docs/19 §4.2: the UNCX 2026-10 loss came from share accounting).
///
///         Who can do what (docs/19 §5.4):
///         - authorized creation services (LockFactory) create locks; the owner (Safe) can only authorize a service
///           (setup phase, then 48h) or revoke one (immediately), which never touches an existing lock;
///         - anyone may trigger a withdrawal, which always pays the position's holder; the holder (or an ERC-721
///           approved account) may withdraw to another address;
///         - the creator of a cancelable lock may cancel it before it has fully unlocked: the locked part goes back
///           to the creator, what has unlocked stays with the holder; the creator may give up that right for good;
///         - the holder of a plain time lock may push its end later, never earlier.
///         There is no function that moves, migrates or changes an existing lock for anybody else: no migrate, no
///         generic call, no upgrade (docs/19 §4.2, §5.4).
contract TokenLocker is ERC721Enumerable, ServiceAuthority, ReentrancyGuardTransient {
    using SafeERC20 for IERC20;

    string public constant VERSION = C.VERSION;
    /// Latest end a lock may have, counted from its creation or extension (D66): stops unit mistakes; to lock for
    /// good, burn the tokens instead.
    uint256 public constant MAX_DURATION = 10 * 365 days;

    struct LockParams {
        address token;
        uint128 amount;
        address recipient; // first holder of the position
        LockSchedule.Schedule schedule;
        bool cancelable;
        bool transferable;
    }

    /// Storage of one lock, five slots.
    struct Lock {
        address token;
        uint40 start;
        uint40 cliff;
        address creator;
        uint40 end;
        uint32 step;
        bool cancelable; // false once renounced
        bool transferable;
        bool cancelled;
        uint128 deposited;
        uint128 withdrawn;
        uint128 unlockAtStart;
        uint128 unlockAtCliff;
        uint128 refunded; // the locked part sent back to the creator by `cancel`
    }

    mapping(uint256 lockId => Lock) private _locks;
    /// Lock ids run from 1; there is no burn, so this is also the number of locks.
    uint256 private _count;
    mapping(address token => uint256[]) private _byToken;
    mapping(address creator => uint256[]) private _byCreator;

    event LockCreated(
        uint256 indexed lockId,
        address indexed creator,
        address indexed token,
        address recipient,
        uint128 amount,
        LockSchedule.Schedule schedule,
        bool cancelable,
        bool transferable,
        address service
    );
    event Withdrawn(uint256 indexed lockId, address indexed to, uint128 amount, address caller);
    /// `withdrawMultiple` skipped this lock because the token refused the transfer; nothing changed for it.
    event WithdrawFailed(uint256 indexed lockId);
    event Cancelled(uint256 indexed lockId, uint128 refunded, uint128 leftForHolder);
    event Renounced(uint256 indexed lockId);
    event Extended(uint256 indexed lockId, uint40 oldEnd, uint40 newEnd);

    error InvalidAmount();
    error InvalidSchedule();
    error EndInPast(uint40 end);
    error DurationTooLong(uint256 duration);
    error FundingMismatch(uint128 expected, uint256 received);
    error NothingToWithdraw(uint256 lockId);
    error AmountAboveWithdrawable(uint128 amount, uint128 withdrawable);
    error NotHolderOrApproved(address caller);
    error NotCreator(address caller);
    error NotHolder(address caller);
    error NotCancelable(uint256 lockId);
    error AlreadyCancelled(uint256 lockId);
    error FullyUnlocked(uint256 lockId);
    error NotATimeLock(uint256 lockId);
    error EndNotLater(uint40 end, uint40 newEnd);
    error LockEnded(uint256 lockId);
    error NotTransferable(uint256 lockId);

    constructor(address initialOwner) ERC721("Coindroid Lock", "CDLOCK") ServiceAuthority(initialOwner) {}

    // ───────────────────────────── Creation (services only) ─────────────────────────────

    /// @notice Create a lock for `creator`. Only an authorized service may call this, and it must have approved
    ///         exactly `p.amount` of `p.token` to this contract: the lock pulls it and checks what arrived, so a
    ///         token that takes a fee on transfer is refused (docs/19 §7). Users never approve this contract.
    function create(address creator, LockParams calldata p) external nonReentrant onlyService returns (uint256 lockId) {
        _validate(creator, p);
        lockId = ++_count;
        LockSchedule.Schedule calldata s = p.schedule;
        _locks[lockId] = Lock({
            token: p.token,
            start: s.start,
            cliff: s.cliff,
            creator: creator,
            end: s.end,
            step: s.step,
            cancelable: p.cancelable,
            transferable: p.transferable,
            cancelled: false,
            deposited: p.amount,
            withdrawn: 0,
            unlockAtStart: s.unlockAtStart,
            unlockAtCliff: s.unlockAtCliff,
            refunded: 0
        });
        _byToken[p.token].push(lockId);
        _byCreator[creator].push(lockId);
        // `_mint`, not `_safeMint`: no callback into the recipient, so a contract wallet without
        // `onERC721Received` can still be a beneficiary.
        // forge-lint: disable-next-line(unsafe-oz-erc721-mint)
        _mint(p.recipient, lockId);

        IERC20 t = IERC20(p.token);
        uint256 before = t.balanceOf(address(this));
        t.safeTransferFrom(msg.sender, address(this), p.amount);
        uint256 received = t.balanceOf(address(this)) - before;
        if (received != p.amount) revert FundingMismatch(p.amount, received);

        emit LockCreated(lockId, creator, p.token, p.recipient, p.amount, s, p.cancelable, p.transferable, msg.sender);
    }

    function _validate(address creator, LockParams calldata p) private view {
        if (creator == address(0) || p.recipient == address(0) || p.token == address(0)) revert ZeroAddress();
        if (p.token.code.length == 0) revert NotAContract(p.token);
        if (p.amount == 0) revert InvalidAmount();
        LockSchedule.Schedule calldata s = p.schedule;
        if (!LockSchedule.isValid(s, p.amount)) revert InvalidSchedule();
        if (s.end <= block.timestamp) revert EndInPast(s.end);
        uint256 duration = s.end - block.timestamp;
        if (duration > MAX_DURATION) revert DurationTooLong(duration);
    }

    // ───────────────────────────── Holders ─────────────────────────────

    /// @notice Withdraw everything that has unlocked to the position's holder. Anyone may send it (a sponsor can
    ///         pay the gas); the tokens only ever go to the holder.
    function withdraw(uint256 lockId) external nonReentrant {
        address holder = _requireOwned(lockId);
        uint128 amount = _withdrawable(_locks[lockId]);
        // Nothing unlocked yet: vested minus withdrawn from the lock's own records, not a balance anyone can steer.
        // slither-disable-next-line incorrect-equality
        if (amount == 0) revert NothingToWithdraw(lockId);
        _payOut(lockId, holder, amount);
    }

    /// @notice Withdraw `amount` of what has unlocked to `to`: the holder (or an account the holder approved for
    ///         this position) can collect at another wallet, also when the position cannot be transferred.
    function withdrawTo(uint256 lockId, address to, uint128 amount) external nonReentrant {
        address holder = _requireOwned(lockId);
        if (!_isAuthorized(holder, msg.sender, lockId)) revert NotHolderOrApproved(msg.sender);
        if (to == address(0)) revert ZeroAddress();
        if (amount == 0) revert NothingToWithdraw(lockId);
        uint128 available = _withdrawable(_locks[lockId]);
        if (amount > available) revert AmountAboveWithdrawable(amount, available);
        _payOut(lockId, to, amount);
    }

    /// @notice `withdraw` for several locks. Locks that do not exist or have nothing to withdraw are skipped, and
    ///         so is one whose token refuses the transfer (it emits `WithdrawFailed`): one bad lock never blocks
    ///         the others.
    function withdrawMultiple(uint256[] calldata lockIds) external nonReentrant {
        for (uint256 i; i < lockIds.length; ++i) {
            uint256 id = lockIds[i];
            if (id == 0 || id > _count) continue;
            Lock storage l = _locks[id];
            uint128 amount = _withdrawable(l);
            // Same as `withdraw`: skip a lock with nothing unlocked, from its own records.
            // slither-disable-next-line incorrect-equality
            if (amount == 0) continue;
            address holder = _ownerOf(id);
            // Recorded before the transfer, undone if the token refuses it.
            l.withdrawn += amount;
            if (IERC20(l.token).trySafeTransfer(holder, amount)) {
                emit Withdrawn(id, holder, amount, msg.sender);
            } else {
                l.withdrawn -= amount;
                emit WithdrawFailed(id);
            }
        }
    }

    /// @dev Effects before the transfer; every entry point holding it is `nonReentrant`.
    function _payOut(uint256 lockId, address to, uint128 amount) private {
        Lock storage l = _locks[lockId];
        l.withdrawn += amount;
        IERC20(l.token).safeTransfer(to, amount);
        emit Withdrawn(lockId, to, amount, msg.sender);
    }

    /// @notice A plain time lock's holder may move its unlock time later, never earlier, and never more than
    ///         `MAX_DURATION` from now.
    function extend(uint256 lockId, uint40 newEnd) external nonReentrant {
        address holder = _requireOwned(lockId);
        if (msg.sender != holder) revert NotHolder(msg.sender);
        Lock storage l = _locks[lockId];
        if (l.cliff != l.end || l.unlockAtStart != 0) revert NotATimeLock(lockId);
        if (l.cancelled) revert AlreadyCancelled(lockId);
        uint40 oldEnd = l.end;
        if (block.timestamp >= oldEnd) revert LockEnded(lockId);
        if (newEnd <= oldEnd) revert EndNotLater(oldEnd, newEnd);
        uint256 duration = newEnd - block.timestamp;
        if (duration > MAX_DURATION) revert DurationTooLong(duration);
        l.cliff = newEnd;
        l.end = newEnd;
        emit Extended(lockId, oldEnd, newEnd);
    }

    // ───────────────────────────── Creators ─────────────────────────────

    /// @notice Cancel a cancelable lock before it has fully unlocked: the part still locked goes back to the
    ///         creator, what has unlocked but was not withdrawn stays with the holder. Only once.
    function cancel(uint256 lockId) external nonReentrant {
        _requireOwned(lockId);
        Lock storage l = _locks[lockId];
        if (msg.sender != l.creator) revert NotCreator(msg.sender);
        if (l.cancelled) revert AlreadyCancelled(lockId);
        if (!l.cancelable) revert NotCancelable(lockId);
        uint128 vested = _vested(l, block.timestamp);
        uint128 deposited = l.deposited;
        if (vested >= deposited) revert FullyUnlocked(lockId);
        uint128 refund = deposited - vested;
        l.cancelled = true;
        l.cancelable = false;
        l.refunded = refund;
        IERC20(l.token).safeTransfer(l.creator, refund);
        emit Cancelled(lockId, refund, vested - l.withdrawn);
    }

    /// @notice Give up the right to cancel, for good.
    function renounce(uint256 lockId) external nonReentrant {
        _requireOwned(lockId);
        Lock storage l = _locks[lockId];
        if (msg.sender != l.creator) revert NotCreator(msg.sender);
        if (l.cancelled) revert AlreadyCancelled(lockId);
        if (!l.cancelable) revert NotCancelable(lockId);
        l.cancelable = false;
        emit Renounced(lockId);
    }

    // ───────────────────────────── Positions ─────────────────────────────

    /// @dev A position moves only when it was created transferable. Minting is always allowed; there is no burn.
    function _update(address to, uint256 tokenId, address auth) internal override returns (address from) {
        from = _ownerOf(tokenId);
        if (from != address(0) && !_locks[tokenId].transferable) revert NotTransferable(tokenId);
        return super._update(to, tokenId, auth);
    }

    /// @notice On-chain JSON metadata: token, amounts and times. No image (docs/19 §5.3).
    function tokenURI(uint256 lockId) public view override returns (string memory) {
        _requireOwned(lockId);
        Lock storage l = _locks[lockId];
        string memory json = string.concat(
            '{"name":"Coindroid Lock #',
            Strings.toString(lockId),
            '","description":"Token lock on Coindroid. Check the lock on-chain before relying on it.","attributes":[',
            _attr("token", Strings.toHexString(l.token)),
            ",",
            _attr("amount", Strings.toString(l.deposited)),
            ",",
            _attr("withdrawn", Strings.toString(l.withdrawn)),
            ",",
            _attr("start", Strings.toString(l.start)),
            ",",
            _attr("cliff", Strings.toString(l.cliff))
        );
        json = string.concat(
            json,
            ",",
            _attr("end", Strings.toString(l.end)),
            ",",
            _attr("cancelable", l.cancelable ? "yes" : "no"),
            ",",
            _attr("cancelled", l.cancelled ? "yes" : "no"),
            ",",
            _attr("transferable", l.transferable ? "yes" : "no"),
            "]}"
        );
        return string.concat("data:application/json;base64,", Base64.encode(bytes(json)));
    }

    function _attr(string memory name, string memory value) private pure returns (string memory) {
        return string.concat('{"trait_type":"', name, '","value":"', value, '"}');
    }

    // ───────────────────────────── Views ─────────────────────────────

    function lockOf(uint256 lockId) external view returns (Lock memory) {
        _requireOwned(lockId);
        return _locks[lockId];
    }

    /// @notice How much of the lock has unlocked at `time` (whether withdrawn or not). After a cancel this stays
    ///         at what had unlocked when it was cancelled.
    function vestedAmountOf(uint256 lockId, uint40 time) external view returns (uint128) {
        _requireOwned(lockId);
        return _vested(_locks[lockId], time);
    }

    /// @notice What the holder can withdraw now.
    function withdrawableAmountOf(uint256 lockId) external view returns (uint128) {
        _requireOwned(lockId);
        return _withdrawable(_locks[lockId]);
    }

    /// @notice Still locked now: neither unlocked nor sent back by a cancel.
    function lockedAmountOf(uint256 lockId) external view returns (uint128) {
        _requireOwned(lockId);
        Lock storage l = _locks[lockId];
        return l.deposited - l.refunded - _vested(l, block.timestamp);
    }

    function totalLocks() external view returns (uint256) {
        return _count;
    }

    function lockCountOfToken(address token) external view returns (uint256) {
        return _byToken[token].length;
    }

    function lockCountOfCreator(address creator) external view returns (uint256) {
        return _byCreator[creator].length;
    }

    /// @notice Locks of `token` in creation order. The list only grows (D19).
    function locksOfTokenPage(address token, uint256 offset, uint256 limit) external view returns (uint256[] memory) {
        return _page(_byToken[token], offset, limit);
    }

    /// @notice Locks made by `creator` in creation order. The list only grows (D19).
    function locksOfCreatorPage(address creator, uint256 offset, uint256 limit)
        external
        view
        returns (uint256[] memory)
    {
        return _page(_byCreator[creator], offset, limit);
    }

    /// @dev After a cancel the curve stops where it was: everything not refunded counts as unlocked.
    function _vested(Lock storage l, uint256 time) private view returns (uint128) {
        if (l.cancelled) return l.deposited - l.refunded;
        return LockSchedule.vestedAt(
            LockSchedule.Schedule({
                start: l.start,
                cliff: l.cliff,
                end: l.end,
                step: l.step,
                unlockAtStart: l.unlockAtStart,
                unlockAtCliff: l.unlockAtCliff
            }),
            l.deposited,
            time
        );
    }

    function _withdrawable(Lock storage l) private view returns (uint128) {
        return _vested(l, block.timestamp) - l.withdrawn;
    }

    function _page(uint256[] storage list, uint256 offset, uint256 limit) private view returns (uint256[] memory page) {
        uint256 len = list.length;
        if (offset >= len) return new uint256[](0);
        // Compare against the remaining length so `offset + limit` can never overflow.
        uint256 end = limit > len - offset ? len : offset + limit;
        page = new uint256[](end - offset);
        for (uint256 i = offset; i < end; ++i) {
            page[i - offset] = list[i];
        }
    }
}
