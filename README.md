**eph-relay**

Relayer network and gas tank for ephemeral stealth withdrawals. A token-only stealth address can be emptied without gas from a linked wallet (leak H5). First deployed on Ethereum mainnet on 9 Dec 2026 and redeployed as v2 (RELAY-01 fix) on 11 Dec 2026, not live for users yet, no independent security review (see Mainnet deployment below).

- SPEC.md: design, slashing, governance, threat model, roadmap
- INVESTOR_ONEPAGER.md: why the relayer bond is $EPH (CA 0xc1A5D2A623C44408553Fe720570530e1710b9F46)
- docs/GAS.md: gas table from a local anvil run

**Mainnet deployment (v2, 11 Dec 2026, blocks 26608649-26608663; replaces the 9 Dec 2026 v1 deployment)**

v2 deployed on Ethereum mainnet on 11 Dec 2026 from deployer 0x776AC9f9dc302ca31f5bfb174F0B4B811c1683eC. Addresses are in deployments/mainnet.json:

- RelayerParams: 0xA6A91780E87931BE12a1bc714800C9223e71F560
- StealthForwarder: 0x73eae173b01a24A0666c2d184Ac6f2B50D539631
- RelayerRegistry: 0x75925D79Dcbeda7549d8b22655a643ea0c079464
- GasTank: 0x6aBd155D1a2A1c2f366DeeA71019c143c23Ca7A3
- StealthDelegate: 0x17DBffCC2b843e047A9e79fb576f87e9B3563A48
- Oracle (SampledTwapOracle): 0xA6cbE33430E5B81e47c358196e85fc8Fb0316Fe8, spot source 0xB339609000417454f00042DEc2cae7F13005A8f0
- Governor and bounty pool: Safe 0x52411Ff527c9d9F8d7EC84Aa553D287328111C09 (2 of 3)

Launch state: ETH credits are not live yet. The GO_LIVE_ETH proposal queued by the Safe on 9 Dec 2026 belongs to the v1 RelayerParams; v2 RelayerParams has no queued proposal yet (proposalCount 0, checked 11 Dec 2026), so GO_LIVE_ETH has to be queued again on v2 and executed after the timelock. The two initial relayers 0x199734feE040CEB0853246d8f96713A5E93d1990 and 0x4E89F34c8560C5a52B887b373bD0ba5b17fDE128 were admitted at deploy (admitInitial) and are not bonded yet. EPH credits stay closed until at least 30 days after GO_LIVE_ETH executes and a separate timelocked vote opens them. No independent security review has been done; Sirius decided on 9 Dec 2026 to deploy without one (docs/MAINNET_KIT.md). The Privacy Pools sinks (src/sinks/) are not deployed on mainnet.

**Run**

```
forge build
forge test
cd client && npm install
npx tsx --test test/*.test.ts
npx tsx scripts/e2e-anvil.ts
```

forge test runs 169 tests (checked 10 Dec 2026), including 3 invariant properties. 3 more mainnet fork tests are skipped unless MAINNET_FORK_RPC_URL is set. The client tests check signing. The e2e script does a full local run on anvil (Prague rules) and writes docs/GAS.md.

The end-to-end script starts its own anvil and generates fresh keys for every actor. It reads no keystore and touches no public network.

**Layout**

- src/StealthForwarder.sol: signed withdrawals, permit, Permit2 and EIP-7702 pull modes, one withdrawal per transaction
- src/sinks/: PrivacyPoolsSink and CloneSink (vendored from 7702-receive), for withdrawToSink straight into a 0xbow Privacy Pools deposit (SPEC section 4a)
- src/StealthDelegate.sol: EIP-7702 delegation target, pull() for the forwarder only
- src/RelayerRegistry.sol: $EPH bonds, receipts, standing policies, slashing by proof of execution
- src/GasTank.sol: ETH value credits bought with ETH or $EPH, vouchers, relayer payouts
- src/RelayerParams.sol: governed parameters, hard bounds, timelock
- src/oracle/: sampled TWAP and Uniswap v4 spot source
- src/testnet/: Sepolia only test token with permit (tEPH), a token without permit, a settable price source
- script/DeploySepolia.s.sol: Sepolia deploy script (refuses any other chain id)
- script/check-funded.sh, verify-sepolia.sh, run-sepolia.sh: funding check, post-deploy checks, one command run
- client/scripts/smoke-sepolia.ts: post-deploy end-to-end smoke test
- client/: viem wallet helpers and a minimal relayer; client/src/pool.ts builds a withdrawal into a Privacy Pools deposit

**Withdraw into Privacy Pools (fork only)**

```
MAINNET_FORK_RPC_URL=https://ethereum-rpc.publicnode.com forge test --match-contract PrivacyPoolForkTest -vv
```

