// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "forge-std/Test.sol";
import {ImdChristmasTree} from "../../src/ImdChristmasTree.sol";

/// @dev A contract participant that can refuse ETH, so a blocked payee is part of every sequence.
contract TogglePayee {
    bool public accepting = true;

    function setAccepting(bool value) external {
        accepting = value;
    }

    receive() external payable {
        require(accepting, "refused");
    }
}

/// @notice Drives a launched tree through random purchases, entries, time steps, settlement with a
/// random choice and order of winners under unequal shares, shortfall, refunds, claims by payees that
/// may refuse ETH, ownership changes after launch and unauthorised calls, against an independent model.
contract LifecycleHandler is Test {
    ImdChristmasTree public immutable tree;
    address public constant BENEFICIARY = address(0xFEE5);
    address public constant JUDGE = address(0x1D6E);
    uint256 public constant ACTORS = 9;
    uint256 public constant SLOTS = 40;
    uint256 public immutable deadline;
    uint256 public immutable settlementEnd;
    TogglePayee public immutable payeeA;
    TogglePayee public immutable payeeB;

    // Model.
    uint256 public giftPool;
    uint256 public totalPaid;
    uint256 public totalDelivered;
    uint256 public soldCount;
    uint256 public feeCredited;
    uint256 public feeDelivered;
    address public expectedOwner;
    address public expectedPending;
    ImdChristmasTree.Outcome public expectedOutcome;
    ImdChristmasTree.Outcome public lastSeenOutcome;
    bool public illegalTransition;
    mapping(uint16 => address) public slotOwner;
    mapping(address => uint256) public bought;
    mapping(address => bool) public entered;
    mapping(address => uint256) public giftContribution;
    mapping(address => uint256) public credit;
    mapping(address => uint256) public paidIn;
    mapping(address => uint256) public refunded;
    address[] public authors;

    // Coverage counters, so a vacuous run is visible.
    uint256 public settlements;
    uint256 public refunds;
    uint256 public refusedClaims;

    constructor() {
        deadline = block.timestamp + 3 days;
        settlementEnd = deadline + 2 days;
        tree = new ImdChristmasTree(BENEFICIARY);
        payeeA = new TogglePayee();
        payeeB = new TogglePayee();
        vm.startPrank(BENEFICIARY);
        tree.setDeadline(deadline);
        tree.setJudge(JUDGE);
        tree.setWinnerSharesBps(shares());
        tree.setSettlementWindow(2 days);
        tree.setFailureRule(ImdChristmasTree.FailureRule.RefundBuyers);
        tree.setJudgingPolicy(sha256("policy"), "ipfs://policy");
        tree.setSlotData(3, sha256("slots v3"));
        tree.launch();
        vm.stopPrank();
        expectedOwner = BENEFICIARY;
        for (uint256 i; i < ACTORS; ++i) {
            vm.deal(actor(i), 100 ether);
        }
    }

    /// Unequal, with zeros in the middle and at the end: the last positive share is index 7.
    function shares() public pure returns (uint16[10] memory s) {
        s = [uint16(2500), 0, 1500, 1234, 0, 766, 2000, 2000, 0, 0];
    }

    function actor(uint256 index) public view returns (address) {
        if (index < 6) return address(uint160(0x3000 + index));
        if (index == 6) return address(payeeA);
        if (index == 7) return address(payeeB);
        return BENEFICIARY;
    }

    function entryCount() external view returns (uint256) {
        return authors.length;
    }

    modifier observe() {
        _;
        ImdChristmasTree.Outcome now_ = tree.outcome();
        if (now_ != lastSeenOutcome && lastSeenOutcome != ImdChristmasTree.Outcome.Pending) illegalTransition = true;
        lastSeenOutcome = now_;
    }

    function purchase(uint8 buyerSeed, uint16 slotSeed, uint8 kindSeed, uint8 refSeed, uint8 wishSeed)
        external
        observe
    {
        address buyer = actor(buyerSeed % ACTORS);
        // A referrer may be nobody, the buyer, an owner, or someone who owns nothing yet.
        address referrer = refSeed % 5 == 0 ? address(0) : actor(refSeed % ACTORS);
        uint16 slot = uint16(slotSeed % SLOTS);
        uint8 kind = kindSeed % 7 + 1;
        uint256 payment = tree.price(kind);
        string memory wish = wishSeed % 3 == 0 ? "" : "paid wish";
        vm.prank(buyer);
        if (block.timestamp >= deadline) {
            vm.expectRevert(ImdChristmasTree.NotOpen.selector);
        } else if (slotOwner[slot] != address(0)) {
            vm.expectRevert(ImdChristmasTree.SlotTaken.selector);
        }
        tree.buy{value: payment}(slot, kind, uint24(slotSeed), wish, referrer);
        if (block.timestamp >= deadline || slotOwner[slot] != address(0)) return;

        bool valid = referrer != address(0) && referrer != buyer && bought[referrer] != 0;
        uint256 gift = payment * (valid ? 60 : 85) / 100;
        if (valid) credit[referrer] += payment * 25 / 100;
        credit[BENEFICIARY] += payment * 15 / 100;
        feeCredited += payment * 15 / 100;
        giftPool += gift;
        giftContribution[buyer] += gift;
        paidIn[buyer] += payment;
        totalPaid += payment;
        slotOwner[slot] = buyer;
        ++bought[buyer];
        ++soldCount;
        if (bytes(wish).length != 0 && !entered[buyer]) _enter(buyer);
    }

    function enter(uint8 seed) external observe {
        address author = actor(seed % ACTORS);
        vm.prank(author);
        if (block.timestamp >= deadline) vm.expectRevert(ImdChristmasTree.NotOpen.selector);
        else if (entered[author]) vm.expectRevert(ImdChristmasTree.AlreadyEntered.selector);
        tree.submitWish("free wish");
        if (block.timestamp < deadline && !entered[author]) _enter(author);
    }

    /// Ten extra free entrants at once, so settlement is reachable in most sequences.
    function crowd(uint8 seed) external observe {
        if (seed % 8 != 0 || block.timestamp >= deadline || authors.length > 3000) return;
        for (uint256 i; i < 10; ++i) {
            address author = address(uint160(0x9000 + authors.length));
            vm.prank(author);
            tree.submitWish("crowd");
            _enter(author);
        }
    }

    function _enter(address author) private {
        entered[author] = true;
        authors.push(author);
    }

    function advance(uint32 seconds_, uint8 mode) external observe {
        uint256 t = block.timestamp;
        uint256 target;
        if (mode % 6 == 0) target = deadline - 1;
        else if (mode % 6 == 1) target = deadline;
        else if (mode % 6 == 2) target = settlementEnd - 1;
        else if (mode % 6 == 3) target = settlementEnd;
        else target = t + bound(seconds_, 0, 1 days);
        if (target > t) vm.warp(target);
    }

    function _settleable() private view returns (bool) {
        return block.timestamp >= deadline && block.timestamp < settlementEnd && authors.length >= 10
            && expectedOutcome == ImdChristmasTree.Outcome.Pending;
    }

    function settle(uint256 seed) external observe {
        uint256 n = authors.length;
        uint256[10] memory ids;
        if (n >= 10) {
            uint256[] memory pool = new uint256[](n);
            for (uint256 i; i < n; ++i) {
                pool[i] = i;
            }
            for (uint256 i; i < 10; ++i) {
                uint256 k = i + uint256(keccak256(abi.encode(seed, i))) % (n - i);
                (pool[i], pool[k]) = (pool[k], pool[i]);
                ids[i] = pool[i];
            }
        } else {
            for (uint256 i; i < 10; ++i) {
                ids[i] = i;
            }
        }
        vm.prank(JUDGE);
        if (!_settleable()) {
            vm.expectRevert(ImdChristmasTree.SettlementUnavailable.selector);
            tree.settle(ids);
            return;
        }
        tree.settle(ids);
        uint16[10] memory s = shares();
        uint256 amount = giftPool;
        uint256 paid;
        for (uint256 i; i < 10; ++i) {
            uint256 payout = i == 7 ? amount - paid : amount * s[i] / 10_000;
            paid += payout;
            credit[authors[ids[i]]] += payout;
        }
        giftPool = 0;
        expectedOutcome = ImdChristmasTree.Outcome.Settled;
        ++settlements;
    }

    function declareShortfall(uint8 seed) external observe {
        if (seed % 8 != 0) return;
        vm.prank(JUDGE);
        if (block.timestamp < deadline || expectedOutcome != ImdChristmasTree.Outcome.Pending) {
            vm.expectRevert(ImdChristmasTree.RefundUnavailable.selector);
            tree.declareShortfall();
            return;
        }
        tree.declareShortfall();
        expectedOutcome = ImdChristmasTree.Outcome.Refunding;
    }

    function refund(uint8 seed) external observe {
        address buyer = actor(seed % ACTORS);
        uint256 amount = giftContribution[buyer];
        bool open = expectedOutcome != ImdChristmasTree.Outcome.Settled && block.timestamp >= deadline
            && (expectedOutcome == ImdChristmasTree.Outcome.Refunding
                || authors.length < 10
                || block.timestamp >= settlementEnd);
        vm.prank(buyer);
        if (!open) vm.expectRevert(ImdChristmasTree.RefundUnavailable.selector);
        else if (amount == 0) vm.expectRevert(ImdChristmasTree.NothingToClaim.selector);
        tree.refund();
        if (!open || amount == 0) return;
        giftContribution[buyer] = 0;
        giftPool -= amount;
        credit[buyer] += amount;
        refunded[buyer] += amount;
        expectedOutcome = ImdChristmasTree.Outcome.Refunding;
        ++refunds;
    }

    function claim(uint8 seed) external observe {
        // Crowd entrants can win too; claim for one of them sometimes.
        address account = seed % 4 == 0 && authors.length != 0 ? authors[seed % authors.length] : actor(seed % ACTORS);
        uint256 amount = credit[account];
        bool refuses =
            (account == address(payeeA) && !payeeA.accepting()) || (account == address(payeeB) && !payeeB.accepting());
        uint256 before = account.balance;
        vm.prank(account);
        if (amount == 0) vm.expectRevert(ImdChristmasTree.NothingToClaim.selector);
        else if (refuses) vm.expectRevert(ImdChristmasTree.TransferFailed.selector);
        tree.claim();
        if (amount == 0) return;
        if (refuses) {
            ++refusedClaims;
            return;
        }
        assertEq(account.balance - before, amount);
        credit[account] = 0;
        totalDelivered += amount;
        if (account == BENEFICIARY) feeDelivered += amount;
    }

    function togglePayee(uint8 seed) external observe {
        TogglePayee payee = seed % 2 == 0 ? payeeA : payeeB;
        payee.setAccepting(!payee.accepting());
    }

    function handOver(uint8 seed, bool accept) external observe {
        address next = actor(seed % ACTORS);
        if (accept && expectedPending != address(0)) {
            vm.prank(expectedPending);
            tree.acceptOwnership();
            expectedOwner = expectedPending;
            expectedPending = address(0);
            return;
        }
        vm.prank(expectedOwner);
        tree.transferOwnership(next);
        expectedPending = next;
    }

    /// Anyone, including the owner, tries to reconfigure or settle after launch.
    function meddle(uint8 seed) external observe {
        address caller = seed % 3 == 0 ? expectedOwner : actor(seed % ACTORS);
        uint16[10] memory equal;
        for (uint256 i; i < 10; ++i) {
            equal[i] = 1000;
        }
        bytes4 configError =
            caller == expectedOwner ? ImdChristmasTree.Frozen.selector : ImdChristmasTree.Unauthorized.selector;
        vm.prank(caller);
        vm.expectRevert(configError);
        tree.setJudge(caller == JUDGE ? actor(0) : caller);
        vm.prank(caller);
        vm.expectRevert(configError);
        tree.setWinnerSharesBps(equal);
        vm.prank(caller);
        vm.expectRevert(configError);
        tree.setDeadline(block.timestamp + 1);
        vm.prank(caller);
        vm.expectRevert(configError);
        tree.launch();
        uint256[10] memory ids;
        vm.prank(caller);
        vm.expectRevert(ImdChristmasTree.Unauthorized.selector);
        tree.settle(ids);
        vm.prank(caller);
        vm.expectRevert(ImdChristmasTree.Unauthorized.selector);
        tree.declareShortfall();
    }
}

