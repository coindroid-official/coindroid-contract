# Coindroid

A self-service ERC-20 token launcher and fully on-chain order-book DEX built on BNB Smart Chain (BSC), also deployed on Base.

Website: <https://coindroid.net> · X: <https://x.com/coindroid_oc> · Telegram: <https://t.me/coindroid_net>

This repository publishes part of the source code of Coindroid's deployed contracts, so that anyone can read it and check it against the contracts on chain:

- the five token templates and the token registry;
- the fee vault;
- the DEX market registry and the order book's price and level libraries;
- the token locker;
- the contracts that hold the tokens of airdrops, staking pools and migrations.

Not in this repository:

- the factories through which Coindroid creates, and charges for, tokens, markets, airdrops, locks, staking pools and migrations;
- the order-book market contracts, which hold and match orders;
- the deployment scripts;
- the tests that set up the whole system.

## Technology Stack

- **Blockchain:** BNB Smart Chain; also Base (both EVM)
- **Smart contracts:** Solidity 0.8.38 (EVM target Cancun), OpenZeppelin Contracts 5.7.0. The token templates also use OpenZeppelin Contracts Upgradeable 5.7.0, only for the initializer-based base contracts that clones need; nothing is upgradeable.
- **Development:** Foundry
- **Frontend** (not in this repository): React and Vite, with wagmi and viem

## Supported Networks

- BNB Smart Chain Mainnet (Chain ID: 56)
- Base Mainnet (Chain ID: 8453)

## Contract Addresses

Version 1.0.0, deployed 2026-11-29. The addresses are the same on both networks. Machine-readable copies: [`deployments/56.json`](deployments/56.json) and [`deployments/8453.json`](deployments/8453.json).

### Source in this repository

