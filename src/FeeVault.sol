// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.38;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {ServiceAuthority} from "./ServiceAuthority.sol";
import {IFeeVault} from "./interfaces/IFeeVault.sol";
import {CoindroidConstants as C} from "./libraries/CoindroidConstants.sol";

/// @title FeeVault
/// @notice Holds every fee collected by Coindroid services and keeps per-recipient accounting.
///         Funds leave the vault only through `withdraw`, only to the recipient they are owed to.
///         There is no admin withdrawal, sweep, or upgrade path (INV-D, INV-E).
contract FeeVault is ServiceAuthority, ReentrancyGuard, IFeeVault {
    using SafeERC20 for IERC20;

    string public constant VERSION = C.VERSION;
    address public constant NATIVE = address(0);

    mapping(address recipient => mapping(address token => uint256)) private _owed;
    /// @notice Σ owed per token (what the vault must always be able to pay out).
    mapping(address token => uint256) public totalOwed;
    mapping(address token => uint256) public totalCredited;
    mapping(address token => uint256) public totalWithdrawn;

    error LengthMismatch();
    error EmptyCredit();
    error ZeroRecipient();
    error NativeValueMismatch(uint256 expected, uint256 received);
    error InsufficientBacking(address token, uint256 balance, uint256 owed);
    error NothingOwed(address recipient, address token);
    error NativeTransferFailed(address recipient);

    constructor(address initialOwner) ServiceAuthority(initialOwner) {}

    /// @inheritdoc IFeeVault
    /// @dev The calling service must have moved the funds into the vault (ERC-20) or attach them
    ///      as msg.value (native) in the same call. The backing check guarantees the vault can
    ///      always pay every recipient.
    function credit(address token, address[] calldata to, uint256[] calldata amounts)
        external
        payable
        onlyService
        nonReentrant
    {
        uint256 n = to.length;
        if (n == 0) revert EmptyCredit();
        if (n != amounts.length) revert LengthMismatch();
        uint256 sum = 0;
        for (uint256 i; i < n; ++i) {
            address r = to[i];
            if (r == address(0)) revert ZeroRecipient();
            uint256 a = amounts[i];
            sum += a;
            _owed[r][token] += a;
            emit Credited(msg.sender, token, r, a);
        }
        if (token == NATIVE) {
            if (msg.value != sum) revert NativeValueMismatch(sum, msg.value);
        } else if (msg.value != 0) {
            revert NativeValueMismatch(0, msg.value);
        }
        uint256 newOwed = totalOwed[token] + sum;
        totalOwed[token] = newOwed;
        totalCredited[token] += sum;
        uint256 bal = _balanceOf(token);
        if (bal < newOwed) revert InsufficientBacking(token, bal, newOwed);
    }

    /// @inheritdoc IFeeVault
    function owed(address recipient, address token) external view returns (uint256) {
        return _owed[recipient][token];
    }

    /// @inheritdoc IFeeVault
    /// @notice Anyone may trigger; funds only ever go to `recipient`. A recipient that cannot
    ///         receive only blocks its own withdrawal, never anyone else's.
    function withdraw(address recipient, address token) external nonReentrant {
        uint256 amount = _owed[recipient][token];
        if (amount == 0) revert NothingOwed(recipient, token);
        _owed[recipient][token] = 0;
        totalOwed[token] -= amount;
        totalWithdrawn[token] += amount;
        emit Withdrawn(recipient, token, amount, msg.sender);
        if (token == NATIVE) {
            // Pays only `recipient`'s own credited balance; anyone may trigger it (see @notice).
            // slither-disable-next-line arbitrary-send-eth
            (bool ok,) = recipient.call{value: amount}("");
            if (!ok) revert NativeTransferFailed(recipient);
        } else {
            IERC20(token).safeTransfer(recipient, amount);
        }
    }

    function _balanceOf(address token) private view returns (uint256) {
        return token == NATIVE ? address(this).balance : IERC20(token).balanceOf(address(this));
    }
}