contract TreeLifecycleInvariantTest is Test {
    LifecycleHandler handler;
    ImdChristmasTree tree;

    function setUp() public {
        handler = new LifecycleHandler();
        tree = handler.tree();
        bytes4[] memory selectors = new bytes4[](12);
        selectors[0] = handler.purchase.selector;
        selectors[1] = handler.enter.selector;
        selectors[2] = handler.crowd.selector;
        selectors[3] = handler.advance.selector;
        selectors[4] = handler.settle.selector;
        selectors[5] = handler.declareShortfall.selector;
        selectors[6] = handler.refund.selector;
        selectors[7] = handler.claim.selector;
        selectors[8] = handler.togglePayee.selector;
        selectors[9] = handler.handOver.selector;
        selectors[10] = handler.meddle.selector;
        selectors[11] = handler.purchase.selector; // purchases twice as often
        targetSelector(FuzzSelector(address(handler), selectors));
        targetContract(address(handler));
    }

    /// The contract holds exactly what it owes: the outstanding gift pool plus every pull credit.
    /// forge-config: default.invariant.runs = 64
    /// forge-config: default.invariant.depth = 120
    /// forge-config: default.invariant.fail-on-revert = true
    function invariant_balanceEqualsLiabilities() public view {
        assertEq(address(tree).balance, tree.treasury() + tree.totalClaimable());
        assertEq(address(tree).balance + handler.totalDelivered(), handler.totalPaid());
        assertEq(tree.treasury(), handler.giftPool());
    }

    /// Every account's credit and gift contribution match the model; the totals add up.
    /// forge-config: default.invariant.runs = 64
    /// forge-config: default.invariant.depth = 120
    /// forge-config: default.invariant.fail-on-revert = true
    function invariant_accountsMatchModel() public view {
        uint256 credits;
        uint256 contributions;
        for (uint256 i; i < handler.ACTORS(); ++i) {
            address account = handler.actor(i);
            assertEq(tree.claimable(account), handler.credit(account));
            assertEq(tree.treasuryContribution(account), handler.giftContribution(account));
            assertEq(tree.hasWish(account), handler.entered(account));
            assertEq(tree.slotsOf(account).length, handler.bought(account));
            // A refund never returns more than the buyer paid in.
            assertLe(handler.refunded(account), handler.paidIn(account));
            credits += tree.claimable(account);
            contributions += tree.treasuryContribution(account);
        }
        uint256 n = handler.entryCount();
        for (uint256 i; i < n; ++i) {
            address author = handler.authors(i);
            if (uint160(author) >= 0x9000 && uint160(author) < 0xA000) {
                assertEq(tree.claimable(author), handler.credit(author));
                credits += tree.claimable(author);
            }
        }
        assertEq(tree.totalClaimable(), credits);
        if (tree.outcome() == ImdChristmasTree.Outcome.Settled) assertEq(tree.treasury(), 0);
        else assertEq(tree.treasury(), contributions);
    }

    /// The beneficiary's credit is exactly 15% of sales plus referral credit, never the gift pool.
    /// forge-config: default.invariant.runs = 64
    /// forge-config: default.invariant.depth = 120
    /// forge-config: default.invariant.fail-on-revert = true
    function invariant_feeIsFifteenPercentOfSales() public view {
        assertEq(handler.feeCredited() * 100, handler.totalPaid() * 15);
        assertGe(tree.claimable(handler.BENEFICIARY()) + handler.feeDelivered(), handler.feeCredited());
    }

    /// Outcomes only move Pending -> Settled or Pending -> Refunding, and never back.
    /// forge-config: default.invariant.runs = 64
    /// forge-config: default.invariant.depth = 120
    /// forge-config: default.invariant.fail-on-revert = true
    function invariant_outcomeIsMonotonic() public view {
        assertFalse(handler.illegalTransition());
        assertEq(uint256(tree.outcome()), uint256(handler.expectedOutcome()));
        if (tree.outcome() == ImdChristmasTree.Outcome.Settled) assertFalse(tree.refundsAvailable());
        if (tree.outcome() == ImdChristmasTree.Outcome.Refunding) assertTrue(tree.refundsAvailable());
    }

    /// Launch configuration and slot ownership never change; ownership follows the two-step handover.
    /// forge-config: default.invariant.runs = 64
    /// forge-config: default.invariant.depth = 120
    /// forge-config: default.invariant.fail-on-revert = true
    function invariant_frozenConfigurationAndSlots() public view {
        assertTrue(tree.launched());
        assertEq(tree.deadline(), handler.deadline());
        assertEq(tree.settlementEnd(), handler.settlementEnd());
        assertEq(tree.judge(), handler.JUDGE());
        assertEq(tree.feeBeneficiary(), handler.BENEFICIARY());
        uint16[10] memory s = handler.shares();
        for (uint256 i; i < 10; ++i) {
            assertEq(tree.winnerSharesBps(i), s[i]);
        }
        (uint16 version, bytes32 digest) = tree.slotData();
        assertEq(version, 3);
        assertEq(digest, sha256("slots v3"));
        assertEq(tree.judgingPolicySha256(), sha256("policy"));
        assertEq(tree.owner(), handler.expectedOwner());
        assertEq(tree.pendingOwner(), handler.expectedPending());
        assertEq(tree.ornamentCount(), handler.soldCount());
        assertEq(tree.wishCount(), handler.entryCount());
        for (uint16 slot; slot < handler.SLOTS(); ++slot) {
            (address holder,,, uint16 stored,) = tree.ornaments(slot);
            assertEq(holder, handler.slotOwner(slot));
            if (holder != address(0)) assertEq(stored, slot);
        }
    }
}
