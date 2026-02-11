# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Build & Test Commands

```bash
npm run build          # Compile contracts (hardhat compile)
npm test               # Run all tests
npm run clean          # Clean artifacts/cache
npm run node           # Start local Hardhat node
npm run format         # Format all files with Prettier
npm run lint:solidity  # Lint Solidity with solhint + prettier check
npm run deploy         # Deploy via scripts/deploy.ts
```

Run a single test file:
```bash
npx hardhat test tests/TimeToken.test.ts
```

Run a specific test by name:
```bash
npx hardhat test --grep "should transfer tokens"
```

Deploy to LUKSO testnet:
```bash
npx hardhat run scripts/deploy.ts --network luksoTestnet
```

## Architecture

This project implements yacht ownership and time-based token management on **LUKSO Network** using the LSP7 Digital Asset standard. All contracts use the **UUPS upgradeable proxy pattern**.

### Contract Relationships

```
AllowList (shared access control)
    ├── referenced by TimeToken
    └── referenced by YachtOwnership

YachtOwnership (LSP7 capped supply)
    └── referenced by TimeToken (validates ownership at mint time)

TimeToken (LSP7, 1 decimal)
    ├── reads YachtOwnership for owner validation & percentage calculation
    ├── reads AllowList for transfer/operator permissions
    └── maintains parallel yearly balance tracking
```

### Key Design Decisions

- **Yearly balance tracking**: TimeToken maintains `_tokenOwnerYearlyBalances[year][owner]` alongside the base LSP7 balance. The invariant is that the sum of yearly balances for an address must equal its LSP7 base balance. All token movements route through the `_update()` override to maintain this.

- **Year data in transfers**: The `data` parameter in LSP7 transfer calls encodes the target year as `abi.encode(uint256)`. This determines which yearly balance is affected.

- **Token distribution**: Each year has 365 (or 366 for leap years) tokens. Mustaa receives a fixed allocation (281/282), and 84 tokens are split among yacht owners proportionally by ownership percentage (basis points, 10000 = 100%).

- **AllowList gating**: Both TimeToken and YachtOwnership require participants to be in the shared AllowList for transfers, minting, and operator operations. Operators not in the allowlist have their allowances auto-zeroed.

- **V2 contracts** (TimeTokenV2, YachtOwnershipV2) extend the base contracts with additional features (discounts, VIP status) and demonstrate the upgrade path.

### Storage Gaps

All contracts reserve `__gap` arrays for future upgrade compatibility (47 slots in TimeToken, 49 in YachtOwnership).

## Solidity Conventions

- Solidity 0.8.28, optimizer enabled (1000 runs)
- Custom errors (not require strings) for gas efficiency
- Percentages in basis points (10000 = 100%)
- TimeToken uses 1 decimal (not 18), allowing 0.5 token increments
- Prettier: 120-char line width, 4-space indent for Solidity files

## Testing Patterns

Tests are in `tests/` using Hardhat + Chai + ethers v6. Test setup deploys all three contracts (AllowList, YachtOwnership, TimeToken) as UUPS proxies via `@openzeppelin/hardhat-upgrades`. TypeChain-generated types are used throughout.

Year encoding helper used in tests:
```typescript
ethers.AbiCoder.defaultAbiCoder().encode(["uint256"], [year])
```
