#!/usr/bin/env bash
# Prints the testnet deployer address and its Sepolia balance. Exit 0 only when it can pay for the deploy and smoke test.
set -euo pipefail
cd "$(dirname "$0")/.."
export PATH="$HOME/.foundry/bin:$PATH"
set -a; . ./.env.sepolia; set +a
unset PRIVATE_KEY
BAL=$(cast balance "$DEPLOYER_ADDRESS" --rpc-url "$SEPOLIA_RPC_URL")
NEED=100000000000000000   # 0.1 ETH recommended
MIN=60000000000000000     # 0.06 ETH minimum for the smoke test
echo "address $DEPLOYER_ADDRESS"
echo "balance $(cast from-wei "$BAL") ETH (wei $BAL)"
if [ "$BAL" -ge "$MIN" ]; then echo "funded"; else echo "NOT funded: send about 0.1 Sepolia ETH to the address above"; exit 1; fi
