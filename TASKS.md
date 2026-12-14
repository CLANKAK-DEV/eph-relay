# TASKS.md: eph-relay

Prioritized queue for the scheduled Claude Code runs. Rules: see "Task queue" in `CLAUDE.md`.
Status values: `open`, `in progress (PR #n)`, `done`, `blocked`. Highest priority first.

Base branch for Draft PRs: `mainnet-kit` (the mainnet launch branch, where this file and CLAUDE.md live).

Required checks for every task: `git submodule update --init --recursive`, `forge build && forge test && scripts/pins-check.sh`, and `npm run typecheck && npm test` in `client/`. Never change contract runtime code, `pins.json`, deployment scripts or deployment records.

## T1: Unit tests for the client relayer fee floor and expiry checks

- Status: open
- Why: `client/src/relayer.ts` `quoteFee` throws when the user's signed `maxFee` is below the relayer's floor, and `validate` throws "expired" when `nowSec > deadline`. Neither path has a client test: `client/test/unit.test.ts` covers signing, delays and signer classes only (12 client tests).
- Do: add `client/test/relayer.test.ts`. Test `quoteFee` directly (below floor throws, equal to floor passes, above floor returns the floor fee). For `validate`, use a stub `PublicClient` whose `getCode` returns `0x` and whose gas estimation throws, or restructure nothing and test only the pure parts if a stub is not practical; explain the choice in the PR.
- Acceptance criteria:
  - New tests cover the fee floor boundary and the expired deadline.
  - No production code change unless a bug is found; if one is found, describe it and keep the fix minimal.
  - Required checks pass.
- Files likely touched: `client/test/relayer.test.ts`.

## T2: Edge cases for classifySignerCode

- Status: open
- Why: `client/src/signerClass.ts` classifies raw account code for the EIP-8151 check. Existing tests cover the main classes, but boundary inputs (uppercase hex, `0xef0100`/`0xef0101` with the wrong length, `null`/`undefined`, a 23-byte code with an unknown version byte) are not pinned.
- Do: add tests for those inputs and record the expected class for each, following the doc comment in the file. Fix the classifier only if it disagrees with its own doc comment.
- Acceptance criteria:
  - Each boundary input has a test with an explicit expected class.
  - `client` typecheck and tests pass, plus the Foundry checks.
- Files likely touched: `client/test/unit.test.ts`, `client/src/signerClass.ts` only if needed.

## T3: Update the README forge test count

- Status: open
- Why: README says "forge test runs 169 tests (checked 10 Dec 2026)". On `mainnet-kit` on 13 Dec 2026, `forge test` reports 174 passed, 0 failed, 3 skipped (177 total).
- Do: update the sentence with the current count and date.
- Acceptance criteria:
  - The README count matches `forge test` output on the PR branch.
  - Required checks pass.
- Files likely touched: `README.md`.

## T4: Client tests for buildPoolWithdrawal boundaries and randomNotBefore

- Status: in progress (PR #15)
- Why: `client/src/pool.ts` refuses a deposit that could fall below the pool minimum and a recovery address other than the stealth address; `client/src/wallet.ts` `randomNotBefore` picks a delay in a range. The minimum boundary (exactly equal to the minimum) and an inverted range (`minSec > maxSec`) are not pinned by tests.
- Do: add tests for `amount - maxFee` exactly equal to the pool minimum and one unit below, and for `randomNotBefore` with `minSec == maxSec` and `minSec > maxSec`. Record the current behaviour; if `minSec > maxSec` gives a delay below `nowSec`, describe it in the PR and do not change behaviour without noting it.
- Acceptance criteria:
  - New tests pass and pin the boundary behaviour.
  - Required checks pass.
- Files likely touched: `client/test/pool.test.ts`, `client/test/unit.test.ts`.

## T5: README note on which branch carries the mainnet launch

- Status: open
- Why: the repository default branch on GitHub is `feat/withdraw-to-privacy-pool` (last commit 8 Dec 2026), while the mainnet v2 code, CI and CLAUDE.md are on `mainnet-kit`. A reader who clones the default branch gets older code without CI.
- Do: add one or two sentences at the top of README.md on `mainnet-kit` saying that the mainnet launch code lives on `mainnet-kit`. Do not change repository settings.
- Acceptance criteria:
  - README names `mainnet-kit` as the launch branch.
  - Required checks pass.
- Files likely touched: `README.md`.
