**ephemeral relay network: why $EPH is the bond**

$EPH CA 0xc1A5D2A623C44408553Fe720570530e1710b9F46 (Ethereum mainnet)

Draft for conversations, December 2026. The contracts were deployed on Ethereum mainnet on 9 Dec 2026 (addresses in deployments/mainnet.json). ETH credits can go live from 11 Dec 2026 through a timelocked vote; EPH credits stay closed for at least 30 days after that. No independent security review has been done.

---

**The problem we are fixing**

ephemeral gives every payment its own one-time stealth address on Ethereum (ERC-5564, ERC-6538). When that address receives a token but no ETH, the owner needs gas to move it. Today most people send a little ETH from their main wallet. That public transfer ties the main wallet to the private address and undoes the privacy. Our leak study names it H5, and it is one of the most common ways stealth payments get linked.

**What we built**

- **Withdraw without gas.** The owner signs a withdrawal off-chain. An independent relayer submits it and pays the gas. The tokens go straight from the stealth address to the destination. ephemeral never holds anyone's funds.
- **Relayer fee from the token.** The relayer takes a small fee out of the withdrawn token. The user signs the maximum, and the contract enforces a cap that holders can adjust within fixed limits.
- **Gas tank.** Wallets and dApps can prepay gas credits so their users pay nothing. Credits are counted in ETH value and do not move with any token price. Integrators buy them with ETH. Buying with $EPH at a time-weighted price minus a safety discount is built but switched off at launch, and the contract allows it only one month after ETH credits go live.
- **Status.** 111 tests plus 3 invariant checks pass. A full local run covers every path: $EPH permit, EIP-7702 for any token, Permit2, sponsored withdrawals, and slashing. Measured cost: about 105k to 150k gas per withdrawal. A self-funded withdrawal costs about 65k gas but publicly links the two wallets.

**Why the relayer bond is $EPH**

A relayer network needs a stake that can be taken away when a relayer breaks its word. Every relayer, including the one ephemeral runs, posts the same bond in $EPH, 1,000,000 EPH by default, and has no special rights. The contract slashes the bond in these cases:

1. A relayer signs a receipt promising to deliver a withdrawal by a deadline and then does not. Anyone proves the fault by executing the withdrawal late. The contract checks the receipt against its own execution record, with no judgement call.
2. A relayer publishes a standing offer for a token and then ignores a valid request posted on-chain against it. This is proven the same way.
3. Off-chain abuse, such as logging and leaking user data, cannot be proven on-chain. It goes through a timelocked holder decision that can eject the relayer and take part of its bond.

Why $EPH and not ETH for the bond? An ETH bond would also work, and we say so. We chose $EPH for three reasons:

- **The people who set the rules hold the same asset that is at stake.** $EPH holders govern the bond size, the slashing amounts, the fee cap and relayer admission. These start as signal votes on eph.money/govern and move on-chain later, always inside hard limits written in the contract and behind a 2 day timelock. A relayer that harms users loses the asset whose holders decide its fate.
- **It gives the token a job inside the product,** which it did not have before. The job is security and admission for the relay network, not payment. Users never need $EPH to withdraw.
- **Slashed $EPH goes to a bounty pool,** apart from a small reward to whoever proves the fault. The pool address can only be changed through the 2 day timelock, and ephemeral does not keep slashed tokens.

**What $EPH is not**

- It is not equity and gives no claim on anything the company earns.
- A bond earns nothing. Bonding is a cost a relayer accepts in order to be trusted.
- No yield and no returns are offered or implied.
- Users never need it. Withdrawal fees are paid in the token being withdrawn, and integrators can pay for gas in ETH.
- The token contract itself is fixed: fixed supply, no owner, no mint. LP locked.

**Risks we state up front**

- **Unreviewed code.** An independent security review with a public report comes before any mainnet use. Mainnet needs Sirius's separate approval.
- **Thin liquidity.** $EPH trades thinly, so the ETH value of a bond moves a lot. $EPH credits use a time-weighted price with daily caps and a safety discount, and ETH credits carry no token exposure at all.
- **Governance is new.** eph.money/govern has had no proposals yet. This would be its first real use.
- **Partial privacy.** Relayers close the gas link, but amounts and senders stay public on Ethereum. We do not claim Monero or Zcash level privacy. The next step is withdrawing straight into a privacy pool.
- **Legal.** The design keeps ephemeral out of custody and out of transmitting value. Counsel still has to confirm this before mainnet. Nothing here is legal or investment advice.

**Next 90 days**

1. Run the Sepolia test with one ephemeral relayer and one outside relayer, using a worthless test token with the same permit support. Publish the addresses and the numbers.
2. Add opt-in "withdraw without gas" to the ephemeral SDK and browser extension.
3. Get an independent review, run a bug bounty, then hold a limited mainnet launch with 2 to 5 admitted relayers.

Contact: Sirius, devs@ephemeral.money
