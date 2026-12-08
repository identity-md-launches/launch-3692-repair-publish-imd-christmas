# Adaptation for the IMD `evm_contracts` launch

The launch deploys the single `ImdChristmasTree` contract on Sepolia (chain 11155111) through
the project factory, with `initialOwner = $owner`
(`0x48E4E74fE1d0c14404cEB57B9fec5b21329C6ec9`), sales closed. No token, pool or proxy is added.

This file lists every change made to the imported project and the rule or audit finding that
required it, then what was checked and left alone.

## What the launch rules required

Nothing in the contract had to change for the factory:

- The constructor is already nonpayable with one static argument, `address initialOwner`. It
  sets `owner` and the immutable `feeBeneficiary` from that argument, never from `msg.sender`
  or `tx.origin`, calls no other contract and needs no code at any address.
- The contract has no mint, pause, freeze, blacklist, seizure, proxy, upgrade, initializer,
  `DELEGATECALL`, `CALLCODE` or `SELFDESTRUCT`, and uses no external library.
- The owner-only setters and `launch()` stay as post-deployment configuration. The approved
  workflow asks for the instance to be left unlaunched for the owner, and the values
  (deadline, judge, shares, window, policy and slot digests) cannot be known at deployment.

`testFactoryDeploymentGivesControlToNamedOwnerWithSalesClosed` deploys through a stand-in
factory and checks that the named owner holds both roles, the deployer holds none, and every
user entry point is closed before `launch()`.

## Changes

### 1. Deadline and settlement window are bounded (audit finding 93e84d25, medium) — reproduced

`src/ImdChristmasTree.sol`: new constants `MAX_DEADLINE_DELAY = 366 days` and
`MAX_SETTLEMENT_WINDOW = 365 days`. `setDeadline` refuses a value more than 366 days ahead,
`setSettlementWindow` refuses more than 365 days, and `launch()` checks both again. They
revert with the existing `InvalidConfiguration`.

Why: the supplied proof failed on the imported code with "pool stranded: timeout refund
unreachable". A window of `type(uint256).max - deadline`, or a deadline given in
milliseconds, could be frozen at launch, after which a round with ten or more wishes and no
settlement never refunded. The former overflow checks on `deadline + settlementWindow` are
replaced by these bounds, which make the overflow impossible.

The two caps are values the brief left open; they are named constants and listed in the
README. An owner who wants a longer season or window cannot have one with this contract.

Tests (`test/release/LaunchAdaptation.t.sol`): `testSettlementWindowIsBounded`,
`testDeadlineIsBounded`, `testFuzzDeadlineBoundFollowsTheClock`, `testFuzzWindowBound`,
`testLaunchRechecksDeadlineAndWindowBounds`,
`testTimeoutRefundReachableAtLongestLaunchableConfiguration`. The audit's proof
(`Proof_93e84d25699d.t.sol`) passes against the changed contract.

### 2. The judge can declare a shortfall (audit finding f9e7850e, low) — reproduced

`src/ImdChristmasTree.sol`: new `declareShortfall()` and event `ShortfallDeclared(address
indexed judge)`. Only the frozen judge may call it, once, after launch, at or after the
deadline, while the outcome is pending. It sets the outcome to `Refunding`, emits
`ShortfallDeclared` and `RefundingStarted`, and from then on `refundsAvailable()` is true and
`settle` is closed. Misuse reverts with the existing `Unauthorized` or `RefundUnavailable`.

Why: refunds open at the deadline only while fewer than ten wishes are recorded, and a wish is
free. Seven gas-only `submitWish` calls moved a round with three genuine entries from "refund
at the deadline" to "wait the whole settlement window", and the judge had no way to open
refunds sooner. Reproduced exactly as reported.

What it does not change: wishes stay free and are judged equally, the ten-entry threshold and
the timeout branch work as before, and no existing function's inputs or outputs change. The
judge gains no new outcome, only the timing of one it already controlled: declining to settle
already led to the same refunds at settlement end. It is an addition to the ABI (one
function, one event), so the frontend can offer it to the judge.

Tests: `testJudgeDeclaresShortfallWhenFreeWishesReachTheThreshold`,
`testDeclareShortfallIsJudgeOnlyAndOnlyAfterTheDeadline`,
`testDeclareShortfallUnavailableAfterSettlement`,
`testDeclareShortfallIsHarmlessWhereRefundsAreAlreadyOpen`,
`testDeclareShortfallUnavailableOnceRefundingStarted`. The stateful invariant
(`test/release/LiabilityInvariant.t.sol`) gained a `declareShortfall` action in its model, and
the claim-callback probe (`test/release/ClaimCallbacks.t.sol`) checks the new function is
blocked during a claim like every other mutator.

### 3. The judge cannot hold an owner role (audit finding 87d53a40, low) — reproduced