This forks Ethereum, gives a fresh stealth address 1,000 USDC with deal, and runs withdrawToSink through the real Entrypoint 0x6818809EefCe719E480a7526D76bD3e561526b46 into the USDC pool. It sends nothing to any network.

**Launch rules enforced in code**

- Slashed EPH goes to a bounty pool address that only changes through the timelock. Nothing is burned.
- ETH credits start only after a timelocked go-live. EPH credits can be enabled only 30 days after that (immutable delay), and on chain id 1 the constructor refuses a shorter delay or a timelock under 2 days.
- Every relayer, ephemeral's own included, goes through the same admission and posts the same bond.

**Sepolia**

The testnet-only key lives in `.env.sepolia` (gitignored, mode 600). It is the only key used here. Never reuse it anywhere else, and never put an existing keystore next to it.

```
./script/check-funded.sh
./script/run-sepolia.sh
```

check-funded.sh prints the deployer address and balance. run-sepolia.sh refuses to broadcast until the address holds at least 0.06 Sepolia ETH (0.1 recommended). It then deploys, checks the wiring, tries Sourcify verification and runs the smoke test, which takes about 15 minutes of real time because of the timelock and the EPH credit gate. The report is written to docs/SEPOLIA_SMOKE.md.

License: MIT.

**Mainnet kit**

See docs/MAINNET_KIT.md and script/mainnet/. Deploy script: script/DeployMainnet.s.sol (chain id 1 only). Fork rehearsal: client/scripts/smoke-mainnet-fork.ts.

**Challenge watcher (relayer daemon)**

`client/src/watcher.ts` watches `RelayerRegistry.Challenged` for one relayer and answers every challenge before
its window plus `LATE_GRACE` ends: while the withdrawal is executable it relays it (the honest answer); once it
is not (stealth drained, permit or delegation revoked) it posts `proveUnexecutable`, so the bond cannot be
slashed. Transient RPC errors are retried with capped exponential backoff and jitter, the gas limit is capped
(`MAX_GAS`), and the gas price is capped (`MAX_FEE_GWEI`), with a higher cap only in the last 10 minutes
(`URGENT_MAX_FEE_GWEI`). Run it with `npm run watch` in `client/` (see `client/scripts/watch-challenges.ts`;
chain 1 needs `ALLOW_MAINNET=1`). Tests: `client/test/watcher.test.ts` (state machine) and
`client/test/watcher.anvil.test.ts` (real contracts on a local anvil).

**HTTP relay server**

`client/src/server.ts` (entry `client/scripts/serve.ts`) is a small HTTP front end for the same relayer key as the
watcher. No new dependencies (node:http + viem).

- `GET /health` -> `{ ok, chainId, relayer, contracts, uptimeSec }`
- `GET /status` -> live config (fee floor and caps, rate limit, dry-run flag), relayer balance, counters (accepted, submitted, failed, rejected, rateLimited, dryRun)
- `POST /relay` -> body `{ withdrawal, stealthSig, pull, authorization?, sponsor?, sink? }`, numbers as decimal strings (a `Withdrawal` + `Pull` as in `src/types.ts`). Unknown fields are rejected.
  Checks, in order: rate limit per IP (429), optional Bearer key (401), JSON content-type and body cap (415/413), strict schema (400), deadline, notBefore, exclusive relayer, token allowlist, fee bps cap, duplicate (409), network gas price cap (503), `Relayer.validate` (fee floor vs signed `maxFee`, gas estimate, EIP-8151 signer class), gas cap, then an `eth_call` of the exact transaction (422 on revert). With `RELAY_DRY_RUN=true` it stops there and answers `{ ok, dryRun: true, fee, gas }`. Live, it signs a Receipt and sends one transaction at a time, answering `{ txHash, receipt, receiptSignature }`.

It binds to 127.0.0.1 by default; live mode on another `HOST` requires `RELAY_API_KEY`. Chain 1 needs `ALLOW_MAINNET=1`.
Config: `client/.env.example`. Tests: `client/test/server.test.ts` (stubbed relayer over real HTTP) and `client/test/server.anvil.test.ts` (real contracts on anvil: dry run moves nothing, live relays, bad signature rejected).

Run next to the watcher on the Mac mini, after the v2 contracts are deployed and `FORWARDER`, `REGISTRY`, `TANK`, `PARAMS` point to them:

```
cd client && npm install
set -a; . ./.env; set +a          # RPC_URL, FORWARDER, REGISTRY, TANK, PARAMS, RELAYER_PRIVATE_KEY, ALLOW_MAINNET=1
npm run watch                      # terminal 1: challenge watcher
RELAY_DRY_RUN=true npm run serve   # terminal 2: dry run first; curl localhost:8787/health
RELAY_DRY_RUN=false npm run serve  # go live after a dry-run POST /relay returned ok
```
