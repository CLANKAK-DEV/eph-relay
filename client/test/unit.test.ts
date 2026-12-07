import { test } from "node:test";
import assert from "node:assert/strict";
import { privateKeyToAccount, generatePrivateKey } from "viem/accounts";
import { recoverTypedDataAddress } from "viem";
import { randomNotBefore, signWithdrawal, forwarderDomain } from "../src/wallet.js";
import { withdrawalTypes, ZERO, type Withdrawal } from "../src/types.js";

const fwd = "0x00000000000000000000000000000000000000f1" as const;

function w(stealth: `0x${string}`): Withdrawal {
  return { stealth, token: "0x00000000000000000000000000000000000000aa", amount: 10n ** 18n, recipient: "0x00000000000000000000000000000000000000bb", maxFee: 10n ** 16n, nonce: 1n, notBefore: 0n, deadline: 2n ** 40n, exclusiveRelayer: ZERO, exclusiveUntil: 0n };
}

test("withdrawal signature recovers to the stealth address", async () => {
  const s = privateKeyToAccount(generatePrivateKey());
  const msg = w(s.address);
  const sig = await signWithdrawal(s, 11155111, fwd, msg);
  const rec = await recoverTypedDataAddress({ domain: forwarderDomain(11155111, fwd), types: withdrawalTypes, primaryType: "Withdrawal", message: msg, signature: sig });
  assert.equal(rec, s.address);
});

test("refuses to sign for another address", async () => {
  const s = privateKeyToAccount(generatePrivateKey());
  await assert.rejects(signWithdrawal(s, 1, fwd, w("0x00000000000000000000000000000000000000cc")));
});

test("random delay stays inside the chosen range", () => {
  for (let i = 0; i < 1000; i++) {
    const t = randomNotBefore(1000n, 60, 3600);
    assert.ok(t >= 1060n && t <= 4600n);
  }
});
