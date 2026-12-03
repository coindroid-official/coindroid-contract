// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.38;

import {Ownable, Ownable2Step} from "@openzeppelin/contracts/access/Ownable2Step.sol";
import {EnumerableSet} from "@openzeppelin/contracts/utils/structs/EnumerableSet.sol";
import {CoindroidConstants as C} from "./libraries/CoindroidConstants.sol";

/// @title ServiceAuthority
/// @notice Owner-managed allow-list of "service" contracts (e.g. LaunchFactory) with a
///         two-phase lifecycle:
///
///         1. Setup phase (right after deployment): the owner may authorize services directly.
///            Nothing can be registered/credited yet, so nothing of value exists.
///         2. Sealed (one-way): authorizing a new service takes `TIMELOCK_DELAY` (48h) via
///            propose → execute (anyone may execute once due) and can be cancelled meanwhile.
///            Revocation is always immediate.
///
///         Service-only entry points refuse to run until the setup phase is sealed, so a
///         deployment that forgot to seal fails loudly instead of running without a timelock.
abstract contract ServiceAuthority is Ownable2Step {
    using EnumerableSet for EnumerableSet.AddressSet;

    uint256 public constant PROPOSAL_WINDOW = C.PROPOSAL_WINDOW;

    mapping(address service => bool) public isService;
    mapping(address service => uint64 eta) public pendingServiceEta;
    bool public setupSealed;
    EnumerableSet.AddressSet private _services;
    EnumerableSet.AddressSet private _pendingServices;

    event ServiceAuthorized(address indexed service);
    event ServiceProposed(address indexed service, uint64 eta);
    event ServiceProposalCancelled(address indexed service);
    event ServiceRevoked(address indexed service);
    event SetupSealed();

    error NotService(address caller);
    error SetupAlreadySealed();
    error SetupNotSealed();
    error ZeroAddress();
    error AlreadyService(address service);
    error ServiceProposalExists(address service);
    error NoServiceProposal(address service);
    error TimelockNotElapsed(uint64 eta);
    error ServiceProposalStale(address service);
    error NotAContract(address service);

    modifier onlyService() {
        if (!setupSealed) revert SetupNotSealed();
        if (!isService[msg.sender]) revert NotService(msg.sender);
        _;
    }

    constructor(address initialOwner) Ownable(initialOwner) {}

    /// @notice Setup phase only: authorize a service without timelock.
    function authorizeServiceDuringSetup(address service) external onlyOwner {
        if (setupSealed) revert SetupAlreadySealed();
        // A pending proposal would let anyone re-authorize the service right after a revoke.
        if (pendingServiceEta[service] != 0) revert ServiceProposalExists(service);
        _authorize(service);
    }

    /// @notice End the setup phase forever. From now on new services need the timelock.
    function sealSetup() external onlyOwner {
        if (setupSealed) revert SetupAlreadySealed();
        setupSealed = true;
        emit SetupSealed();
    }

    function proposeService(address service) external onlyOwner {
        _checkNewService(service);
        if (pendingServiceEta[service] != 0) revert ServiceProposalExists(service);
        uint64 eta = uint64(block.timestamp + C.TIMELOCK_DELAY);
        pendingServiceEta[service] = eta;
        // The mapping next to it was just checked, so this always changes the set.
        // slither-disable-next-line unused-return
        _pendingServices.add(service);
        emit ServiceProposed(service, eta);
    }

    /// @notice Anyone may execute a due proposal, for `PROPOSAL_WINDOW` from its due time.
    function executeService(address service) external {
        uint64 eta = pendingServiceEta[service];
        // `eta == 0` is the "no proposal" sentinel, not a balance comparison.
        // slither-disable-next-line incorrect-equality
        if (eta == 0) revert NoServiceProposal(service);
        if (block.timestamp < eta) revert TimelockNotElapsed(eta);
        if (block.timestamp > eta + PROPOSAL_WINDOW) revert ServiceProposalStale(service);
        _dropProposal(service);
        _authorize(service);
    }

    function cancelService(address service) external onlyOwner {
        if (pendingServiceEta[service] == 0) revert NoServiceProposal(service);
        _dropProposal(service);
        emit ServiceProposalCancelled(service);
    }

    /// @notice Immediate. Revoking never touches any existing record or balance.
    function revokeService(address service) external onlyOwner {
        if (!isService[service]) revert NotService(service);
        isService[service] = false;
        // The mapping next to it was just checked, so this always changes the set.
        // slither-disable-next-line unused-return
        _services.remove(service);
        emit ServiceRevoked(service);
    }

    /// @notice Every authorized service: anyone can see who may write here without searching events.
    function services() external view returns (address[] memory) {
        return _services.values();
    }

    /// @notice Every service with an open proposal: waiting, due or stale.
    function pendingServices() external view returns (address[] memory) {
        return _pendingServices.values();
    }

    /// @dev Code is required from the start: an address without any could get its code after the 48h review.
    function _checkNewService(address service) private view {
        if (service == address(0)) revert ZeroAddress();
        if (isService[service]) revert AlreadyService(service);
        if (service.code.length == 0) revert NotAContract(service);
    }

    function _dropProposal(address service) private {
        delete pendingServiceEta[service];
        // The mapping next to it was just checked, so this always changes the set.
        // slither-disable-next-line unused-return
        _pendingServices.remove(service);
    }

    function _authorize(address service) private {
        _checkNewService(service);
        isService[service] = true;
        // The mapping next to it was just checked, so this always changes the set.
        // slither-disable-next-line unused-return
        _services.add(service);
        emit ServiceAuthorized(service);
    }
}
