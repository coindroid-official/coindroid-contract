// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.38;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {Clones} from "@openzeppelin/contracts/proxy/Clones.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {ReentrancyGuardTransient} from "@openzeppelin/contracts/utils/ReentrancyGuardTransient.sol";

/// @title StakingPool — one staking-rewards campaign (docs/20 §5, §10)
/// @notice Each pool is an EIP-1167 clone of this contract created by the StakingFactory, with its parameters stored
///         as immutable clone arguments: nothing about a pool can change after creation (D70), and there is no
///         initializer anyone could call first (R16).
///
///         The whole reward is deposited at creation and streamed at a fixed rate over `[startTime, endTime)`,
///         split among stakers in proportion to their stake (the Synthetix `StakingRewards` accumulator, §4.1).
///         There is no promised rate: what a staker earns depends on how much everyone stakes.
///
///         Lifecycle (D69): before `startTime` anyone may stake (nothing accrues yet) and the creator may cancel,
///         which returns the reward → from `startTime` to `endTime` rewards accrue; nobody, not even the creator,
///         can take anything out but stakers themselves → after `endTime` stakers keep withdrawing and claiming,
///         and the reward that was never allocated (periods with nothing staked, rounding) can go back to the
///         creator once.
///
///         Accounting rules (docs/20 §10.2):
///         - principal, reward, allocated and claimed are booked separately; `balanceOf(this)` is never used to
///           infer anything, so the staking token may equal the reward token (R4) and stray transfers change
///           nothing (R5);
///         - `withdraw` never touches the reward token: principal always comes back, whatever the reward token does
///           (R11); there is no pause and no lock (D71);
///         - the accumulator is scaled by 1e36 and the rate by 1e18, so low-decimal rewards still accrue against a
///           large stake (R2, R3).
///
///         The operator has no function here at all.
contract StakingPool is ReentrancyGuardTransient {
    using SafeERC20 for IERC20;

    /// Immutable clone arguments, `abi.encode`d by the factory.
    struct Params {
        address stakingToken;
        address rewardToken;
        uint256 totalReward; // deposited in full at creation; ≤ MAX_TOTAL_REWARD
        uint40 startTime;
        uint40 endTime;
        address creator;
    }

    enum Status {
        Scheduled, // before startTime: staking open, nothing accrues, the creator may cancel
        Active, // rewards accrue
        Ended, // endTime reached: withdraw and claim only; unallocated reward may be swept
        Cancelled // cancelled before start: withdraw only
    }

    /// Scale of `rewardRate` (reward per second × 1e18).
    uint256 public constant RATE_SCALE = 1e18;
    /// Scale of the accumulator: reward per staked unit × 1e36 (R3).
    uint256 public constant ACC_SCALE = 1e36;
    /// Bounds the arithmetic: with ≤ 2^128 reward, the accumulator stays below 2^128 × 1e36 < 2^248 even with 1 wei
    /// staked (R3). Enforced by the factory; repeated here for the reader.
    uint256 public constant MAX_TOTAL_REWARD = type(uint128).max;

    /// The factory that deployed this implementation (and so every clone of it).
    address public immutable FACTORY;
    /// This implementation's own address: its functions refuse to run anywhere but in a clone.
    address private immutable _SELF;

    uint256 public totalStaked;
    mapping(address account => uint256) public balanceOf;

    /// Accumulated reward per staked unit, × ACC_SCALE.
    uint256 public rewardPerTokenStored;
    /// Last time the accumulator was brought forward; 0 until the first update (read as `startTime`, R9).
    uint256 public lastUpdateTime;
    mapping(address account => uint256) public userRewardPerTokenPaid;
    /// Settled but unclaimed reward.
    mapping(address account => uint256) public rewards;

    /// Reward handed to stakers through the accumulator so far, × RATE_SCALE, rounded up (R1, R7).
    uint256 public allocatedScaled;
    /// Σ reward paid out to stakers.
    uint256 public claimedTotal;
    bool public cancelled;
    bool public swept;

    event Staked(address indexed account, uint256 amount);
    event Withdrawn(address indexed account, address to, uint256 amount);
    event RewardPaid(address indexed account, address to, uint256 amount);
    event Cancelled(uint256 refunded);
    event Swept(uint256 amount, address caller);

    error NotAClone();
    error ZeroAddress();
    error ZeroAmount();
    error NotCreator(address caller);
    error PoolCancelled();
    error StakingClosed(uint40 endTime);
    error AlreadyStarted(uint40 startTime);
    error NotEnded(uint40 endTime);
    error AlreadySwept();
    error InsufficientStake(uint256 balance, uint256 requested);
    error TransferAmountMismatch(uint256 expected, uint256 received);

    constructor() {
        FACTORY = msg.sender;
        _SELF = address(this);
    }

    // ───────────────────────────── Stakers ─────────────────────────────

    /// @notice Stake `amount` of the staking token (approve this pool first). Open until `endTime`, including
    ///         before `startTime`. Tokens that deliver less than `amount` (transfer fees) are refused (R8).
    function stake(uint256 amount) external nonReentrant {
        Params memory p = params();
        if (amount == 0) revert ZeroAmount();
        if (cancelled) revert PoolCancelled();
        if (block.timestamp >= p.endTime) revert StakingClosed(p.endTime);
        _update(p, msg.sender);

        IERC20 t = IERC20(p.stakingToken);
        // Credited after the transfer on purpose: what arrived must be measured first (R8). nonReentrant guards
        // the call, and the staking token is the pool's own fixed parameter.
        // aderyn-ignore-next-line(reentrancy-state-change)
        uint256 before = t.balanceOf(address(this));
        t.safeTransferFrom(msg.sender, address(this), amount);
        // aderyn-ignore-next-line(reentrancy-state-change)
        uint256 received = t.balanceOf(address(this)) - before;
        if (received != amount) revert TransferAmountMismatch(amount, received);

        totalStaked += amount;
        balanceOf[msg.sender] += amount;
        emit Staked(msg.sender, amount);
    }

    /// @notice Take back `amount` of your stake. Always possible, in every state (R11, D71).
    function withdraw(uint256 amount) external nonReentrant {
        _withdraw(params(), msg.sender, amount);
    }

    /// @notice Take back `amount` of your stake into another wallet (e.g. when the token blocks yours, R12).
    function withdrawTo(uint256 amount, address to) external nonReentrant {
        if (to == address(0)) revert ZeroAddress();
        _withdraw(params(), to, amount);
    }

    /// @notice Claim your accrued reward.
    function claim() external nonReentrant {
        _claim(params(), msg.sender);
    }

    /// @notice Claim your accrued reward into another wallet (R12).
    function claimTo(address to) external nonReentrant {
        if (to == address(0)) revert ZeroAddress();
        _claim(params(), to);
    }

    /// @notice Withdraw all your stake and claim your reward in one call. If the reward token refuses the transfer,
    ///         use `withdraw` alone: the principal never depends on it (R11).
    function exit() external nonReentrant {
        Params memory p = params();
        uint256 bal = balanceOf[msg.sender];
        if (bal != 0) _withdraw(p, msg.sender, bal);
        _claim(p, msg.sender);
    }

    function _withdraw(Params memory p, address to, uint256 amount) private {
        if (amount == 0) revert ZeroAmount();
        uint256 bal = balanceOf[msg.sender];
        if (amount > bal) revert InsufficientStake(bal, amount);
        _update(p, msg.sender);
        balanceOf[msg.sender] = bal - amount;
        totalStaked -= amount;
        emit Withdrawn(msg.sender, to, amount);
        IERC20(p.stakingToken).safeTransfer(to, amount);
    }

    /// @dev Claiming nothing is a no-op, so `exit` works for a staker with no reward.
    function _claim(Params memory p, address to) private {
        _update(p, msg.sender);
        uint256 reward = rewards[msg.sender];
        // Nothing owed: skip the transfer. Not a balance comparison anyone can steer.
        // slither-disable-next-line incorrect-equality
        if (reward == 0) return;
        rewards[msg.sender] = 0;
        claimedTotal += reward;
        emit RewardPaid(msg.sender, to, reward);
        IERC20(p.rewardToken).safeTransfer(to, reward);
    }

    // ───────────────────────────── Creator ─────────────────────────────

    /// @notice Before `startTime` only: cancel the pool and return the full reward to the creator. Stakers keep
    ///         withdrawing; new stakes are refused (R15). The creation fee is not refunded.
    function cancel() external nonReentrant {
        Params memory p = params();
        if (msg.sender != p.creator) revert NotCreator(msg.sender);
        if (cancelled) revert PoolCancelled();
        if (block.timestamp >= p.startTime) revert AlreadyStarted(p.startTime);
        cancelled = true;
        emit Cancelled(p.totalReward);
        IERC20(p.rewardToken).safeTransfer(p.creator, p.totalReward);
    }

    /// @notice After `endTime`, once: send the reward that was never allocated to stakers back to the creator.
    ///         Anyone may trigger it; the tokens only ever go to the creator (as D58 ③). It never touches principal
    ///         or reward already allocated to stakers (R1, R4).
    function sweepUnallocated() external nonReentrant {
        Params memory p = params();
        if (cancelled) revert PoolCancelled();
        if (block.timestamp < p.endTime) revert NotEnded(p.endTime);
        if (swept) revert AlreadySwept();
        _update(p, address(0));
        swept = true;
        uint256 amount = _unallocated(p);
        emit Swept(amount, msg.sender);
        if (amount != 0) IERC20(p.rewardToken).safeTransfer(p.creator, amount);
    }

    // ───────────────────────────── Accounting ─────────────────────────────

    /// @dev Brings the accumulator to now (clamped to the reward window) and settles `account` (none for 0).
    function _update(Params memory p, address account) private {
        (uint256 rpt, uint256 addScaled, uint256 t) = _accrue(p);
        if (t != 0) {
            rewardPerTokenStored = rpt;
            allocatedScaled += addScaled;
            lastUpdateTime = t;
        }
        if (account != address(0)) {
            rewards[account] = _earned(account, rpt);
            userRewardPerTokenPaid[account] = rpt;
        }
    }

    /// @dev The accumulator as of now, the allocation it adds, and the new `lastUpdateTime` (0 = no change).
    function _accrue(Params memory p) private view returns (uint256 rpt, uint256 addScaled, uint256 t) {
        rpt = rewardPerTokenStored;
        if (cancelled) return (rpt, 0, 0);
        uint256 last = lastUpdateTime;
        if (last < p.startTime) last = p.startTime;
        t = block.timestamp;
        if (t > p.endTime) t = p.endTime;
        if (t <= last) return (rpt, 0, 0);
        uint256 staked = totalStaked;
        // Nothing staked: time passes, nothing is allocated, the reward stays sweepable (R1).
        if (staked == 0) return (rpt, 0, t);
        // (t − last) × rate ≤ totalReward × 1e18 < 2^188; × 1e18 < 2^248: no overflow (R3).
        uint256 delta = (t - last) * _rate(p) * RATE_SCALE / staked;
        rpt += delta;
        // What the accumulator actually hands out (× RATE_SCALE), rounded up so that claims can never exceed it.
        addScaled = Math.mulDiv(delta, staked, RATE_SCALE, Math.Rounding.Ceil);
    }

    function _earned(address account, uint256 rpt) private view returns (uint256) {
        return Math.mulDiv(balanceOf[account], rpt - userRewardPerTokenPaid[account], ACC_SCALE) + rewards[account];
    }

    function _rate(Params memory p) private pure returns (uint256) {
        return p.totalReward * RATE_SCALE / (p.endTime - p.startTime);
    }

    function _allocated() private view returns (uint256) {
        return Math.ceilDiv(allocatedScaled, RATE_SCALE);
    }

    function _unallocated(Params memory p) private view returns (uint256) {
        uint256 a = _allocated();
        return a >= p.totalReward ? 0 : p.totalReward - a;
    }

    // ───────────────────────────── Views ─────────────────────────────

    /// @notice The pool's fixed parameters (immutable clone arguments).
    function params() public view returns (Params memory p) {
        if (address(this) == _SELF) revert NotAClone();
        return abi.decode(Clones.fetchCloneArgs(address(this)), (Params));
    }

    /// @notice Reward per second, × RATE_SCALE.
    function rewardRate() external view returns (uint256) {
        return _rate(params());
    }

    /// @notice The accumulator as of now, × ACC_SCALE.
    function rewardPerToken() external view returns (uint256 rpt) {
        (rpt,,) = _accrue(params());
    }

    /// @notice Reward `account` could claim now.
    function earned(address account) external view returns (uint256) {
        (uint256 rpt,,) = _accrue(params());
        return _earned(account, rpt);
    }

    /// @notice Reward allocated to stakers as of now (rounded up).
    function allocatedReward() external view returns (uint256) {
        (, uint256 addScaled,) = _accrue(params());
        return Math.ceilDiv(allocatedScaled + addScaled, RATE_SCALE);
    }

    /// @notice Reward not (yet) allocated to anyone; after `endTime` this is what `sweepUnallocated` returns.
    ///         0 once swept or cancelled.
    function unallocatedReward() external view returns (uint256) {
        Params memory p = params();
        if (cancelled || swept) return 0;
        (, uint256 addScaled,) = _accrue(p);
        uint256 a = Math.ceilDiv(allocatedScaled + addScaled, RATE_SCALE);
        return a >= p.totalReward ? 0 : p.totalReward - a;
    }

    function status() external view returns (Status) {
        Params memory p = params();
        if (cancelled) return Status.Cancelled;
        if (block.timestamp < p.startTime) return Status.Scheduled;
        if (block.timestamp < p.endTime) return Status.Active;
        return Status.Ended;
    }
}
