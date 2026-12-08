#!/usr/bin/env bash
# Prints the exact mainnet commands. Runs nothing. YOU run them yourself, in this order.
set -euo pipefail
. "$(dirname "$0")/00-common.sh"
need GOVERNOR BOUNTY_POOL
cat <<TXT
Prerequisites (once):
  1. A fresh keystore that nobody else has used:
       cast wallet import relay-deployer --interactive
     (paste a NEW private key, choose a password). Then:  cast wallet address --account relay-deployer
     Put that address in .env.mainnet-kit as DEPLOYER_ADDRESS. Never use treasury, eph_treasury, eph_deployer, canary, aga-deployer or pq-measure.
  2. Send about 0.02 ETH to that address (see the cost table of 10-dry-run.sh; the deploy needs a few thousand dollars-cents of gas, keep a margin).
  3. ./script/mainnet/10-dry-run.sh and ./script/mainnet/20-fork-sim.sh both ended without an error.

The one broadcast command (asks for the keystore password, sends 9 transactions: 7 contract creations and 2 wiring calls):

  GOVERNOR=$GOVERNOR BOUNTY_POOL=$BOUNTY_POOL \\
  forge script script/DeployMainnet.s.sol:DeployMainnet \\
    --rpc-url ${MAINNET_RPC_URL} \\
    --account relay-deployer --sender \$DEPLOYER_ADDRESS \\
    --broadcast --slow

Afterwards:
  ./script/mainnet/40-post-deploy-check.sh     (read only: code, wiring, gates closed)
  ./script/mainnet/50-etherscan-verify.sh      (needs ETHERSCAN_API_KEY; prints and runs forge verify-contract, no signing)
  git add deployments/mainnet.json && git commit   (addresses are public; broadcast/ and cache/ stay ignored)

Nothing else is sent. Credits, relayers and the EPH gate all need separate timelocked governor transactions (docs/MAINNET_KIT.md, section "After the deploy").
TXT
