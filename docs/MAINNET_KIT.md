**eph-relay mainnet deploy kit (draft, run by Sirius himself)**

Status: prepared 8.12.2026. Nothing is deployed on mainnet. No transaction was signed or sent for this kit. The dry run and the fork simulation read mainnet and write only to a local anvil. SPEC.md still says mainnet happens only after an independent security review and a separate explicit go from Sirius. The kit is the mechanism, not the go.

**What gets deployed (9 transactions: 7 contract creations, 2 wiring calls)**

RelayerParams, StealthForwarder, RelayerRegistry, V4SpotSource, SampledTwapOracle, GasTank, StealthDelegate. Dropped compared with Sepolia: the test EPH, the test token without permit and the settable test price source.

| Input | Value | Where it comes from |
|---|---|---|
| $EPH | 0xc1A5D2A623C44408553Fe720570530e1710b9F46 | SPEC section 2, checked on chain by the script (symbol EPH, supply 1,000,000,000) |
| Permit2 | 0x000000000022D473030F116dDEE9F6B43aC78BA3 | canonical, script checks code exists |
| Uniswap v4 StateView | 0x7fFE42C4a5DEeA5b0feC41C94C136Cf115597227 | read-only check on 8.12.2026: getSlot0 answers |
| EPH v4 pool id | 0x5a481d3f91304b0e5b1813983178e65806cbf54832eeba60f13c1d28f019d243 | the pool id eph.money already uses; getSlot0 returns a live price, spot about 84.7e9 wei per EPH on 8.12.2026 |
| Timelock, EPH credit delay | 2 days, 30 days | the minimum the RelayerParams constructor accepts on chain id 1 |
| Oracle | poke every 60 s, window 30 min, stale after 2 h, step clamp 10% | SPEC section 6 |
| GOVERNOR, BOUNTY_POOL | none, required env | Sirius decides, see below |

Everything starts closed: relayer admission closed (only admitted relayers may register), ETH credits not live, EPH credits closed for at least 30 days after ETH credits go live. The script aborts when any of this is not true after deploy.

**Run order (all scripts in script/mainnet/, none of the first two needs a key)**

```
cp script/mainnet/env.example .env.mainnet-kit      # fill in three public addresses, the file is gitignored
./script/mainnet/10-dry-run.sh      # forge script without --broadcast against live mainnet, prints gas and ETH cost
./script/mainnet/20-fork-sim.sh     # local anvil fork, real EPH, real Permit2, real v4 pool, full smoke test
./script/mainnet/30-print-broadcast.sh   # prints the broadcast command, runs nothing
```

Then the one broadcast, from your Mac, with a fresh keystore (create it first: `cast wallet import relay-deployer --interactive`, paste a NEW key, then `cast wallet address --account relay-deployer` gives DEPLOYER_ADDRESS):

```
GOVERNOR=0x... BOUNTY_POOL=0x... \
forge script script/DeployMainnet.s.sol:DeployMainnet \
  --rpc-url https://ethereum-rpc.publicnode.com \
  --account relay-deployer --sender $DEPLOYER_ADDRESS \
  --broadcast --slow
```

After it: `./script/mainnet/40-post-deploy-check.sh` (read only), `./script/mainnet/50-etherscan-verify.sh` (needs ETHERSCAN_API_KEY, no signing), commit deployments/mainnet.json.

Never use treasury, eph_treasury, eph_deployer, canary, aga-deployer or pq-measure with this kit. The deploy script never reads a key from the environment or a file: signing happens only through the keystore you name on the command line.

**Dry run and fork results (8.12.2026)**

- Dry run: 9 transactions, forge gas limits sum to 11.8M, expected real use about 9.1M gas.
- Fork deployment: 9 transactions, 9,078,957 gas used.
- Cost at today's 0.40 gwei: about 0.0036 ETH. At 5 gwei: about 0.045 ETH. At 20 gwei: about 0.18 ETH.
- Caveat: this is today's mainnet gas schedule. Sepolia already charges about 6 times more for contract creation (the same contracts cost 6x there). If mainnet adopts that schedule before you deploy, multiply by 6 and redo the dry run.
- The fork smoke test passed against the real EPH: both relayers bonded 1,000,000 EPH, EIP-2612 permit withdrawal, EIP-7702 withdrawal with WETH, sponsored withdrawals paid with ETH credits and EPH credits (oracle history from the real v4 pool, 30 day gate jumped with anvil), automatic slash and governance slash into the bounty pool. EPH and WETH balances are set with anvil storage writes, which exist only on the local fork. The fork runs Prague rules, so its per-step gas numbers are not a mainnet promise.

