#!/usr/bin/env bash
# FORK SIMULATION. Forks mainnet into a local anvil (127.0.0.1:8546), deploys with an unlocked anvil account and runs the
# full smoke test against the real EPH, the real Permit2 and the real Uniswap v4 EPH pool. Only the local fork is written to.
# Needs no key, no keystore and no password. Takes a few minutes.
set -euo pipefail
. "$(dirname "$0")/00-common.sh"
PORT=8546
LOCAL_RPC=http://127.0.0.1:$PORT
anvil --fork-url "$MAINNET_RPC_URL" --port $PORT --host 127.0.0.1 --hardfork prague --silent >/tmp/eph-relay-anvil.log 2>&1 &
ANVIL_PID=$!
trap 'kill $ANVIL_PID 2>/dev/null || true' EXIT
for i in $(seq 1 60); do cast chain-id --rpc-url $LOCAL_RPC >/dev/null 2>&1 && break; sleep 1; done
[ "$(cast chain-id --rpc-url $LOCAL_RPC)" = "1" ] || { echo "fork did not start"; exit 1; }
# Throwaway governor for the fork only (the key lives in this process and is never printed or stored).
newkey() { cast wallet new --json | python3 -c 'import json,sys;d=json.load(sys.stdin);d=d.get("data",d) if isinstance(d,dict) else d;d=d[0] if isinstance(d,list) else d;print(d["'$1'"])'; }
GOVERNOR_PK=$(newkey private_key)
GOVERNOR_ADDR=$(cast wallet address --private-key "$GOVERNOR_PK")
SIM_DEPLOYER=$(cast rpc anvil_nodeInfo --rpc-url $LOCAL_RPC >/dev/null && cast rpc eth_accounts --rpc-url $LOCAL_RPC | python3 -c 'import json,sys;print(json.load(sys.stdin)[0])')
SIM_POOL=$(newkey address)
echo "fork deployer (anvil account) $SIM_DEPLOYER, fork governor $GOVERNOR_ADDR, fork bounty pool $SIM_POOL"
rm -f deployments/mainnet-fork.json
GOVERNOR=$GOVERNOR_ADDR BOUNTY_POOL=$SIM_POOL OUT_FILE=deployments/mainnet-fork.json \
  forge script script/DeployMainnet.s.sol --rpc-url $LOCAL_RPC --broadcast --unlocked --sender "$SIM_DEPLOYER" 2>&1 | rg -v 'lint|│|╰|├|note:|^\s*$' | tail -30
python3 - <<'PY'
import json
d = json.load(open('broadcast/DeployMainnet.s.sol/1/run-latest.json'))
tot = sum(int(r['gasUsed'], 16) for r in d['receipts'])
print(f"fork deployment: {len(d['receipts'])} transactions, {tot:,} gas used in total")
PY
(cd client && GOVERNOR_PK=$GOVERNOR_PK FORK_RPC_URL=$LOCAL_RPC npx tsx scripts/smoke-mainnet-fork.ts)
echo "Fork simulation finished. Only the local anvil fork was written to; it is shut down now."
