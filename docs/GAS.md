**Gas table**

Measured by `client/scripts/e2e-anvil.ts` on a local anvil with Prague rules (EIP-7702 on), from real
transaction receipts. Each recipient is a fresh address. Glamsterdam repricing (Hoodi on 15.12) is not
modelled here: anvil does not implement it yet, and first transfers to fresh addresses will cost more after it.

| Step | Gas used | Note |
|---|---:|---|
| deploy StealthForwarder | 1,528,175 | one time |
| deploy RelayerRegistry | 2,280,886 | one time |
| deploy GasTank | 1,423,771 | one time |
| deploy RelayerParams | 1,252,979 | one time |
| deploy StealthDelegate | 251,267 | one time |
| deploy SampledTwapOracle | 613,501 | one time |
| RelayerRegistry.register (bond 1,000,000 EPH) | 139,438 | after approve |
| RelayerRegistry.setPolicy | 54,268 |  |
| baseline: main wallet sends gas ETH to stealth (leak H5) | 21,000 | links the two addresses |
| baseline: stealth sends token itself | 44,530 | second tx, same link |
| withdraw: EIP-2612 permit, $EPH, fee to relayer | 137,765 | one tx, stealth holds no ETH |
| withdraw: EIP-7702 first use (type 4 tx + authorization) | 149,416 | token without permit |
| withdraw: EIP-7702 already delegated | 105,028 | second token or payment |
| setup: Permit2 approval by the token holder (one time) | 44,412 | only if not already approved |
| withdraw: Permit2 batch signature transfer | 141,039 |  |
| withdraw: sponsored by ETH credits, 7702 first use | 183,314 | user pays 0; tank paid relayer for 168362 gas |
| SampledTwapOracle.poke | 65,752 | keeper, once per minute or less |
| GasTank.buyWithEph (TWAP read, rate locked) | 217,392 |  |
| withdraw: sponsored by EPH credits, 7702 first use | 188,631 | relayer paid in EPH at locked rate |
| withdraw: sponsored by ETH credits, already delegated | 143,727 | tank paid relayer for 170862 gas |
| GasTank.claim (relayer, ETH + EPH) | 48,567 |  |
| watcher executes the late withdrawal itself | 126,904 | earns the fee |
| RelayerRegistry.slashLate | 145,737 | 2% of MIN_BOND, 10% to the prover, rest burned |
| RelayerRegistry.addBond (top up after a slash) | 48,610 |  |
| RelayerRegistry.challenge (posts request on-chain) | 103,653 | from an unlinked address |
| relayer answers the challenge in time | 109,828 | no slash |

**Sponsored metering check**

The tank pays the relayer for (metered execution gas + 16 gas per calldata byte + SPONSOR_OVERHEAD_GAS) at the
transaction gas price, capped by the voucher. Positive means the relayer is paid a little more than it spent.

| Case | Gas used | Gas paid by tank | Difference |
|---|---:|---:|---:|
| ETH credits, 7702 first use | 183,314 | 168,362 | -14,952 |
| ETH credits, already delegated | 143,727 | 170,862 | 27,135 |

Generated 07/12/2026, 21:41:37 (Bratislava time).
