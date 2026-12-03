// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.38;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {Clones} from "@openzeppelin/contracts/proxy/Clones.sol";
import {MerkleProof} from "@openzeppelin/contracts/utils/cryptography/MerkleProof.sol";
import {ReentrancyGuardTransient} from "@openzeppelin/contracts/utils/ReentrancyGuardTransient.sol";

/// @title MerkleAirdrop — one airdrop campaign (docs/18 §5)
/// @notice Each campaign is an EIP-1167 clone of this contract created by the AirdropFactory, with its
///         parameters stored as immutable clone arguments: nothing about a campaign can change after creation,
///         and there is no initializer anyone could call first.
///
///         Lifecycle (D56): funded in full at creation → before `startTime` the creator may cancel (full refund)
///         → from `startTime` until `endTime` anyone may claim for any listed account; nobody, not even the
///         creator, can take tokens out → from `endTime` claims close and the remainder can only go back to the
///         creator.
///
///         Leaves follow OpenZeppelin `StandardMerkleTree` with types (uint256 index, address account,
///         uint256 amount): `keccak256(bytes.concat(keccak256(abi.encode(index, account, amount))))`.
///         Claiming never needs an approval or a signature (docs/18 §8.3).
///
///         The operator has no function here at all (AD-E).
contract MerkleAirdrop is ReentrancyGuardTransient {
    using SafeERC20 for IERC20;

    /// Immutable clone arguments, `abi.encode`d by the factory.
    struct Params {
        address token;
        bytes32 root;
        uint256 totalAmount;
        uint32 recipients; // list size, for display only: the contract cannot check it
        uint40 startTime;
        uint40 endTime;
        address creator;
        string cid; // IPFS CID of the list JSON (docs/18 §4.2)
    }

    enum Status {
        Scheduled, // before startTime; the creator may cancel
        Active, // claims open
        Ended, // endTime reached; the creator may sweep
        Cancelled
    }

    /// The factory that deployed this implementation (and so every clone of it).
    address public immutable FACTORY;
    /// This implementation's own address: its functions refuse to run anywhere but in a clone.
    address private immutable _SELF;

    mapping(uint256 wordIndex => uint256 bits) private _claimedBitMap;
    /// Σ amounts claimed so far.
    uint256 public claimedAmount;
    bool public cancelled;

    event Claimed(uint256 indexed index, address indexed account, address to, uint256 amount, address sender);
    event Cancelled(uint256 refunded);
    event Swept(uint256 amount, address caller);

    error NotAClone();
    error ZeroAddress();
    error NotCreator(address caller);
    error CampaignCancelled();
    error NotStarted(uint40 startTime);
    error ClaimWindowClosed(uint40 endTime);
    error AlreadyStarted(uint40 startTime);
    error NotEnded(uint40 endTime);
    error AlreadyClaimed(uint256 index);
    error InvalidProof();
    error ExceedsTotal(uint256 claimed, uint256 totalAmount);

    constructor() {
        FACTORY = msg.sender;
        _SELF = address(this);
    }

    // ───────────────────────────── Claims ─────────────────────────────

    /// @notice Claim `amount` for `account`. Anyone may send it (a sponsor can pay the gas); the tokens always go
    ///         to `account`.
    function claim(uint256 index, address account, uint256 amount, bytes32[] calldata proof) external nonReentrant {
        _claim(index, account, account, amount, proof);
    }

    /// @notice The listed account itself claims and has the tokens sent to `to` (another wallet, a Safe…).
    function claimTo(uint256 index, uint256 amount, bytes32[] calldata proof, address to) external nonReentrant {
        if (to == address(0)) revert ZeroAddress();
        _claim(index, msg.sender, to, amount, proof);
    }

    function _claim(uint256 index, address account, address to, uint256 amount, bytes32[] calldata proof) private {
        Params memory p = params();
        if (cancelled) revert CampaignCancelled();
        if (block.timestamp < p.startTime) revert NotStarted(p.startTime);
        if (block.timestamp >= p.endTime) revert ClaimWindowClosed(p.endTime);
        if (isClaimed(index)) revert AlreadyClaimed(index);
        bytes32 leaf = keccak256(bytes.concat(keccak256(abi.encode(index, account, amount))));
        if (!MerkleProof.verifyCalldata(proof, p.root, leaf)) revert InvalidProof();

        // `totalAmount` is a hard cap (AD-B): a list that adds up to more than was deposited cannot drain tokens
        // that reached the campaign some other way.
        uint256 newClaimed = claimedAmount + amount;
        if (newClaimed > p.totalAmount) revert ExceedsTotal(newClaimed, p.totalAmount);

        // Effects before the transfer (checks-effects-interactions).
        _claimedBitMap[index >> 8] |= 1 << (index & 0xff);
        claimedAmount = newClaimed;
        emit Claimed(index, account, to, amount, msg.sender);
        IERC20(p.token).safeTransfer(to, amount);
    }

    // ───────────────────────────── Creator ─────────────────────────────

    /// @notice Before `startTime` only: end the campaign and return everything it holds to the creator. The
    ///         creation fee is not refunded.
    function cancel() external nonReentrant {
        Params memory p = params();
        if (msg.sender != p.creator) revert NotCreator(msg.sender);
        if (cancelled) revert CampaignCancelled();
        if (block.timestamp >= p.startTime) revert AlreadyStarted(p.startTime);
        cancelled = true;
        uint256 bal = IERC20(p.token).balanceOf(address(this));
        emit Cancelled(bal);
        if (bal != 0) IERC20(p.token).safeTransfer(p.creator, bal);
    }

    /// @notice After `endTime` (or after a cancel): send whatever the campaign still holds of its token, stray
    ///         transfers included, to the creator. Anyone may trigger it; the tokens only ever go to the creator,
    ///         so a creator contract that cannot make this call is not stuck.
    function sweep() external nonReentrant {
        Params memory p = params();
        if (!cancelled && block.timestamp < p.endTime) revert NotEnded(p.endTime);
        uint256 bal = IERC20(p.token).balanceOf(address(this));
        emit Swept(bal, msg.sender);
        if (bal != 0) IERC20(p.token).safeTransfer(p.creator, bal);
    }

    // ───────────────────────────── Views ─────────────────────────────

    /// @notice The campaign's fixed parameters (immutable clone arguments).
    function params() public view returns (Params memory p) {
        if (address(this) == _SELF) revert NotAClone();
        return abi.decode(Clones.fetchCloneArgs(address(this)), (Params));
    }

    function isClaimed(uint256 index) public view returns (bool) {
        return _claimedBitMap[index >> 8] & (1 << (index & 0xff)) != 0;
    }

    function status() external view returns (Status) {
        Params memory p = params();
        if (cancelled) return Status.Cancelled;
        if (block.timestamp < p.startTime) return Status.Scheduled;
        if (block.timestamp < p.endTime) return Status.Active;
        return Status.Ended;
    }
}
