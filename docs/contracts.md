# IMD Christmas Tree contract

`src/ImdChristmasTree.sol` is a standalone, non-upgradeable ETH contract (MIT).
No ERC token, proxy, administrator sweep, or external payment dependency.
The raw JSON ABI is `deployments/abi/ImdChristmasTree.json`. The site serves
a byte-identical copy from `web/public/abi/ImdChristmasTree.json`. Changes made
for the launch are listed in [ADAPTATION.md](ADAPTATION.md).

## Local setup

Foundry 1.9.0, Solidity 0.8.30, optimizer 200 runs, Cancun EVM, metadata bytecode
hash disabled. Forge Standard Library v1.9.7 is vendored as ordinary source files
under `lib/forge-std` (MIT/Apache-2.0 licenses included; upstream:
https://github.com/foundry-rs/forge-std/tree/v1.9.7).
No OpenZeppelin or npm dependencies are needed.

```sh
forge build --offline
forge test --offline
forge inspect src/ImdChristmasTree.sol:ImdChristmasTree abi --json --offline
```

The offline commands require an installed Solidity 0.8.30 compiler. A local
binary can be passed to each command with `--use /path/to/solc-0.8.30`.

## Owner checklist (before launch)

1. Deploy on Sepolia and validate integration before mainnet. Constructor
   `initialOwner` must be
   `0x48E4E74fE1d0c14404cEB57B9fec5b21329C6ec9` for the intended deployment.
   Verify the deployed bytecode, constructor, `owner()` and immutable
   `feeBeneficiary()` on the chain explorer.
2. Obtain owner approval for the judging criteria, UTC entry deadline, judging
   authority, payout shares, settlement window and exact failure and refund terms
   below. Publish these terms together and commit the SHA-256 digest of their
   exact bytes with `setJudgingPolicy`. The URI argument is optional and can be
   an empty string. Verify the published bytes against `judgingPolicySha256()`
   even when reading them from the URI. The chain stores the commitment and
   cannot verify publication or enforce offchain judging criteria. Free and paid
   entries are equally eligible.
3. Set the future Unix timestamp with `setDeadline`, actual judging authority
   with `setJudge`, ten positional basis-point shares with
   `setWinnerSharesBps`, and positive window duration in seconds with
   `setSettlementWindow`. The deadline may be at most 366 days ahead
   (`MAX_DEADLINE_DELAY`) and the window at most 365 days
   (`MAX_SETTLEMENT_WINDOW`); both are Unix seconds, not milliseconds. The
   judge must be an address other than the owner, a nominated owner and the
   fee beneficiary. Acknowledge the published refund terms with
   `setFailureRule(0)` once the owner has approved them. Shares must sum to
   10,000. A zero share is permitted.
4. Publish immutable versioned slot data with all 10,000 positions and rotations;
   compute SHA-256 of the exact distributed bytes and set its nonzero version
   and digest using `setSlotData`. Check frontend bytes against this digest.
5. Read the configuration back, verify it matches the published rules, and
   call `launch()` from the owner. All economic settings, including both
   commitments and the optional judging policy URI, freeze at launch. Use
   actual owner-approved settings on the intended chain.
6. After the deadline, export wish IDs and text for the supported Swarm or
   explicitly manual judging workflow. Review ten distinct result IDs and
   their payout order, then have the frozen judge call `settle`.
   No automated Swarm integration is implemented by this contract.
7. Publish chain ID, verified contract address, ABI, finalized slot data and
   rules. No guaranteed returns. Wishes and ornament metadata are public and
   permanent; do not submit private information.

## Economic and lifecycle rules

Kinds: 1 bauble (0.001 ETH), 2 snowflake (0.002), 3 bell (0.003),
4 gift (0.005), 5 Pepe (0.008), 6 light string (0.012), 7 star (0.020).
Gas is extra. The topper is not a purchasable kind.

A valid direct referrer already owns at least one ornament, is nonzero, and
is not the buyer. The rule compares addresses: a person who controls two
addresses can refer one from the other after one purchase, and the chain
cannot tell them apart. Valid splits: 25% referral, 60% treasury, 10% founder,
5% operations. An invalid or absent referral sends 85% to the treasury and
15% to the immutable fee beneficiary. Both fee portions accrue to the
constructor's initial owner. Administrative transfers preserve the recipient
for future fees and every account's existing credit.
There are no multilevel rewards. Each purchase records its exact treasury
contribution. All prices divide evenly by 100.

Sales and entries close at the deadline. The only supported policy is
`RefundBuyers` (0). The owner explicitly selects the complete policy before launch.

| State after sales close | Settlement | Refunds |
|---|---|---|
| Fewer than ten recorded entries | Unavailable | Open at the deadline |
| At least ten recorded entries, before settlement end | Judge may submit ten distinct existing wish IDs | Unavailable, unless the judge declares a shortfall |
| Judge declared a shortfall (`declareShortfall`) | Closed | Open from the declaration |
| At least ten recorded entries and unsettled at settlement end | Closed | Open at settlement end |
| Settled successfully | Final | Unavailable |

Settlement can start at the deadline. Settlement end is deadline plus the
configured window. The upper boundary is exclusive for settlement and inclusive
for refunds. Recorded entries are free, so their count does not show how many
qualify. If offchain review finds fewer than ten qualifying wishes among ten
or more recorded entries, the judge calls `declareShortfall()` at or after the
deadline: refunds open at once and settlement closes for good. If the judge
does neither, the timeout branch opens refunds at settlement end; it covers
judge inactivity and failed submissions. The window is at most 365 days, so
that time is always bounded.

The judge is fully trusted with the gift pool: `settle` pays the whole
treasury to the authors of the ten wish IDs it submits, and the judging policy
is a hash commitment the chain cannot enforce. The contract only keeps the
role apart from the owner, a nominated owner and the fee beneficiary.

Each refund credits the buyer's original gift contribution in wei, summed
across purchases. This is 60% of each purchase with a valid referral and 85%
otherwise. Founder, operations and referral credits remain payable to their
recipients. Refunds and settlement are mutually exclusive. Anyone claiming a
refund or a pull balance acts only on their own account.

The legacy `KeepOpen` enum value (1) is rejected at configuration because
indefinite settlement can strand the pool when judging cannot finish. Full-price
refunds and settlements with fewer than ten IDs are unsupported. The owner
must approve the supported terms before launch.

Settlement assigns shares by array order; each winner gets the floor of its
share, with any residual wei assigned to the last strictly positive share.
The seven fixed prices currently make even basis-point division exact.
The judge can settle only once.

Ordinary contract balance equals treasury + totalClaimable. All credited
amounts may be claimed independently, including during sales. External ETH
delivery debits credit before calling the recipient. While delivery is in
progress, the contract blocks every state-changing entry point and allows reads.
A failed delivery reverts, preserving credit for retry. There is no
receive/fallback function or administrative withdrawal.
ETH forcibly sent by EVM mechanisms outside normal calls is not revenue or
participant liability; such surplus is not withdrawable.

## ABI guide — transactions

| Function | Meaning |
|---|---|
| constructor(address initialOwner) | Initialize the nonzero administrator and immutable fee beneficiary. |
| transferOwnership(address nextOwner) | Owner nominates nonzero successor; may replace nomination. |
| acceptOwnership() | Only pending successor accepts; clears pending owner. |
| setDeadline(uint256) | Owner before launch; future timestamp at most 366 days ahead. |
| setJudge(address) | Owner before launch; nonzero judge that is not the owner, pending owner or fee beneficiary. |
| setWinnerSharesBps(uint16[10]) | Owner before launch; sum exactly 10000. |
| setSettlementWindow(uint256) | Owner before launch; positive seconds, at most 365 days. |
| setFailureRule(uint8) | Owner before launch. Select 0 RefundBuyers. Legacy value 1 reverts. |
| setJudgingPolicy(bytes32,string) | Owner before launch. Nonzero SHA-256 of exact published criteria and terms, with optional URI. |
| setSlotData(uint16,bytes32) | Owner before launch; nonzero version and SHA-256 digest. |
| launch() | Owner; all required valid settings, checked again including both bounds and the judge's separation; irreversible. |
| buy(uint16 slot,uint8 kind,uint24 color,string wish,address referrer) | Payable, exact listed price; slot 0–9999 unoccupied; RGB integer color; optional wish at most 280 bytes. |
| submitWish(string wish) | No ETH payment (gas only); nonempty at most 280 bytes; one entry per address. |
| settle(uint256[10] wishIds) | Frozen judge, after deadline, permissible settlement period; ten distinct existing IDs. |
| declareShortfall() | Frozen judge, at or after the deadline while the outcome is pending; opens refunds and closes settlement. |
| refund() | Credit caller's own remaining treasury contribution if refunds available. |
| claim() | Withdraw caller's entire pull balance to caller. |

The first nonempty ornament wish automatically enters if the buyer has no judged
wish; subsequent ornament wishes remain displayed on ornaments only. Entries
have no purchase or referral metadata. Wish length is measured in bytes, not
characters; frontend should use UTF-8 byte length.

## ABI guide — reads

| Function | Meaning |
|---|---|
| SLOT_COUNT() | 10000. |
| MAX_WISH_BYTES() | 280. |
| MAX_DEADLINE_DELAY() | 31622400 (366 days): furthest a deadline may lie ahead. |
| MAX_SETTLEMENT_WINDOW() | 31536000 (365 days): longest settlement window. |
| owner(), pendingOwner() | Current administrator and nominated successor. |
| feeBeneficiary() | Immutable founder and operations recipient copied from constructor. |
| deadline(), judge() | Deadline timestamp and frozen settlement signer. |
| winnerSharesBps(uint256 index) | Share at index 0–9. |
| settlementWindow(), settlementEnd() | Window seconds and deadline + window. |
| failureRule(), failureRuleConfigured() | Rule enum and explicit-set flag. The flag distinguishes selection from the default enum value. |
| judgingPolicySha256(), judgingPolicyURI() | Published criteria and policy commitment and optional location. |
| slotData(), slotDataVersion(), slotDataSha256() | Version/digest pair or individual fields. |
| launched() | Whether launch occurred. |
| outcome() | 0 Pending, 1 Settled, 2 Refunding (set on the judge's shortfall declaration or the first successful refund). |
| refundsAvailable() | True if caller may request refund, subject to having contribution. |
| treasury() | Outstanding undistributed gift pool in wei. |
| totalClaimable() | Aggregate outstanding pull credits in wei. |
| claimable(address) | Individual available pull balance in wei. |
| treasuryContribution(address) | Original gift contributions less refunds; historical after settlement, not then refundable. |
| hasWish(address) | Whether judged wish already exists. |
| price(uint8 kind), prices() | Single wei price or seven prices in kind order. |
| ornamentCount(), wishCount() | Counts of sold ornaments and judged wish entries. |
| ornaments(uint16 slot) | owner, kind, color, slot, wish; owner zero means unsold. |
| ornamentsPage(uint256 start,uint256 count) | Ornament tuples in purchase order, not slot order. |
| wishesPage(uint256 start,uint256 count) | (author, wish) tuples in entry order; ID = start + array index. |
| slotsOf(address) | All caller-specified owner's slot IDs in purchase order. |

Pages use zero-based offsets, clamp count to remaining entries, return empty
when outside range, and accept count zero. Use bounded chunks (e.g. 100) at a
consistent confirmed block for snapshot reads, then refresh on new confirmed
blocks. No log scan needed. The client can read a slot before submitting but
must handle SlotTaken if another purchase confirms first. Display only confirmed
state, not pending transactions as completed purchases.

## Events

| Event | Emitted when |
|---|---|
| OwnershipTransferStarted(owner,pendingOwner) | Owner nominates successor. |
| OwnershipTransferred(previousOwner,newOwner) | Constructor or acceptance. |
| DeadlineSet(deadline) | Deadline configured. |
| JudgeSet(judge) | Judge configured. |
| WinnerSharesSet(shares) | Ten payout shares configured. |
| SettlementWindowSet(window) | Window configured. |
| FailureRuleSet(rule) | Rule explicitly configured. |
| JudgingPolicySet(digest,uri) | Published criteria and policy commitment configured. |
| SlotDataSet(version,digest) | Position-data version/digest configured. |
| Launched() | Launch succeeds. |
| OrnamentBought(slot,buyer,kind,color,wish,referrer) | Purchase succeeds; referrer is effective recipient or zero. |
| WishSubmitted(wishId,author,wish) | Judged entry added (free or automatic). |
| Settled(wishIds,amount) | Pool fully credited to winners. |
| ShortfallDeclared(judge) | Judge declared a shortfall; followed by RefundingStarted. |
| RefundingStarted() | Shortfall declaration, or first successful refund without one. |
| RefundCredited(buyer,amount) | Buyer's gift contribution credited. |
| Claimed(account,amount) | Pull balance paid (reverted if delivery fails). |

## Custom errors

All are parameterless.

| Error | Meaning |
|---|---|
| Unauthorized | Caller lacks required owner, pending-owner or judge identity. |
| InvalidAddress | Zero constructor owner or successor. |
| Frozen | Attempt to launch again or change launch settings afterward. |
| InvalidConfiguration | Missing or invalid required launch setting, including a deadline or window over its bound and a judge holding an owner role. |
| UnsupportedFailureRule | Legacy indefinite settlement policy was selected. |
| NotOpen | Sales or wishes outside launch-to-deadline interval. |
| InvalidSlot | Slot exceeds 9999. |
| SlotTaken | Slot already sold. |
| InvalidKind | Kind outside 1–7. |
| WrongPrice | ETH value differs from price. |
| WishTooLong | Wish exceeds 280 bytes. |
| EmptyWish | Free entry has empty text. |
| AlreadyEntered | Address already has a judged entry. |
| SettlementUnavailable | Not launched, early, refunded, already settled, or refunds available. |
| InvalidWishId | ID does not exist. |
| DuplicateWish | Repeated winner ID. |
| RefundUnavailable | Frozen policy does not permit refund, or a shortfall declaration, at this time. |
| NothingToClaim | No pull credit or no remaining gift contribution. |
| TransferFailed | ETH receiver rejected payment; balance preserved. |
| Reentrant | Mutating call attempted during claim delivery. |

Malformed ABI inputs (including enum values outside the defined range) can also
revert at the Solidity ABI decoder, rather than using custom errors.

## Verification scope

Local Foundry tests use synthetic addresses and settings only. No real funds,
live deployment, live RPC calls, hosting, frontend or judging results are
claimed. Sepolia end-to-end deployment, explorer verification, actual owner
configuration, published criteria/slot data and frontend integration remain
for deployment. See [release readiness](release-readiness.md) for the local results and launch gate.
