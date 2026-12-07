import { hashTypedData, type Address, type Hex, type LocalAccount } from "viem";
import { EMPTY_PULL, Mode, permit2BatchTypes, permitTypes, withdrawalTypes, type Pull, type Withdrawal } from "./types.js";

/**
 * Wallet side. Everything here is an off-chain signature by the stealth key. The stealth address never
 * sends a transaction and never needs ETH, which is the whole point (leak H5: paying gas from a linked
 * wallet links the new address to that wallet).
 */
export function forwarderDomain(chainId: number, forwarder: Address) {
  return { name: "ephemeral StealthForwarder", version: "1", chainId, verifyingContract: forwarder } as const;
}

export function withdrawalDigest(chainId: number, forwarder: Address, w: Withdrawal): Hex {
  return hashTypedData({ domain: forwarderDomain(chainId, forwarder), types: withdrawalTypes, primaryType: "Withdrawal", message: w });
}

export async function signWithdrawal(stealth: LocalAccount, chainId: number, forwarder: Address, w: Withdrawal): Promise<Hex> {
  if (stealth.address.toLowerCase() !== w.stealth.toLowerCase()) throw new Error("withdrawal.stealth must be the signing key");
  return stealth.signTypedData({ domain: forwarderDomain(chainId, forwarder), types: withdrawalTypes, primaryType: "Withdrawal", message: w });
}

/** EIP-2612 permit to the forwarder (works for $EPH, which is a solmate ERC-20 with permit). */
export async function signPermitPull(
  stealth: LocalAccount,
  token: { address: Address; name: string; nonce: bigint; chainId: number },
  forwarder: Address,
  value: bigint,
  deadline: bigint,
): Promise<Pull> {
  const sig = await stealth.signTypedData({
    domain: { name: token.name, version: "1", chainId: token.chainId, verifyingContract: token.address },
    types: permitTypes,
    primaryType: "Permit",
    message: { owner: stealth.address, spender: forwarder, value, nonce: token.nonce, deadline },
  });
  const r = `0x${sig.slice(2, 66)}` as Hex;
  const s = `0x${sig.slice(66, 130)}` as Hex;
  const v = parseInt(sig.slice(130, 132), 16);
  return { ...EMPTY_PULL, mode: Mode.PERMIT, permitDeadline: deadline, v, r, s };
}

/** Permit2 batch signature: [(token, amount) to recipient, (token, maxFee) to relayer]. */
export async function signPermit2Pull(
  stealth: LocalAccount,
  chainId: number,
  permit2: Address,
  forwarder: Address,
  w: Withdrawal,
  nonce: bigint,
  deadline: bigint,
): Promise<Pull> {
  const sig = await stealth.signTypedData({
    domain: { name: "Permit2", chainId, verifyingContract: permit2 },
    types: permit2BatchTypes,
    primaryType: "PermitBatchTransferFrom",
    message: {
      permitted: [
        { token: w.token, amount: w.amount },
        { token: w.token, amount: w.maxFee },
      ],
      spender: forwarder,
      nonce,
      deadline,
    },
  });
  return { ...EMPTY_PULL, mode: Mode.PERMIT2, permit2Nonce: nonce, permit2Deadline: deadline, permit2Signature: sig };
}

/** EIP-7702 authorization delegating the stealth address to StealthDelegate. Any ERC-20, no permit needed. */
export async function signDelegation(stealth: LocalAccount, chainId: number, delegate: Address, accountNonce: number) {
  if (!stealth.signAuthorization) throw new Error("account cannot sign EIP-7702 authorizations");
  return stealth.signAuthorization({ chainId, nonce: accountNonce, contractAddress: delegate });
}

/** Random delay before the withdrawal may run, to weaken timing correlation with the incoming payment. */
export function randomNotBefore(nowSec: bigint, minSec: number, maxSec: number): bigint {
  const span = Math.max(0, maxSec - minSec);
  const r = Number(crypto.getRandomValues(new Uint32Array(1))[0]) / 2 ** 32;
  return nowSec + BigInt(minSec + Math.floor(r * span));
}