| Contract | Address | BNB Smart Chain | Base |
|---|---|---|---|
| CoindroidRegistry | `0x5eA6562fF56B75C9D857F5e2Eef63396b6EC0dfd` | [BscScan](https://bscscan.com/address/0x5eA6562fF56B75C9D857F5e2Eef63396b6EC0dfd#code) | [BaseScan](https://basescan.org/address/0x5eA6562fF56B75C9D857F5e2Eef63396b6EC0dfd#code) |
| FeeVault | `0x3747be7038Da855eA0fBA253E44bc57A00f1A72a` | [BscScan](https://bscscan.com/address/0x3747be7038Da855eA0fBA253E44bc57A00f1A72a#code) | [BaseScan](https://basescan.org/address/0x3747be7038Da855eA0fBA253E44bc57A00f1A72a#code) |
| MarketRegistry (DEX) | `0x5182D8CaEF63a2859Daa1F4Ff1Ac23A6b75b8a52` | [BscScan](https://bscscan.com/address/0x5182D8CaEF63a2859Daa1F4Ff1Ac23A6b75b8a52#code) | [BaseScan](https://basescan.org/address/0x5182D8CaEF63a2859Daa1F4Ff1Ac23A6b75b8a52#code) |
| TokenLocker | `0x6A16817f4a3B1230E9654DF9CeC8Fc063246Ee68` | [BscScan](https://bscscan.com/address/0x6A16817f4a3B1230E9654DF9CeC8Fc063246Ee68#code) | [BaseScan](https://basescan.org/address/0x6A16817f4a3B1230E9654DF9CeC8Fc063246Ee68#code) |
| TokenBasic (template) | `0x44809C1BA5fac6f264E00adA3D420B8A8A47B163` | [BscScan](https://bscscan.com/address/0x44809C1BA5fac6f264E00adA3D420B8A8A47B163#code) | [BaseScan](https://basescan.org/address/0x44809C1BA5fac6f264E00adA3D420B8A8A47B163#code) |
| TokenBasicPermit (template) | `0x8F7BB275D87362eD71a4dbF6DaE3c7E3c972C527` | [BscScan](https://bscscan.com/address/0x8F7BB275D87362eD71a4dbF6DaE3c7E3c972C527#code) | [BaseScan](https://basescan.org/address/0x8F7BB275D87362eD71a4dbF6DaE3c7E3c972C527#code) |
| TokenOwned (template) | `0xB6c0CC1D228F26E4C220b8226772C216fb89F677` | [BscScan](https://bscscan.com/address/0xB6c0CC1D228F26E4C220b8226772C216fb89F677#code) | [BaseScan](https://basescan.org/address/0xB6c0CC1D228F26E4C220b8226772C216fb89F677#code) |
| TokenOwnedPermit (template) | `0x0b12f011Edb459D6B3691e0caFEb0e3106b9bfA9` | [BscScan](https://bscscan.com/address/0x0b12f011Edb459D6B3691e0caFEb0e3106b9bfA9#code) | [BaseScan](https://basescan.org/address/0x0b12f011Edb459D6B3691e0caFEb0e3106b9bfA9#code) |
| TokenVotes (template) | `0x9b9753b2f7F3F791E5dFaA3E49b0289e292A0a75` | [BscScan](https://bscscan.com/address/0x9b9753b2f7F3F791E5dFaA3E49b0289e292A0a75#code) | [BaseScan](https://basescan.org/address/0x9b9753b2f7F3F791E5dFaA3E49b0289e292A0a75#code) |
| MerkleAirdrop (implementation) | `0x89e890C21e4efF9900345304f00d14E35b8D2e10` | [BscScan](https://bscscan.com/address/0x89e890C21e4efF9900345304f00d14E35b8D2e10#code) | [BaseScan](https://basescan.org/address/0x89e890C21e4efF9900345304f00d14E35b8D2e10#code) |
| StakingPool (implementation) | `0x842DbeA30b9caA1464957B4e29Ca5d7E1bC8670A` | [BscScan](https://bscscan.com/address/0x842DbeA30b9caA1464957B4e29Ca5d7E1bC8670A#code) | [BaseScan](https://basescan.org/address/0x842DbeA30b9caA1464957B4e29Ca5d7E1bC8670A#code) |
| MigrationPool (implementation) | `0xfA2aEA8a4C5bbC44176ddF57156ce430c0934004` | [BscScan](https://bscscan.com/address/0xfA2aEA8a4C5bbC44176ddF57156ce430c0934004#code) | [BaseScan](https://basescan.org/address/0xfA2aEA8a4C5bbC44176ddF57156ce430c0934004#code) |

### Other Coindroid contracts (source not in this repository)

| Contract | Address | BNB Smart Chain | Base |
|---|---|---|---|
| LaunchFactory | `0x88468a50F5E3651DaF338D07ADCbF4098e8770f5` | [BscScan](https://bscscan.com/address/0x88468a50F5E3651DaF338D07ADCbF4098e8770f5) | [BaseScan](https://basescan.org/address/0x88468a50F5E3651DaF338D07ADCbF4098e8770f5) |
| MarketFactory (DEX) | `0xA1e7c2b88f2D61a233CA0cEC7AE3Bf414363cd10` | [BscScan](https://bscscan.com/address/0xA1e7c2b88f2D61a233CA0cEC7AE3Bf414363cd10) | [BaseScan](https://basescan.org/address/0xA1e7c2b88f2D61a233CA0cEC7AE3Bf414363cd10) |
| AirdropFactory | `0x58e8813Fa497f25b87b21e004530926DCD1f5cE4` | [BscScan](https://bscscan.com/address/0x58e8813Fa497f25b87b21e004530926DCD1f5cE4) | [BaseScan](https://basescan.org/address/0x58e8813Fa497f25b87b21e004530926DCD1f5cE4) |
| LockFactory | `0x3c1F1d547D5bb3C07a663dfCd7a2360Fd143667e` | [BscScan](https://bscscan.com/address/0x3c1F1d547D5bb3C07a663dfCd7a2360Fd143667e) | [BaseScan](https://basescan.org/address/0x3c1F1d547D5bb3C07a663dfCd7a2360Fd143667e) |
| StakingFactory | `0x5D5863FA2915B9de675Ff05941a0246da6fa6753` | [BscScan](https://bscscan.com/address/0x5D5863FA2915B9de675Ff05941a0246da6fa6753) | [BaseScan](https://basescan.org/address/0x5D5863FA2915B9de675Ff05941a0246da6fa6753) |
| MigrationFactory | `0x11f127f877986E0E2c856C5Fd2ec9B16dEe5ea97` | [BscScan](https://bscscan.com/address/0x11f127f877986E0E2c856C5Fd2ec9B16dEe5ea97) | [BaseScan](https://basescan.org/address/0x11f127f877986E0E2c856C5Fd2ec9B16dEe5ea97) |

The registry, the fee vault, the market registry, the token locker and the six factories are owned by a 2-of-3 Safe multisig, `0x6EB664614595745127842aeD2c80a3f155AA43E9`, on both networks. The templates and the three implementations have no owner: each launched token is a minimal clone (EIP-1167) of a template, and each airdrop, staking pool and migration is a clone of its implementation, with its parameters fixed at creation.

## Features

- **Launch from your own wallet.** One transaction launches a standard ERC-20 for a fixed fee paid in the native coin or a stablecoin (BNB, USDT or USDC on BNB Smart Chain; ETH or USDC on Base). An EIP-2612 permit can replace the separate approval.
- **Fixed templates, nothing to upgrade.** Every token is an EIP-1167 minimal clone of one of five templates; there is no proxy admin and no upgrade path.
- **No operator power over tokens.** Coindroid cannot mint, pause or change a launched token. The issuer decides at launch whether the token keeps a mint right (never above a fixed cap) or a pause right, and can give every privilege up for good with `renounceOwnership()`.
- **On-chain registry.** `CoindroidRegistry` is a permanent, append-only record of every token launched through Coindroid, readable page by page without an indexer.
- **Order-book DEX, no AMM.** Anyone can open a market for a token against a whitelisted quote token (WBNB, USDT or USDC on BNB Smart Chain). Each market is its own fully on-chain limit order book, and the orders at each price are filled first in, first out.
- **Locks and vesting.** `TokenLocker` holds every lock; each lock is an ERC-721 position whose holder withdraws what has unlocked, on a release schedule fixed at creation. Coindroid cannot move or change an existing lock.
- **Airdrops, staking pools and migrations.** Each campaign is its own contract, funded in full at creation. While a campaign runs, not even its creator can take the deposited tokens out, and Coindroid has no function in these contracts at all.
- **Fees held in one vault.** `FeeVault` holds every fee with per-recipient accounting; anyone may trigger a payout, and funds only ever go to the recipient.
- **Timelocked changes.** The setup phase is sealed on both networks: authorizing a new service contract now takes a 48-hour timelock, while revoking one is immediate.

## Checking the Source

Requires [Foundry](https://getfoundry.sh) and Node.js.

```sh
npm install
forge build
forge test
```

The compiler settings in [`foundry.toml`](foundry.toml) are the ones the deployed contracts were built and verified with. Every contract in the first table above compiles to the runtime bytecode deployed at its address: byte for byte for the registry, the fee vault, the market registry, the token locker and the five templates, and, for the three implementations, except for their two immutable values (the factory that deployed them and their own address). Compare `deployedBytecode` in `out/<Name>.sol/<Name>.json` with `cast code <address> --rpc-url bsc`. The tests here cover the order book's price and bitmap libraries.

`foundry.toml` also names public RPC endpoints, for example `cast call 0x5eA6562fF56B75C9D857F5e2Eef63396b6EC0dfd "totalTokens()(uint256)" --rpc-url bsc`.

## License

No license is granted (`UNLICENSED`). This code is published only so that anyone can read it and check it against the deployed contracts. Copying, modifying, deploying or distributing it, in whole or in part, is not permitted. GitHub's Terms of Service let GitHub users view and fork this repository on GitHub; no other right is granted.
