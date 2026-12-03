// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.38;

import {ServiceAuthority} from "../ServiceAuthority.sol";
import {CoindroidConstants as C} from "../libraries/CoindroidConstants.sol";

/// @title MarketRegistry
/// @notice Permanent list of DEX markets (docs/16 §5.2, §8, §25). Market factories are services: they register
///         the markets they create; a new factory version is authorized the same way as for the
///         CoindroidRegistry (setup phase, then 48h timelock, D16).
///
///         Each (base, quote) pair has one current market (`marketFor`), the one front ends trade, and a list of
///         every version ever registered for it (`pairMarkets`). The first market registered for a pair becomes
///         current; a later version (opened by a factory, e.g. to fix a bug or a parameter) only joins the list.
///         The owner (Safe) moves the pointer to another registered version of the same pair behind the 48h
///         timelock. The pointer can never be cleared and no record is ever removed: an older version keeps
///         working for cancels and claims, since order books never read this registry (docs/16 §25).
///
///         The owner also sets a display tier per market. The tier is a label for the front end only:
///         order books never read it, so the operator cannot stop anyone from trading (docs/16 §5.2).
///         "Issued by Coindroid" is not a tier: front ends read it from the CoindroidRegistry.
/// @dev    Enumerable on chain (like D19) so the market list needs neither getLogs nor an indexer.
contract MarketRegistry is ServiceAuthority {
    string public constant VERSION = C.VERSION;
    /// A due pointer move must be executed within this window, or proposed again (as for taker fees).
    uint256 public constant MOVE_EXECUTION_WINDOW = C.PROPOSAL_WINDOW;

    enum Tier {
        Unreviewed, // self-listed: shown with a warning, not on the default list
        Official, // listed or approved by the operator
        Flagged // known risk: strong warning, trading still works
    }

    struct MarketRecord {
        address base;
        address quote;
        address service; // factory that created it
        uint64 createdAt;
        Tier tier;
    }

    struct PendingMove {
        address market;
        uint64 eta;
    }

    mapping(address market => MarketRecord) private _markets;
    /// @notice The current market of (base, quote): the one front ends trade. Zero until the pair is listed; never
    ///         zero again afterwards.
    mapping(address base => mapping(address quote => address market)) public marketFor;
    /// @notice A proposed move of `marketFor`, executable by anyone from `eta` for `MOVE_EXECUTION_WINDOW`.
    mapping(address base => mapping(address quote => PendingMove)) public pendingMarketFor;
    mapping(address base => mapping(address quote => address[])) private _pairMarkets;
    address[] private _all;

    event MarketRegistered(address indexed market, address indexed base, address indexed quote, address service);
    event TierSet(address indexed market, Tier tier);
    /// Emitted when a pair gets its first market (`previous` = 0) and on every executed move.
    event CurrentMarketSet(address indexed base, address indexed quote, address indexed market, address previous);
    event CurrentMarketProposed(address indexed base, address indexed quote, address indexed market, uint64 eta);
    event CurrentMarketProposalCancelled(address indexed base, address indexed quote, address indexed market);

    error MarketExists(address market);
    error UnknownMarket(address market);
    error NotAPairMarket(address market);
    error AlreadyCurrent(address market);
    error NoMoveProposal(address base, address quote);
    error MoveProposalStale(address base, address quote);

    constructor(address initialOwner) ServiceAuthority(initialOwner) {}

    /// @notice Record a market a factory just created. The pair's first market becomes current; a later version
    ///         only joins the pair's list. Which callers may open a later version is the factory's rule.
    function register(address market, address base, address quote) external onlyService {
        if (market == address(0) || base == address(0) || quote == address(0)) revert ZeroAddress();
        if (_markets[market].base != address(0)) revert MarketExists(market);
        _markets[market] = MarketRecord({
            base: base, quote: quote, service: msg.sender, createdAt: uint64(block.timestamp), tier: Tier.Unreviewed
        });
        _pairMarkets[base][quote].push(market);
        _all.push(market);
        emit MarketRegistered(market, base, quote, msg.sender);
        if (marketFor[base][quote] == address(0)) {
            marketFor[base][quote] = market;
            emit CurrentMarketSet(base, quote, market, address(0));
        }
    }

    /// @notice Display only (see contract notice). Immediate: it moves no funds and blocks no one.
    function setTier(address market, Tier tier) external onlyOwner {
        if (_markets[market].base == address(0)) revert UnknownMarket(market);
        _markets[market].tier = tier;
        emit TierSet(market, tier);
    }

    // ───────────────────────────── Current market per pair ─────────────────────────────

    /// @notice Propose that front ends trade `market` for (base, quote) from 48h on. `market` must be another
    ///         registered version of that same pair. A new proposal replaces a pending one and restarts the clock.
    function proposeMarketFor(address base, address quote, address market) external onlyOwner {
        MarketRecord storage r = _markets[market];
        if (r.base == address(0) || r.base != base || r.quote != quote) revert NotAPairMarket(market);
        if (marketFor[base][quote] == market) revert AlreadyCurrent(market);
        uint64 eta = uint64(block.timestamp + C.TIMELOCK_DELAY);
        pendingMarketFor[base][quote] = PendingMove(market, eta);
        emit CurrentMarketProposed(base, quote, market, eta);
    }

    /// @notice Anyone may execute a due proposal.
    function executeMarketFor(address base, address quote) external {
        PendingMove memory p = pendingMarketFor[base][quote];
        // `eta == 0` is the "no proposal" sentinel, not a balance comparison.
        // slither-disable-next-line incorrect-equality
        if (p.eta == 0) revert NoMoveProposal(base, quote);
        if (block.timestamp < p.eta) revert TimelockNotElapsed(p.eta);
        // A forgotten proposal must not be executable forever: propose again.
        if (block.timestamp > p.eta + MOVE_EXECUTION_WINDOW) revert MoveProposalStale(base, quote);
        delete pendingMarketFor[base][quote];
        address previous = marketFor[base][quote];
        marketFor[base][quote] = p.market;
        emit CurrentMarketSet(base, quote, p.market, previous);
    }

    function cancelMarketFor(address base, address quote) external onlyOwner {
        address market = pendingMarketFor[base][quote].market;
        if (market == address(0)) revert NoMoveProposal(base, quote);
        delete pendingMarketFor[base][quote];
        emit CurrentMarketProposalCancelled(base, quote, market);
    }

    // ───────────────────────────── Views ─────────────────────────────

    function isMarket(address market) external view returns (bool) {
        return _markets[market].base != address(0);
    }

    function marketInfo(address market) external view returns (MarketRecord memory) {
        return _markets[market];
    }

    /// @notice Every market ever registered for (base, quote), oldest first. Only factories add to it (relisting
    ///         is owner-only in MarketFactory), so it stays short.
    function pairMarkets(address base, address quote) external view returns (address[] memory) {
        return _pairMarkets[base][quote];
    }

    function pairMarketCount(address base, address quote) external view returns (uint256) {
        return _pairMarkets[base][quote].length;
    }

    function totalMarkets() external view returns (uint256) {
        return _all.length;
    }

    function marketAt(uint256 i) external view returns (address) {
        return _all[i];
    }

    /// @notice Markets [start, start + limit), oldest first, with their records.
    function marketsPage(uint256 start, uint256 limit)
        external
        view
        returns (address[] memory markets, MarketRecord[] memory records)
    {
        uint256 len = _all.length;
        if (start >= len) return (new address[](0), new MarketRecord[](0));
        uint256 end = limit > len - start ? len : start + limit;
        markets = new address[](end - start);
        records = new MarketRecord[](end - start);
        for (uint256 i = start; i < end; ++i) {
            markets[i - start] = _all[i];
            records[i - start] = _markets[_all[i]];
        }
    }
}