**After the deploy (separate governor transactions, each waits the 2 day timelock)**

The governor queues, anyone executes after the delay. Kinds: SET_PARAM 0, ADMIT 1, EJECT 2, SET_GOVERNOR 3, SET_BOUNTY_POOL 4, GO_LIVE_ETH 5, SET_EPH_CREDITS 6. Example, admit the first relayer (the governor signs this one, not relay-deployer):

```
cast send $PARAMS 'queue(uint8,uint8,address,uint256,bytes32)' 1 0 $RELAYER 1 0x0000000000000000000000000000000000000000000000000000000000000000 --account <governor keystore> --rpc-url ...
cast send $PARAMS 'execute(bytes32)' <id from the Queued event> --account <any> --rpc-url ...
```

Suggested order, every step needs your separate yes: ADMIT the relayers, lower EPH_CREDIT_CAP_PER_DAY if you want a tighter cap, GO_LIVE_ETH (starts ETH credits and the 30 day EPH clock), much later SET_EPH_CREDITS.

**Open decisions only Sirius can make. The kit guesses none of them.**

1. GOVERNOR address. It queues every change: relayer admission and ejection, slashes, parameters inside the hard bounds, a new governor, the bounty pool, ETH credit go-live and the EPH credit switch. A single hot EOA is the weakest choice. SPEC open item 2 asks which multisig and which signers.
2. BOUNTY_POOL address, who controls it and what it may be spent on. SPEC open item 1 says counsel should look at this, because slashed EPH are paid there. Not the registry, not the governor if you want the two roles separate (the script only refuses equal addresses).
3. Price oracle. The kit uses the sampled TWAP over the real v4 pool, as designed. The pool is thin (SPEC: about $9.5k volume per day on 7.12; liquidity unit 1.17e23). The GasTank takes the oracle address as an immutable, so changing the oracle later means redeploying the tank. Options: ship this oracle; ship it and keep EPH credits closed until liquidity grows; or deploy everything except the tank and oracle and add them later (needs a code change to unwire, not in the kit).
4. Oracle numbers: 60 s poke interval, 30 min window, 2 h staleness, 10% clamp. They come from SPEC section 6 but are immutable once deployed.
5. Caps. Code defaults: EPH credit purchases at most 1 ETH of credits per day across everyone (bounds 0 to 100 ETH), haircut 30%, MIN_BOND 1,000,000 EPH, MAX_FEE 3%, liveness slash 2%. The contracts have no per-address limit and no cap on ETH deposits to the tank. If you want per-address limits that is a code change, not a parameter. Lowering the daily cap is a timelocked SET_PARAM after deploy.
6. Funding. The deployer needs gas ETH (suggest 0.02 ETH at today's price, 0.1 ETH if gas is above 5 gwei or Sepolia pricing arrives). Each relayer needs 1,000,000 EPH for its bond plus gas ETH. Who supplies ephemeral's own relayer bond is your decision; this kit moves no EPH.
7. Which relayers to ADMIT first and from which addresses. Admission is closed at launch.
8. Timing: when to GO_LIVE_ETH, since it starts the 30 day clock for EPH credits.
9. Review gate. SPEC says no mainnet before an independent security review and your separate go. The 129 forge tests, the invariant tests, the Sepolia run and this fork run are not a review.
10. Legal: SPEC open item 3 (relayer and tank classification in Estonia and the EU) is not closed.
11. Privacy Pools sinks (SPEC section 4a, open item 0) are not part of this deploy.
12. Etherscan source verification needs your ETHERSCAN_API_KEY on your Mac (the one on the box is not copied into the kit).
