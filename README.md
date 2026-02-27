# Decentralized Stablecoin (DSC)

A decentralized, algorithmic stablecoin system pegged to USD, backed by exogenous collateral (WETH and WBTC). Built with Solidity and Foundry.

Inspired by MakerDAO's DAI — but with no governance, no fees, and only WETH/WBTC as collateral.

---

## What is this?

DSC is a stablecoin where 1 DSC = $1 USD at all times. To mint DSC, users must deposit crypto collateral worth more than the DSC they want to mint. The system is always overcollateralized — meaning the total value of all collateral always exceeds the total supply of DSC.

**Core properties:**

- Exogenous collateral (WETH, WBTC)
- Algorithmic minting and burning
- USD pegged
- 200% overcollateralization required
- Liquidation mechanism to protect the protocol

---

## How it works

**Minting DSC:**

1. You own ETH or BTC
2. You deposit WETH or WBTC as collateral
3. The protocol lets you mint up to 50% of your collateral value in DSC
4. Example: deposit $200,000 of WETH → mint up to $100,000 DSC

**Getting your collateral back:**

1. Burn (return) your DSC
2. Redeem your collateral

**Liquidation:**
If your collateral value drops and your health factor falls below 1, anyone can liquidate you. They repay your DSC debt and receive your collateral plus a 10% bonus.

---

## Health Factor

The health factor determines if a position is safe:

```
adjustedCollateral = collateralValueUSD * 50 / 100
healthFactor = adjustedCollateral / dscMinted
```

- Health factor >= 1 → safe
- Health factor < 1 → liquidatable

---

## Project Structure

```
src/
├── DSCEngine.sol              # Core protocol logic
├── DecentralizedStableCoin.sol # ERC20 stablecoin token

script/
├── DeployDsc.s.sol            # Deployment script
├── HelperConfig.s.sol         # Network configuration

test/
├── unit/
│   └── DscEngineTest.t.sol    # Unit tests
├── Fuzz/
│   ├── Invariants.t.sol       # Invariant tests
│   └── Handler.t.sol          # Fuzz handler
├── mocks/
│   └── MockV3Aggregator.sol   # Chainlink price feed mock
```

---

## Contracts

### `DSCEngine.sol`

The core of the protocol. Handles:

- Depositing and redeeming collateral
- Minting and burning DSC
- Health factor calculations
- Liquidations

### `DecentralizedStableCoin.sol`

ERC20 token representing the stablecoin. Owned and controlled entirely by `DSCEngine`. Users never interact with it directly.

---

## Getting Started

### Prerequisites

- [Foundry](https://getfoundry.sh/)
- Git

### Installation

```bash
git clone <your-repo-url>
cd StableCoins
forge install
```

### Build

```bash
forge build
```

### Run Tests

```bash
# Run all tests
forge test

# Run unit tests only
forge test --match-path test/unit/*

# Run invariant tests only
forge test --match-path test/Fuzz/*

# Run with verbosity
forge test -vvvv
```

### Deploy (Anvil local)

```bash
anvil
forge script script/DeployDsc.s.sol --rpc-url http://localhost:8545 --broadcast
```

### Deploy (Sepolia)

```bash
forge script script/DeployDsc.s.sol --rpc-url $SEPOLIA_RPC_URL --private-key $PRIVATE_KEY --broadcast
```

---

## Testing

### Unit Tests (22 tests)

Covers all core functions:

- Constructor validation
- Price feed calculations
- Deposit collateral
- Mint DSC
- Redeem collateral
- Burn DSC
- Liquidation

### Invariant Tests

Two invariants are tested across 128 runs and 16,384 calls:

**`invariant_protocolMustHaveMoreValueThanTheTotalSupply`**
The total USD value of all deposited collateral must always be greater than or equal to the total DSC supply.

**`invariant_gettersShouldNotRevert`**
All getter/view functions must never revert regardless of protocol state.

The fuzz handler (`Handler.t.sol`) ensures functions are called in valid sequences — depositing before minting, using real depositor addresses for mint calls.

---

## Chainlink Price Feeds

Prices are sourced from Chainlink oracles:

| Network | WETH/USD                                     | WBTC/USD                                     |
| ------- | -------------------------------------------- | -------------------------------------------- |
| Sepolia | `0x694AA1769357215DE4FAC081bf1f309aDC325306` | `0x1b44F3514812d835EB1BDB0acB33d3fA3351Ee43` |
| Anvil   | MockV3Aggregator ($2000 ETH, $1000 BTC)      | MockV3Aggregator                             |

---

## Known Limitations

- If collateral price crashes faster than liquidators can act, the protocol can become undercollateralized
- No governance — protocol parameters are fixed at deployment
- Only WETH and WBTC accepted as collateral
- No interest rates or stability fees

---

## Built With

- [Solidity](https://soliditylang.org/) `^0.8.18`
- [Foundry](https://getfoundry.sh/)
- [OpenZeppelin Contracts](https://github.com/OpenZeppelin/openzeppelin-contracts)
- [Chainlink Price Feeds](https://docs.chain.link/data-feeds)

---

## License

MIT
