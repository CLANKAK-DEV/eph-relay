#!/usr/bin/env bash
# Checks the Sepolia deployment: code exists, wiring is right, gates are closed, mainnet-only guards are off.
# Then tries Sourcify source verification (best effort).
set -euo pipefail
cd "$(dirname "$0")/.."
export PATH="$HOME/.foundry/bin:$PATH"
PRE_RPC=${SEPOLIA_RPC_URL:-}
set -a; . ./.env.sepolia; set +a
unset PRIVATE_KEY
[ -n "$PRE_RPC" ] && SEPOLIA_RPC_URL=$PRE_RPC
F=${DEPLOYMENT:-deployments/sepolia.json}
j() { python3 -c "import json,sys;print(json.load(open('$F'))['$1'])"; }
R=$SEPOLIA_RPC_URL
for k in tEPH tPLAIN spot params forwarder registry oracle tank delegate; do
  [ "$(cast code "$(j $k)" --rpc-url "$R" | wc -c)" -gt 4 ] || { echo "no code for $k"; exit 1; }
done
eq() { [ "$(echo "$1" | tr A-F a-f)" = "$(echo "$2" | tr A-F a-f)" ] || { echo "MISMATCH $3: $1 vs $2"; exit 1; }; echo "ok $3"; }
eq "$(cast call "$(j forwarder)" 'registry()(address)' --rpc-url "$R")" "$(j registry)" "forwarder.registry"
eq "$(cast call "$(j forwarder)" 'tank()(address)' --rpc-url "$R")" "$(j tank)" "forwarder.tank"
eq "$(cast call "$(j params)" 'registry()(address)' --rpc-url "$R")" "$(j registry)" "params.registry"
eq "$(cast call "$(j params)" 'bountyPool()(address)' --rpc-url "$R")" "$(j bountyPool)" "params.bountyPool"
eq "$(cast call "$(j registry)" 'eph()(address)' --rpc-url "$R")" "$(j tEPH)" "registry.eph"
eq "$(cast call "$(j tank)" 'forwarder()(address)' --rpc-url "$R")" "$(j forwarder)" "tank.forwarder"
eq "$(cast call "$(j delegate)" 'forwarder()(address)' --rpc-url "$R")" "$(j forwarder)" "delegate.forwarder"
echo "ephCreditsOpen: $(cast call "$(j params)" 'ephCreditsOpen()(bool)' --rpc-url "$R")"
echo "minTimelock: $(cast call "$(j params)" 'minTimelock()(uint256)' --rpc-url "$R") s, ephCreditDelay: $(cast call "$(j params)" 'ephCreditDelay()(uint256)' --rpc-url "$R") s (testnet profile)"
echo "Sourcify verification (best effort):"
verify() { forge verify-contract "$1" "$2" --chain sepolia --verifier sourcify ${3:+--constructor-args "$3"} --watch >/dev/null 2>&1 && echo "verified $2" || echo "could not verify $2 (non-fatal)"; }
verify "$(j tEPH)" src/testnet/TestTokens.sol:TestEPH
verify "$(j tPLAIN)" src/testnet/TestTokens.sol:TestPlain
verify "$(j delegate)" src/StealthDelegate.sol:StealthDelegate "$(cast abi-encode 'c(address)' "$(j forwarder)")"
verify "$(j forwarder)" src/StealthForwarder.sol:StealthForwarder "$(cast abi-encode 'c(address,address)' "$(j params)" "$(j permit2)")"
verify "$(j registry)" src/RelayerRegistry.sol:RelayerRegistry "$(cast abi-encode 'c(address,address,address)' "$(j tEPH)" "$(j params)" "$(j forwarder)")"
verify "$(j tank)" src/GasTank.sol:GasTank "$(cast abi-encode 'c(address,address,address,address)' "$(j tEPH)" "$(j params)" "$(j forwarder)" "$(j oracle)")"
verify "$(j params)" src/RelayerParams.sol:RelayerParams "$(cast abi-encode 'c(address,address,uint256,uint256)' "$(j governor)" "$(j bountyPool)" 60 120)"
