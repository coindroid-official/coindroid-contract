// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.38;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC20Permit} from "@openzeppelin/contracts/token/ERC20/extensions/IERC20Permit.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {Clones} from "@openzeppelin/contracts/proxy/Clones.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {ReentrancyGuardTransient} from "@openzeppelin/contracts/utils/ReentrancyGuardTransient.sol";
import {TokenReads} from "./TokenReads.sol";

interface IOwnable2StepLike {
    function transferOwnership(address newOwner) external;
    function acceptOwnership() external;
}

interface IBurnable {
    function burn(uint256 amount) external;
}

/// @title MigrationPool — one migration of an old token into a new one (docs/24 §5)
/// @notice Each migration is an EIP-1167 clone of this contract created by the MigrationFactory, with its parameters
///         stored as immutable clone arguments: no initializer anyone could call first, and nothing but the end time
///         can change after creation (and that only later, D95).
///
///         Holders swap the old token for the new one themselves, at a fixed ratio, in one transaction: the old
///         tokens they give and the new tokens they get move together or not at all. The new tokens are deposited in
///         advance, enough for the old token's whole supply; nobody, not even the creator, can take them out once the
///         migration has started, and nobody can ever take out an old token that came in (M2).
///
///         "Started" means one thing everywhere (D98): active and at or past `startTime`. A migration is active from
///         creation when the old token cannot gain supply (kind A: no owner; kind D: the owner is an earlier pool that
///         has started), and from `activate()` when the old token's owner hands ownership over to this pool first
///         (kinds B and C). Before it starts the creator may cancel: the deposit goes back, and so does the ownership.
///
///         Accounting (docs/24 §5.4): deposited, paid, retired and refunded are booked separately; `balanceOf(this)`
///         is only ever used to measure a transfer, so stray tokens change nothing. There is no record per holder,
///         and no event here names an address (D100): the token's own Transfer events already do.
///
///         The operator has no function here at all.
contract MigrationPool is ReentrancyGuardTransient {
    using SafeERC20 for IERC20;

    /// Why the creator may open a migration for the old token (docs/24 §5.2). Decided by the factory at creation.
    enum Kind {
        A1, // Coindroid token that never had an owner: opened by the creator the registry recorded
        A2, // Coindroid token whose owner renounced: same, with a notice (D99)
        B, // Coindroid token with an owner: opened by the owner, who hands ownership over to the pool
        C, // external token with an owner: same as B; its other powers cannot be verified
        D // later migration of a token whose owner is an earlier pool that has started: opened by that pool's creator
    }

    enum Status {
        Pending, // B, C: ownership not handed over yet; may still be activated before startTime
        Expired, // B, C: startTime passed without activation; can never open, only be cancelled
        Ready, // active, before startTime; the creator may cancel
        Open, // started: holders migrate; nobody can take the deposit out
        Ended, // past the end: the rest of the deposit goes back to the creator
        Cancelled // cancelled before it started: deposit returned
    }

    /// Immutable clone arguments, `abi.encode`d by the factory.
    struct Params {
        address oldToken;
        address newToken;
        uint256 num; // newOut = oldIn × num / den, in the tokens' smallest units
        uint256 den;
        uint40 startTime;
        uint40 endTime; // NO_END = no end; otherwise the end at creation (only `extend` moves it, later)
        address creator;
        Kind kind;
        bool burnsOld; // the old token is a Coindroid token: burnt on arrival; otherwise kept here forever (D97)
    }

    /// "No end", chosen at creation and kept for good (D95): with 0 instead, "only later" would let a creator turn
    /// "no end" into "ends tomorrow" and take the rest (docs/24 §5.5).
    uint40 public constant NO_END = type(uint40).max;

    /// The factory that deployed this implementation (and so every clone of it).
    address public immutable FACTORY;
    /// This implementation's own address: its functions refuse to run anywhere but in a clone.
    address private immutable _SELF;

    /// Σ new tokens deposited (at creation, and by anyone later).
    uint256 public reserve;
    /// Σ new tokens paid to holders.
    uint256 public paid;
    /// Σ old tokens that came in (burnt or kept).
    uint256 public retired;
    /// Σ new tokens returned to the creator (cancel or sweep).
    uint256 public refunded;
    /// The end after `extend`; 0 until extended.
    uint40 public extendedEnd;
    /// B, C: ownership handed over and accepted. A and D are active from creation without it.
    bool public activated;
    bool public cancelled;

    event Activated();
    event Migrated(uint256 oldIn, uint256 newOut);
    event ToppedUp(uint256 amount);
    event Extended(uint40 oldEnd, uint40 newEnd);
    event Cancelled(uint256 refunded);
    event Swept(uint256 amount);
    event OwnershipReturned(address to);
    event OwnershipReturnFailed();

    error NotAClone();
    error ZeroAddress();
    error ZeroAmount();
    error NotCreator(address caller);
    error NotOpen(Status status);
    error NothingToActivate();
    error AlreadyActivated();
    error PoolCancelled();
    error StartPassed(uint40 startTime);
    error OwnerChanged(address owner);
    error OwnershipNotHandedOver();
    error OldTokenPaused();
    error Underfunded(uint256 required, uint256 reserve);
    error NothingToMigrate();
    error BelowMinimum(uint256 newOut, uint256 minNewOut);
    error InsufficientReserve(uint256 newOut, uint256 left);
    error TopUpClosed(Status status);
    error TransferAmountMismatch(uint256 expected, uint256 received);
    error NoEnd();
    error InvalidEnd(uint40 newEnd);
    error AlreadyStarted();
    error NotCancelled();
    error NotOwner();
    error NotEnded(Status status);
    error NothingLeft();

    constructor() {
        FACTORY = msg.sender;
        _SELF = address(this);
    }

    // ───────────────────────────── Holders ─────────────────────────────

    /// @notice Give up to `oldAmount` old tokens (approve this pool first) and get the new ones, at least
    ///         `minNewOut`. Only what the whole new tokens need is taken (`preview`); the remainder stays with you.
    function migrate(uint256 oldAmount, uint256 minNewOut) external nonReentrant {
        _migrate(params(), oldAmount, minNewOut, msg.sender);
    }

    /// @notice As `migrate`, the new tokens to `to`. That links the two addresses in public, for good (§8.6).
    function migrateTo(uint256 oldAmount, uint256 minNewOut, address to) external nonReentrant {
        if (to == address(0) || to == address(this)) revert ZeroAddress();
        _migrate(params(), oldAmount, minNewOut, to);
    }

    /// @notice As `migrate`, with an EIP-2612 permit for `oldAmount` instead of an approval. A permit someone else
    ///         used first is no reason to fail: the allowance it set is used.
    function migrateWithPermit(uint256 oldAmount, uint256 minNewOut, uint256 deadline, uint8 v, bytes32 r, bytes32 s)
        external
        nonReentrant
    {
        Params memory p = params();
        // The outcome is checked by the transfer itself: without an allowance it fails.
        try IERC20Permit(p.oldToken).permit(msg.sender, address(this), oldAmount, deadline, v, r, s) {} catch {}
        _migrate(p, oldAmount, minNewOut, msg.sender);
    }

    function _migrate(Params memory p, uint256 oldAmount, uint256 minNewOut, address to) private {
        Status st = _status(p);
        if (st != Status.Open) revert NotOpen(st);
        (uint256 oldUsed, uint256 planned) = _preview(p, oldAmount);
        if (planned == 0) revert NothingToMigrate();

        // Paid on what arrived, not on what was sent: an old token with a transfer fee can still be left (§5.4).
        // Booked after the transfer on purpose, since what arrived must be measured first; nonReentrant guards it.
        IERC20 old = IERC20(p.oldToken);
        // aderyn-ignore-next-line(reentrancy-state-change)
        uint256 before = old.balanceOf(address(this));
        old.safeTransferFrom(msg.sender, address(this), oldUsed);
        // aderyn-ignore-next-line(reentrancy-state-change)
        uint256 received = old.balanceOf(address(this)) - before;
        uint256 newOut = Math.mulDiv(received, p.num, p.den);
        // Never more than asked for, whatever a token reports.
        if (newOut > planned) newOut = planned;
        // What arrived, measured on purpose (§5.4): nothing worth one new unit means nothing to pay, and the holder's
        // own minimum is the guard. Not a balance anyone else can steer within this call (nonReentrant).
        // slither-disable-next-line incorrect-equality
        if (newOut == 0 || newOut < minNewOut) revert BelowMinimum(newOut, minNewOut);
        uint256 left = reserve - paid - refunded;
        if (newOut > left) revert InsufficientReserve(newOut, left);

        paid += newOut;
        retired += received;
        emit Migrated(received, newOut);
        if (p.burnsOld) IBurnable(p.oldToken).burn(received);
        IERC20(p.newToken).safeTransfer(to, newOut);
    }

    // ───────────────────────────── Anyone ─────────────────────────────

    /// @notice B, C: after the owner of the old token handed its ownership to this pool, make the migration active.
    ///         Only before `startTime`, so that it is open for its whole term. For an Ownable2Step token the owner
    ///         must still be the creator and the pool the pending owner, and the pool accepts; for a one-step token
    ///         the pool must already be the owner. Then the old token must not be paused (nobody could unpause it
    ///         afterwards) and the deposit must cover its supply as it is now.
    function activate() external nonReentrant {
        Params memory p = params();
        if (p.kind != Kind.B && p.kind != Kind.C) revert NothingToActivate();
        if (cancelled) revert PoolCancelled();
        if (activated) revert AlreadyActivated();
        if (block.timestamp >= p.startTime) revert StartPassed(p.startTime);

        (bool ok, address owner) = TokenReads.ownerOf(p.oldToken);
        if (!ok) revert OwnershipNotHandedOver();
        activated = true;
        if (owner != address(this)) {
            // The creator must still be the owner (D98): after a sale, the buyer cannot use a pool the seller
            // opened, which the seller could cancel to get the ownership back.
            if (owner != p.creator) revert OwnerChanged(owner);
            (bool okPending, address pending) = TokenReads.pendingOwnerOf(p.oldToken);
            if (!okPending || pending != address(this)) revert OwnershipNotHandedOver();
            IOwnable2StepLike(p.oldToken).acceptOwnership();
            (ok, owner) = TokenReads.ownerOf(p.oldToken);
            if (!ok || owner != address(this)) revert OwnershipNotHandedOver();
        }
        _checkCovered(p);
        emit Activated();
    }

    /// @notice Add new tokens to the deposit (approve this pool first). Tokens that deliver less than `amount` are
    ///         refused. Not once the migration was cancelled, has ended, or can no longer open.
    function topUp(uint256 amount) external nonReentrant {
        Params memory p = params();
        Status st = _status(p);
        if (st == Status.Cancelled || st == Status.Ended || st == Status.Expired) revert TopUpClosed(st);
        if (amount == 0) revert ZeroAmount();
        IERC20 t = IERC20(p.newToken);
        // aderyn-ignore-next-line(reentrancy-state-change)
        uint256 before = t.balanceOf(address(this));
        t.safeTransferFrom(msg.sender, address(this), amount);
        // aderyn-ignore-next-line(reentrancy-state-change)
        uint256 received = t.balanceOf(address(this)) - before;
        if (received != amount) revert TransferAmountMismatch(amount, received);
        reserve += amount;
        emit ToppedUp(amount);
    }

    /// @notice After a cancel: give the old token's ownership back to the creator, if this pool holds it. Anyone may
    ///         trigger it, again after a failed attempt or after ownership arrived late (one-step tokens); it only
    ///         ever goes to the creator.
    function returnOwnership() external nonReentrant {
        Params memory p = params();
        if (!cancelled) revert NotCancelled();
        (bool ok, address owner) = TokenReads.ownerOf(p.oldToken);
        if (!ok || owner != address(this)) revert NotOwner();
        emit OwnershipReturned(p.creator);
        IOwnable2StepLike(p.oldToken).transferOwnership(p.creator);
    }

    /// @notice After the end: send what is left of the deposit back to the creator. Anyone may trigger it; the tokens
    ///         only ever go to the creator.
    function sweep() external nonReentrant {
        Params memory p = params();
        Status st = _status(p);
        if (st != Status.Ended) revert NotEnded(st);
        uint256 amount = reserve - paid - refunded;
        // The pool's own books (deposited − paid − refunded), never `balanceOf`: 0 means already returned.
        // slither-disable-next-line incorrect-equality
        if (amount == 0) revert NothingLeft();
        refunded += amount;
        emit Swept(amount);
        IERC20(p.newToken).safeTransfer(p.creator, amount);
    }

    // ───────────────────────────── Creator ─────────────────────────────

    /// @notice Before the migration starts (including when it can no longer open): cancel it. The deposit goes back
    ///         to the creator, and so does the old token's ownership if this pool holds it; if the token refuses,
    ///         the deposit still comes back and `returnOwnership` can be tried again.
    function cancel() external nonReentrant {
        Params memory p = params();
        if (msg.sender != p.creator) revert NotCreator(msg.sender);
        Status st = _status(p);
        if (st == Status.Cancelled) revert PoolCancelled();
        if (st == Status.Open || st == Status.Ended) revert AlreadyStarted();
        cancelled = true;
        uint256 amount = reserve - paid - refunded;
        refunded += amount;
        emit Cancelled(amount);
        if (amount != 0) IERC20(p.newToken).safeTransfer(p.creator, amount);

        (bool ok, address owner) = TokenReads.ownerOf(p.oldToken);
        if (ok && owner == address(this)) {
            try IOwnable2StepLike(p.oldToken).transferOwnership(p.creator) {
                emit OwnershipReturned(p.creator);
            } catch {
                emit OwnershipReturnFailed();
            }
        }
    }

    /// @notice While open: move the end later. Never earlier, and a migration without an end keeps having none.
    function extend(uint40 newEnd) external {
        Params memory p = params();
        if (msg.sender != p.creator) revert NotCreator(msg.sender);
        if (p.endTime == NO_END) revert NoEnd();
        Status st = _status(p);
        if (st != Status.Open) revert NotOpen(st);
        uint40 current = _end(p);
        if (newEnd <= current || newEnd == NO_END) revert InvalidEnd(newEnd);
        extendedEnd = newEnd;
        emit Extended(current, newEnd);
    }

    // ───────────────────────────── Internals ─────────────────────────────

    function _active(Params memory p) private view returns (bool) {
        return activated || (p.kind != Kind.B && p.kind != Kind.C);
    }

    function _end(Params memory p) private view returns (uint40) {
        uint40 e = extendedEnd;
        return e == 0 ? p.endTime : e;
    }

    function _status(Params memory p) private view returns (Status) {
        if (cancelled) return Status.Cancelled;
        if (!_active(p)) return block.timestamp < p.startTime ? Status.Pending : Status.Expired;
        if (block.timestamp < p.startTime) return Status.Ready;
        uint40 end = _end(p);
        if (end == NO_END || block.timestamp < end) return Status.Open;
        return Status.Ended;
    }

    /// @dev newOut rounded down; then the smallest oldUsed that still yields it, so the remainder stays with the
    ///      holder (§5.4). oldUsed ≤ oldAmount, and mulDiv(oldUsed, num, den) == newOut.
    function _preview(Params memory p, uint256 oldAmount) private pure returns (uint256 oldUsed, uint256 newOut) {
        newOut = Math.mulDiv(oldAmount, p.num, p.den);
        if (newOut == 0) return (0, 0);
        oldUsed = Math.mulDiv(newOut, p.den, p.num, Math.Rounding.Ceil);
    }

    /// @dev The old token is not paused, and the deposit covers its whole supply as it is now (§5.3, MG-D).
    function _checkCovered(Params memory p) private view {
        if (TokenReads.isPaused(p.oldToken)) revert OldTokenPaused();
        uint256 need = Math.mulDiv(IERC20(p.oldToken).totalSupply(), p.num, p.den);
        if (reserve < need) revert Underfunded(need, reserve);
    }

    // ───────────────────────────── Views ─────────────────────────────

    /// @notice The migration's fixed parameters (immutable clone arguments). `endTime` here is the one at creation;
    ///         `endTime()` is the one in force.
    function params() public view returns (Params memory p) {
        if (address(this) == _SELF) revert NotAClone();
        return abi.decode(Clones.fetchCloneArgs(address(this)), (Params));
    }

    function status() external view returns (Status) {
        return _status(params());
    }

    /// @notice The end in force; NO_END when there is none.
    function endTime() external view returns (uint40) {
        return _end(params());
    }

    /// @notice Whether the migration has started (D98). Once true, always true.
    function started() external view returns (bool) {
        Status st = _status(params());
        return st == Status.Open || st == Status.Ended;
    }

    /// @notice What `migrate(oldAmount, …)` takes and gives for an old token without a transfer fee.
    function preview(uint256 oldAmount) external view returns (uint256 oldUsed, uint256 newOut) {
        return _preview(params(), oldAmount);
    }

    /// @notice New tokens still in the deposit for holders (or for the creator, after the end or a cancel).
    function remaining() external view returns (uint256) {
        return reserve - paid - refunded;
    }

    /// @notice New tokens the deposit must hold for the old token's supply as it is now.
    function required() external view returns (uint256) {
        Params memory p = params();
        return Math.mulDiv(IERC20(p.oldToken).totalSupply(), p.num, p.den);
    }
}
