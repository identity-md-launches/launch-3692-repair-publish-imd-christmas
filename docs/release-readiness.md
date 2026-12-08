# IMD Christmas Tree contract release readiness

**Launch gate BLOCKED.** The contract repair is local. The owner still needs to
approve the supported refund policy and provide the UTC deadline, judging
authority, ten payout shares and settlement window. Publish the criteria and
terms, set their SHA-256 digest and optional URI, and publish and set the
versioned slot-data commitment. Confirm the intended constructor beneficiary
`0x48E4E74fE1d0c14404cEB57B9fec5b21329C6ec9`. Confirm the judging workflow,
run the Sepolia integration, and verify the intended deployment before
opening sales. The mainnet release has no live evidence from this item.

## Repair checklist

| Surface | Baseline reproduction | Repair and regression |
| --- | --- | --- |
| Fee beneficiary | `testOwnershipAndFeeIsolation` demonstrated that the second purchase credited the new administrator after ownership acceptance. | The constructor sets the immutable fee beneficiary. Purchases before and after an administrative transfer credit it, and each account retains its own previous credits. |
| Failure policy | `testFewerThanTenRefundEitherRule` demonstrated immediate refunds under both enum values. `testKeepOpenLateSettlement` showed that settlement could stay open indefinitely with ten entries. | `RefundBuyers` explicitly covers an entry shortfall at the deadline and an unsettled round at settlement end. Each buyer can recover exactly its gift contributions, 60% or 85% per purchase. Configuration rejects the legacy indefinite policy. Offchain shortfall among ten or more recorded entries uses the timeout path. |
| Published rules | The baseline could launch without any commitment to judging criteria or published terms. | A nonzero SHA-256 commitment is required. The digest, optional URI and all economic settings freeze at launch. Tests omit each launch setting and exercise expired deadlines and overflow. |
| Claim callbacks and rejection | The baseline guarded nested `claim` alone and tested a rejecting receiver. It had no callback probe for nested claims or other mutators. | A receiver invokes every mutating entry point during payment and checks for `Reentrant`. Credits are already debited, reads remain available, refunds remain usable after delivery, and a rejected payment can be retried after the receiver accepts ETH. |
| Slot races and judging eligibility | The baseline enforced unique slots and one judged entry per address. | A losing buyer changes no slot, entry, treasury contribution or credit. A free wish and a purchase wish earn the same payout under equal shares, including when the paid entrant buys again. |
| Terminal accounting | The baseline used pull credits and checked representative balance equality. | Boundary tests cover immediate shortfall, settlement at the last eligible second, timeout, settlement/refund exclusion, and repeated claims and refunds. The forced-ETH fixture leaves only surplus after all liabilities clear. It creates no claim or sweep right. |

The stateful Foundry invariant compares an independent purchase, referral,
wish, settlement, refund and claim model against the contract across 12
participants and the fee beneficiary. It checks individual and aggregate
credits, each buyer's gift contribution, the outstanding treasury, slot
ownership, entry and sales counts, and the outcome. It checks both
`balance = treasury + totalClaimable` and `balance + paymentsDelivered =
purchasePayments` on normal paths. The force-send case is a separate regression.
The purchase fuzz test checks all seven price options and exact split math
across 256 samples.

## Changed source and ABI

- `src/ImdChristmasTree.sol` implements the fee, launch and claim changes.
- `test/ImdChristmasTree.t.sol` and `test/release/ClaimCallbacks.t.sol` add
  regression coverage. `test/release/LiabilityInvariant.t.sol` adds stateful
  coverage.
- `abi/ImdChristmasTree.json` adds `feeBeneficiary()`,
  `judgingPolicySha256()`, `judgingPolicyURI()`,
  `setJudgingPolicy(bytes32,string)`, `JudgingPolicySet(bytes32,string)` and
  `UnsupportedFailureRule()`. All 79 previous entries are identical. The ABI
  still accepts the legacy enum value at decoding, and the setter rejects it.
- `docs/contracts.md` documents the launch configuration and lifecycle.
  `docs/release-readiness.md` records the checks and remaining gate.

## Offline verification

Commands below use the pinned Solidity 0.8.30 compiler available from the
checkout as `test/scratch/solc-0.8.30`. The compiler and build outputs are
local only.

| Command | Result |
| --- | --- |
| `forge build --offline` | Exit 1 on initial baseline attempt. The default compiler cache lacked Solidity 0.8.30. No source location. |
| `forge build --offline --use test/scratch/solc-0.8.30` and `forge test --offline --use test/scratch/solc-0.8.30` on baseline | Build passed, 21 files compiled. 14 tests passed, zero failed or skipped. |
| `forge build --force --offline --use test/scratch/solc-0.8.30` | Clean build passed, 23 files compiled. |
| `forge test --offline --use test/scratch/solc-0.8.30 --no-match-contract LiabilityInvariantTest` | 17 focused tests passed, zero failed or skipped. |
| `FOUNDRY_INVARIANT_RUNS=16 FOUNDRY_INVARIANT_DEPTH=80 forge test --offline --use test/scratch/solc-0.8.30 --match-contract LiabilityInvariantTest --fuzz-seed 0x7292` | Seeded invariant check passed, 1,280 handler calls, zero reverts. The initial attempt to use `--invariant-runs` and `--invariant-depth` exited 2 at CLI parsing with no source location. |
| `forge test --offline --use test/scratch/solc-0.8.30` on first repair | 17 tests passed, zero failed or skipped, including 256 invariant runs and 128,000 handler calls. This preceded the expired-deadline regression and receiver retry assertions. |
| `forge test --offline --use test/scratch/solc-0.8.30` on final source | 18 tests passed across 3 suites, zero failed or skipped. The invariant completed 256 runs and 128,000 handler calls with zero handler reverts or discards. The purchase fuzz test ran 256 cases. |
| `forge inspect src/ImdChristmasTree.sol:ImdChristmasTree abi --json --offline --use test/scratch/solc-0.8.30` and `cmp abi/ImdChristmasTree.json test/scratch/tree-abi.json` | Generated ABI matches the checked-in JSON byte for byte. JSON comparison against the baseline finds exactly six additions and no removals or modifications. |
| `forge fmt --check src/ImdChristmasTree.sol test/ImdChristmasTree.t.sol test/release/*.sol` and `git diff --check` | Passed. |

The build reports the test-only `selfdestruct` deprecation at
`test/release/ClaimCallbacks.t.sol:66`, and Forge lint reports timestamp
comparisons, bounded validation loops and the external claim call. The claim
debits credit and sets its lock before the call at
`src/ImdChristmasTree.sol:344`. The callback tests verify the lock through
delivery, and the revert test verifies credit preservation.

All tests use local fixtures. This item performed no live transactions,
deployment, frontend work or judging submission.

The workspace refused `git add` because `.git/index.lock` is on a read-only filesystem. Automatic approval review rejected the retry before it ran with the message “approval request failed.” The seven source files remain in the working tree and the report remains untracked.

## Launch adaptation

The checks above describe the source before it was adapted for the IMD
`evm_contracts` launch. [ADAPTATION.md](ADAPTATION.md) lists what changed
afterwards (bounded deadline and settlement window, judge kept apart from the
owner roles, `declareShortfall()`, ABI at `docs/abi/`) and the tests for each.