`src/ImdChristmasTree.sol`: `setJudge` refuses the owner, the pending owner and the fee
beneficiary, and `launch()` refuses to freeze a judge that holds one of those roles by then
(for example a judge later nominated as owner). Both revert with `InvalidConfiguration`.

Why: `setJudge(owner)` was accepted and launched, and the owner then settled the whole gift
pool to ten free wishes of its own, against the brief's "the owner cannot withdraw participant
liabilities".

Limit, stated plainly: this separates the roles' addresses, not the people behind them. The
judge remains fully trusted with the pool, which is the approved design; `docs/contracts.md`
now says so.

Tests: `testJudgeCannotBeOwnerPendingOwnerOrFeeBeneficiary`,
`testLaunchRefusesJudgeThatLaterTookAnOwnerRole`, `testOwnerCannotSettle`.

Two existing fixtures made one address both judge and owner and were changed with the
behaviour: `ClaimCallbackProbe` (`test/release/ClaimCallbacks.t.sol`) now names a separate
judge, and `LiabilityHandler` (`test/release/LiabilityInvariant.t.sol`) stays the judge while
the original owner launches instead of handing it ownership.

### 4. ABI exported at `docs/abi/ImdChristmasTree.json` (audit finding a15c2301, info)

New `docs/abi/ImdChristmasTree.json`, the compiler's output for the changed contract.
`abi/ImdChristmasTree.json` is kept as a byte-identical copy because `docs/` and earlier
steps name that path. Against the imported ABI it adds `MAX_DEADLINE_DELAY()`,
`MAX_SETTLEMENT_WINDOW()`, `declareShortfall()` and `ShortfallDeclared(address)`; nothing is
removed or altered.

Why: this stage's contract places ABI exports at `docs/abi/<Contract>.json`.

### 5. Invariant test run length (audit finding d1fc1327, info)

`test/release/LiabilityInvariant.t.sol`: inline configuration of 64 runs at depth 200
(12,800 handler calls, about 25 s here) in place of Foundry's default 256 × 500, which took
over four minutes per run. `foundry.toml` is not touched.

Why: every later step reruns the suite inside a time budget. The untested edges the same
finding lists are covered by the new tests above, except a credit owed to a contract that
cannot receive ETH, which stays unclaimable by design of the caller-only claim rule.

### 6. Documentation

- `README.md` (new): build, launch, owner steps after launch, and the fixed values.
- `docs/contracts.md`: ABI path, the two bounds, judge separation and trust, the shortfall
  declaration in the lifecycle table and ABI guide, and the address-based referral rule.
- `docs/release-readiness.md`: a closing note pointing here; its earlier content describes
  the source before this adaptation.

## Findings checked and left unchanged

- **Referral through a second address (6c4008be, low) — reproduces, not changed.** A buyer
  who owns an ornament on one address and buys from another naming the first receives the 25%
  referral. The brief defines the rule by address ("one eligible direct referrer who already
  owns an ornament", with "self" ineligible), and the contract implements exactly that. No
  on-chain check can tell two addresses of one person apart; the audit's other options
  (holding referral credits until settlement, a minimum referrer spend) change economics the
  requester approved and do not remove the effect. It is documented in `docs/contracts.md`
  and pinned by `testReferralRuleIsAddressBasedAsApproved`. This is the requester's decision
  to revisit if they want a different referral rule.
- **Launch-forbidden features (6b0857a0, info) — confirmed, nothing to change.** See "What the
  launch rules required" above.
- **Compiler pin (d1dbb89b, info) — confirmed, not changeable here.** `foundry.toml` pins solc
  0.8.30 and is protected; the supplied floor test is pragma 0.8.26 and does not compile
  inside this profile. Rehearsed the other way: the floor test was built in a separate
  0.8.26 project and given this contract's creation code with the owner argument, and it
  passed (runtime present, under EIP-170, no forbidden opcode). If the floor is instead
  compiled inside this project, it fails at compilation regardless of the contract.
- **Review coverage (ebae09dd, info) — not a defect.** `launch.json` is the manifest step's
  and is not written here. `npm test` in `package.json` still points at `tools/` and `web/`
  tests that do not exist in this tree; `package.json` is protected.

## Open items for later steps

- Manifest: one contract, `ImdChristmasTree`, `constructorArgs` of `["$owner"]`.
- The frontend must read the ABI from `docs/abi/ImdChristmasTree.json`, enforce the two bounds
  in the owner's configuration form, and offer `declareShortfall()` to the judge only.
- Whether the owner address can receive ETH from `claim()` on Sepolia was not checked on
  chain.

## Checks run

- `forge build --offline` and `forge test --offline` with
  `FOUNDRY_FUZZ_SEED=0xe9f8f63ee7e46101c45b730c9881373cacdcb14aa27a9660d1ac945e14f6e54d`:
  34 tests in 4 suites pass (15 existing unit and fuzz, 2 callback, 16 new, 1 invariant).
- Slither and Mythril were not available on this machine and were not run.
