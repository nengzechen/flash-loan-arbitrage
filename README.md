# Flash Loan Arbitrage Protocol

An Aave-inspired flash loan protocol combined with a cross-DEX arbitrage executor. Demonstrates zero-capital arbitrage — the core primitive behind MEV bots and professional DeFi trading.

## Architecture

```
FlashLoanPool <-- liquidity providers (earn 0.09% fee per loan)
     |
ArbitrageExecutor.executeArbitrage()
     |
[atomic tx]
  borrow TKA -> buy TKB on DEX A -> sell TKB on DEX B -> repay TKA + fee -> keep profit
```

## Contracts

| Contract | Description |
|---|---|
| `FlashLoanPool` | Liquidity pool with share-based accounting; issues flash loans for 0.09% fee |
| `ArbitrageExecutor` | Flash loan receiver; executes two-leg cross-DEX arbitrage atomically |
| `MockDEX` | Test-only DEX with configurable prices |
| `MockToken` | Test-only ERC-20 with configurable decimals |

## Quick Start

```bash
npm install
npx hardhat test
npx hardhat run scripts/deploy.js --network hardhat
```

## Off-chain Bot

```bash
PRIVATE_KEY=0x... \
EXECUTOR_ADDRESS=0x... \
POOL_ADDRESS=0x... \
RPC_URL=https://mainnet.infura.io/v3/... \
DEX_PAIRS='[{"baseToken":"0x...","intermediateToken":"0x...","dexA":"0x...","dexB":"0x...","loanAmount":"10000"}]' \
node scripts/bot.js
```

## Key Concepts

- **Flash loan**: Borrow any amount, use it, repay in same transaction -- or the whole tx reverts
- **Share-based accounting**: Providers earn a pro-rata share of all flash loan fees
- **Simulation**: `simulateArbitrage()` is a view function -- scan for opportunities for free
- **Atomicity**: If arbitrage is unprofitable, the entire transaction reverts with no loss
