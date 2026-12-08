#!/usr/bin/env bash
# One command, Sepolia only: check funding, deploy, check wiring, run the smoke test.
# Refuses to broadcast when the deployer is not funded. Never prints the key.
set -euo pipefail
cd "$(dirname "$0")/.."
export PATH="$HOME/.foundry/bin:$PATH"
./script/check-funded.sh
set -a; . ./.env.sepolia; set +a
[ "$(cast chain-id --rpc-url "$SEPOLIA_RPC_URL")" = "11155111" ] || { echo "not Sepolia"; exit 1; }
if [ -f deployments/sepolia.json ]; then
  echo "deployments/sepolia.json already exists: skipping deploy (delete it only if you want a fresh deployment)"
else
  forge script script/DeploySepolia.s.sol --rpc-url "$SEPOLIA_RPC_URL" --broadcast
fi
./script/verify-sepolia.sh
( cd client && npx tsx scripts/smoke-sepolia.ts )
