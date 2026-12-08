// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "forge-std/Test.sol";
import {ImdChristmasTree} from "../../src/ImdChristmasTree.sol";

/// @notice Adversarial unit and property tests: every role check, every boundary of the sales,
/// settlement and refund windows, and the split and settlement arithmetic at its edges.
contract TreeFailurePathsTest is Test {
    address constant OWNER = 0x48E4E74fE1d0c14404cEB57B9fec5b21329C6ec9;
    uint256 constant START = 1_800_000_000;
    uint256 constant WINDOW = 7 days;

    ImdChristmasTree tree;
    address judge = makeAddr("judge");
    address stranger = makeAddr("stranger");
    address alice = makeAddr("alice");
    address bob = makeAddr("bob");
    uint256 deadline;

    function setUp() public {
        vm.warp(START);
        tree = new ImdChristmasTree(OWNER);
        deadline = START + 30 days;
        vm.deal(alice, 10 ether);
        vm.deal(bob, 10 ether);
        vm.deal(stranger, 10 ether);
    }

    // ------------------------------------------------------------------ helpers

    function _equalShares() internal pure returns (uint16[10] memory shares) {
        for (uint256 i; i < 10; ++i) {
            shares[i] = 1000;
        }
    }

    function _configure(uint16[10] memory shares) internal {
        vm.startPrank(OWNER);
        tree.setDeadline(deadline);
        tree.setJudge(judge);
        tree.setWinnerSharesBps(shares);
        tree.setSettlementWindow(WINDOW);
        tree.setFailureRule(ImdChristmasTree.FailureRule.RefundBuyers);
        tree.setJudgingPolicy(sha256("rules"), "ipfs://rules");
        tree.setSlotData(1, sha256("slots"));
        vm.stopPrank();
    }

    function _launch() internal {
        _launch(_equalShares());
    }

    function _launch(uint16[10] memory shares) internal {
        _configure(shares);
        vm.prank(OWNER);
        tree.launch();
    }

    function _author(uint256 i) internal pure returns (address) {
        return address(uint160(0xA000 + i));
    }

    function _freeWishes(uint256 count) internal {
        for (uint256 i; i < count; ++i) {
            vm.prank(_author(i));
            tree.submitWish("wish");
        }
    }

    function _firstTen() internal pure returns (uint256[10] memory ids) {
        for (uint256 i; i < 10; ++i) {
            ids[i] = i;
        }
    }

    function _solvent() internal view {
        assertEq(address(tree).balance, tree.treasury() + tree.totalClaimable(), "balance != liabilities");
    }

    // ------------------------------------------------------------------ roles

    function testEveryConfigurationCallIsOwnerOnly() public {
        uint16[10] memory shares = _equalShares();
        bytes32 digest = sha256("x");
        address[3] memory callers = [stranger, judge, address(tree)];
        for (uint256 i; i < callers.length; ++i) {
            vm.startPrank(callers[i]);
            vm.expectRevert(ImdChristmasTree.Unauthorized.selector);
            tree.setDeadline(deadline);
            vm.expectRevert(ImdChristmasTree.Unauthorized.selector);
            tree.setJudge(judge);
            vm.expectRevert(ImdChristmasTree.Unauthorized.selector);
            tree.setWinnerSharesBps(shares);
            vm.expectRevert(ImdChristmasTree.Unauthorized.selector);
            tree.setSettlementWindow(WINDOW);
            vm.expectRevert(ImdChristmasTree.Unauthorized.selector);
            tree.setFailureRule(ImdChristmasTree.FailureRule.RefundBuyers);
            vm.expectRevert(ImdChristmasTree.Unauthorized.selector);
            tree.setJudgingPolicy(digest, "");
            vm.expectRevert(ImdChristmasTree.Unauthorized.selector);
            tree.setSlotData(1, digest);
            vm.expectRevert(ImdChristmasTree.Unauthorized.selector);
            tree.launch();
            vm.expectRevert(ImdChristmasTree.Unauthorized.selector);
            tree.transferOwnership(callers[i]);
            vm.stopPrank();
        }
        // Nothing changed.
        assertEq(tree.deadline(), 0);
        assertEq(tree.judge(), address(0));
        assertEq(tree.settlementWindow(), 0);
        assertFalse(tree.failureRuleConfigured());
        assertEq(tree.judgingPolicySha256(), bytes32(0));
        assertEq(tree.slotDataVersion(), 0);
        assertEq(tree.pendingOwner(), address(0));
        assertFalse(tree.launched());
    }

    function testPreviousOwnerLosesConfigurationRightsButKeepsFeeCredit() public {
        address next = makeAddr("next owner");
        vm.prank(OWNER);
        tree.transferOwnership(next);
        // Nomination alone moves nothing: the nominee has no power, the owner still has all.
        vm.prank(next);
        vm.expectRevert(ImdChristmasTree.Unauthorized.selector);
        tree.setDeadline(deadline);
        vm.prank(next);
        tree.acceptOwnership();
        assertEq(tree.owner(), next);
        assertEq(tree.pendingOwner(), address(0));

        vm.prank(OWNER);
        vm.expectRevert(ImdChristmasTree.Unauthorized.selector);
        tree.setDeadline(deadline);
        vm.prank(OWNER);
        vm.expectRevert(ImdChristmasTree.Unauthorized.selector);
        tree.transferOwnership(OWNER);

        // A second accept by the same address is refused: the nomination was consumed.
        vm.prank(next);
        vm.expectRevert(ImdChristmasTree.Unauthorized.selector);
        tree.acceptOwnership();
        assertEq(tree.feeBeneficiary(), OWNER);
    }

    function testOwnershipTransferEdgeCases() public {
        vm.prank(OWNER);
        vm.expectRevert(ImdChristmasTree.InvalidAddress.selector);
        tree.transferOwnership(address(0));

        // Accepting with no nomination is refused for everyone.
        vm.prank(stranger);
        vm.expectRevert(ImdChristmasTree.Unauthorized.selector);
        tree.acceptOwnership();

        vm.expectEmit(true, true, false, false, address(tree));
        emit ImdChristmasTree.OwnershipTransferStarted(OWNER, alice);
        vm.prank(OWNER);
        tree.transferOwnership(alice);
        // A later nomination replaces the earlier one.
        vm.prank(OWNER);
        tree.transferOwnership(bob);
        vm.prank(alice);
        vm.expectRevert(ImdChristmasTree.Unauthorized.selector);
        tree.acceptOwnership();

        // The owner withdraws a nomination by nominating itself, then accepting.
        vm.prank(OWNER);
        tree.transferOwnership(OWNER);
        vm.prank(bob);
        vm.expectRevert(ImdChristmasTree.Unauthorized.selector);
        tree.acceptOwnership();
        vm.expectEmit(true, true, false, false, address(tree));
        emit ImdChristmasTree.OwnershipTransferred(OWNER, OWNER);
        vm.prank(OWNER);
        tree.acceptOwnership();
        assertEq(tree.owner(), OWNER);
        assertEq(tree.pendingOwner(), address(0));
    }

    function testOwnershipChangesAfterLaunchMoveNeitherFeesNorJudge() public {
        _launch();
        vm.prank(OWNER);
        tree.transferOwnership(judge);
        vm.prank(judge);
        tree.acceptOwnership();
        assertEq(tree.owner(), judge);
        assertEq(tree.judge(), judge);
        // The new owner still cannot reconfigure anything.
        vm.startPrank(judge);
        vm.expectRevert(ImdChristmasTree.Frozen.selector);
        tree.setJudge(stranger);
        vm.expectRevert(ImdChristmasTree.Frozen.selector);
        tree.setDeadline(deadline + 1);
        vm.stopPrank();
        vm.prank(alice);
        tree.buy{value: 0.02 ether}(0, 7, 0, "", address(0));
        assertEq(tree.claimable(OWNER), 0.003 ether);
        assertEq(tree.claimable(judge), 0);
    }

    function testOutOfRangeFailureRuleIsRejectedByTheDecoder() public {
        vm.prank(OWNER);
        (bool ok,) = address(tree).call(abi.encodeWithSelector(tree.setFailureRule.selector, uint256(2)));
        assertFalse(ok);
        assertFalse(tree.failureRuleConfigured());
    }

    function testJudgeCannotBePendingOwner() public {
        vm.startPrank(OWNER);
        tree.transferOwnership(alice);
        vm.expectRevert(ImdChristmasTree.InvalidConfiguration.selector);
        tree.setJudge(alice);
        vm.stopPrank();
    }

    function testFuzzWinnerSharesMustSumToTenThousand(uint16[10] memory shares) public {
        uint256 sum;
        for (uint256 i; i < 10; ++i) {
            sum += shares[i];
        }
        vm.prank(OWNER);
        if (sum != 10_000) {
            vm.expectRevert(ImdChristmasTree.InvalidConfiguration.selector);
            tree.setWinnerSharesBps(shares);
        } else {
            tree.setWinnerSharesBps(shares);
        }
    }

    function testWinnerSharesRejectNearMissesAndUint16Wrap() public {
        uint16[10] memory shares = _equalShares();
        shares[9] = 999;
        vm.startPrank(OWNER);
        vm.expectRevert(ImdChristmasTree.InvalidConfiguration.selector);
        tree.setWinnerSharesBps(shares);
        shares[9] = 1001;
        vm.expectRevert(ImdChristmasTree.InvalidConfiguration.selector);
        tree.setWinnerSharesBps(shares);
        // Large entries summed in uint256 do not wrap around to 10,000.
        uint16[10] memory wrap;
        wrap[0] = type(uint16).max;
        wrap[1] = uint16((uint256(10_000) + 65_536 - 65_535) % 65_536);
        vm.expectRevert(ImdChristmasTree.InvalidConfiguration.selector);
        tree.setWinnerSharesBps(wrap);
        vm.stopPrank();
    }

    // ------------------------------------------------------------------ the sales window

    function testSalesClosedBeforeLaunchEvenWithEveryValueSet() public {
        _configure(_equalShares());
        vm.startPrank(alice);
        vm.expectRevert(ImdChristmasTree.NotOpen.selector);
        tree.buy{value: 0.001 ether}(0, 1, 0, "w", address(0));
        vm.expectRevert(ImdChristmasTree.NotOpen.selector);
        tree.submitWish("w");
        vm.stopPrank();
        assertFalse(tree.refundsAvailable());
    }

    function testSalesOpenUntilTheLastSecondBeforeTheDeadline() public {
        _launch();
        vm.warp(deadline - 1);
        vm.prank(alice);
        tree.buy{value: 0.001 ether}(0, 1, 0, "", address(0));
        vm.prank(bob);
        tree.submitWish("just in time");
        vm.warp(deadline);
        vm.prank(alice);
        vm.expectRevert(ImdChristmasTree.NotOpen.selector);
        tree.buy{value: 0.001 ether}(1, 1, 0, "", address(0));
        vm.prank(alice);
        vm.expectRevert(ImdChristmasTree.NotOpen.selector);
        tree.submitWish("late");
        // Closed checks precede every input check.
        vm.prank(alice);
        vm.expectRevert(ImdChristmasTree.NotOpen.selector);
        tree.buy(65_535, 0, 0, "", address(0));
        assertEq(tree.ornamentCount(), 1);
        assertEq(tree.wishCount(), 1);
    }

    function testPlainEtherAndUnknownSelectorsAreRefused() public {
        _launch();
        (bool ok,) = address(tree).call{value: 1 ether}("");
        assertFalse(ok);
        (ok,) = address(tree).call{value: 1 ether}(hex"deadbeef");
        assertFalse(ok);
        // Non-payable functions refuse value.
        vm.prank(alice);
        (ok,) = address(tree).call{value: 1}(abi.encodeCall(tree.submitWish, ("w")));
        assertFalse(ok);
        assertEq(address(tree).balance, 0);
    }

    // ------------------------------------------------------------------ purchase inputs

    function testFuzzInvalidKindReverts(uint8 seed, uint256 value) public {
        _launch();
        uint8 kind = seed % 2 == 0 ? 0 : uint8(bound(seed, 8, 255));
        value = bound(value, 0, 1 ether);
        vm.prank(alice);
        vm.expectRevert(ImdChristmasTree.InvalidKind.selector);
        tree.buy{value: value}(0, kind, 0, "", address(0));
        vm.expectRevert(ImdChristmasTree.InvalidKind.selector);
        tree.price(kind);
    }

    function testFuzzWrongPriceReverts(uint8 kind, uint256 value) public {
        _launch();
        kind = uint8(bound(kind, 1, 7));
        value = bound(value, 0, 5 ether);
        if (value == tree.price(kind)) value += 1;
        vm.prank(alice);
        vm.expectRevert(ImdChristmasTree.WrongPrice.selector);
        tree.buy{value: value}(0, kind, 0, "", address(0));
        assertEq(address(tree).balance, 0);
    }

    function testFuzzSlotOutsideTheTreeReverts(uint16 slot) public {
        _launch();
        slot = uint16(bound(slot, 10_000, type(uint16).max));
        vm.prank(alice);
        vm.expectRevert(ImdChristmasTree.InvalidSlot.selector);
        tree.buy{value: 0.001 ether}(slot, 1, 0, "", address(0));
    }

    function testFuzzWishLengthLimit(uint256 length) public {
        _launch();
        length = bound(length, 0, 600);
        string memory wish = string(new bytes(length));
        vm.prank(alice);
        if (length == 0) vm.expectRevert(ImdChristmasTree.EmptyWish.selector);
        else if (length > 280) vm.expectRevert(ImdChristmasTree.WishTooLong.selector);
        tree.submitWish(wish);
        assertEq(tree.hasWish(alice), length != 0 && length <= 280);

        vm.prank(bob);
        if (length > 280) vm.expectRevert(ImdChristmasTree.WishTooLong.selector);
        tree.buy{value: 0.001 ether}(1, 1, 0, wish, address(0));
        assertEq(tree.hasWish(bob), length != 0 && length <= 280);
    }

    function testSameSlotTwiceInARowIsRefusedEvenForTheOwner() public {
        _launch();
        vm.startPrank(alice);
        tree.buy{value: 0.001 ether}(9999, 1, 0, "", address(0));
        vm.expectRevert(ImdChristmasTree.SlotTaken.selector);
        tree.buy{value: 0.02 ether}(9999, 7, 0xffffff, "", address(0));
        vm.stopPrank();
        (address holder, uint8 kind, uint24 color, uint16 slot,) = tree.ornaments(9999);
        assertEq(holder, alice);
        assertEq(kind, 1);
        assertEq(color, 0);
        assertEq(slot, 9999);
    }

    function testPurchaseEventsAndEntry() public {
        _launch();
        vm.expectEmit(true, true, true, true, address(tree));
        emit ImdChristmasTree.OrnamentBought(5, alice, 2, 0xabcdef, "hello", address(0));
        vm.expectEmit(true, true, false, true, address(tree));
        emit ImdChristmasTree.WishSubmitted(0, alice, "hello");
        vm.prank(alice);
        // Alice names bob, who owns nothing: the event reports no referrer.
        tree.buy{value: 0.002 ether}(5, 2, 0xabcdef, "hello", bob);

        // Bob names alice, an owner: kept. His purchase wish becomes his entry.
        vm.expectEmit(true, true, true, true, address(tree));
        emit ImdChristmasTree.OrnamentBought(6, bob, 1, 0, "bob", alice);
        vm.prank(bob);
        tree.buy{value: 0.001 ether}(6, 1, 0, "bob", alice);
        assertEq(tree.wishCount(), 2);

        // A second purchase wish is stored on the ornament only, not as a second entry.
        vm.recordLogs();
        vm.prank(bob);
        tree.buy{value: 0.001 ether}(7, 1, 0, "second", alice);
        assertEq(vm.getRecordedLogs().length, 1);
        assertEq(tree.wishCount(), 2);
        (,,,, string memory stored) = tree.ornaments(7);
        assertEq(stored, "second");
        vm.prank(bob);
        vm.expectRevert(ImdChristmasTree.AlreadyEntered.selector);
        tree.submitWish("third");
    }

    function testEmptyPurchaseWishLeavesTheFreeEntryAvailable() public {
        _launch();
        vm.prank(alice);
        tree.buy{value: 0.001 ether}(0, 1, 0, "", address(0));
        assertFalse(tree.hasWish(alice));
        vm.prank(alice);
        tree.submitWish("free");
        assertTrue(tree.hasWish(alice));
        assertEq(tree.wishCount(), 1);
    }

    function testReferrerWithOnlyAFreeWishIsIneligible() public {
        _launch();
        vm.prank(alice);
        tree.submitWish("no ornament");
        vm.prank(bob);
        tree.buy{value: 0.02 ether}(0, 7, 0, "", alice);
        assertEq(tree.claimable(alice), 0);
        assertEq(tree.treasuryContribution(bob), 0.017 ether);
    }

    function testFeeBeneficiaryOwningAnOrnamentIsAnEligibleReferrer() public {
        _launch();
        vm.deal(OWNER, 1 ether);
        vm.prank(OWNER);
        tree.buy{value: 0.001 ether}(0, 1, 0, "", address(0));
        vm.prank(bob);
        tree.buy{value: 0.02 ether}(1, 7, 0, "", OWNER);
        // 15% of both purchases plus 25% of bob's.
        assertEq(tree.claimable(OWNER), 0.00015 ether + 0.003 ether + 0.005 ether);
        _solvent();
    }

    /// Every price, with and without a valid referral: the three parts add to the payment exactly.
    function testFuzzSplitConservesEveryPayment(uint8 kind, bool referred, uint16 slot) public {
        _launch();
        kind = uint8(bound(kind, 1, 7));
        slot = uint16(bound(slot, 1, 9999));
        vm.prank(alice);
        tree.buy{value: 0.001 ether}(0, 1, 0, "", address(0));
        uint256 treasuryBefore = tree.treasury();
        uint256 creditsBefore = tree.totalClaimable();
        uint256 aliceBefore = tree.claimable(alice);
        uint256 feeBefore = tree.claimable(OWNER);
        uint256 payment = tree.price(kind);

        vm.prank(bob);
        tree.buy{value: payment}(slot, kind, 0, "", referred ? alice : address(0));

        uint256 gift = tree.treasury() - treasuryBefore;
        uint256 referral = tree.claimable(alice) - aliceBefore;
        uint256 fee = tree.claimable(OWNER) - feeBefore;
        assertEq(gift + referral + fee, payment);
        assertEq(tree.totalClaimable() - creditsBefore, referral + fee);
        assertEq(fee * 100, payment * 15);
        assertEq(referral * 100, referred ? payment * 25 : 0);
        assertEq(gift * 100, payment * (referred ? 60 : 85));
        assertEq(tree.treasuryContribution(bob), gift);
        _solvent();
    }

    // ------------------------------------------------------------------ settlement

    function testSettleRefusedBeforeLaunchAndBeforeDeadline() public {
        _configure(_equalShares());
        vm.warp(deadline);
        vm.prank(judge);
        vm.expectRevert(ImdChristmasTree.SettlementUnavailable.selector);
        tree.settle(_firstTen());

        vm.warp(START);
        vm.prank(OWNER);
        tree.launch();
        _freeWishes(10);
        vm.warp(deadline - 1);
        vm.prank(judge);
        vm.expectRevert(ImdChristmasTree.SettlementUnavailable.selector);
        tree.settle(_firstTen());
        // The role check comes first.
        vm.prank(stranger);
        vm.expectRevert(ImdChristmasTree.Unauthorized.selector);
        tree.settle(_firstTen());
    }

    function testFuzzDuplicateAtAnyPairOfPositionsIsRefused(uint8 i, uint8 j) public {
        _launch();
        _freeWishes(12);
        vm.warp(deadline);
        i = uint8(bound(i, 0, 9));
        j = uint8(bound(j, 0, 9));
        vm.assume(i != j);
        uint256[10] memory ids = _firstTen();
        ids[j] = ids[i];
        vm.prank(judge);
        vm.expectRevert(ImdChristmasTree.DuplicateWish.selector);
        tree.settle(ids);
        assertEq(uint256(tree.outcome()), uint256(ImdChristmasTree.Outcome.Pending));
    }

    function testFuzzOutOfRangeIdAtAnyPositionIsRefused(uint8 position, uint256 id) public {
        _launch();
        _freeWishes(11);
        vm.warp(deadline);
        position = uint8(bound(position, 0, 9));
        id = bound(id, 11, type(uint256).max);
        uint256[10] memory ids = _firstTen();
        ids[position] = id;
        vm.prank(judge);
        vm.expectRevert(ImdChristmasTree.InvalidWishId.selector);
        tree.settle(ids);
    }

    /// Random shares, a random choice and order of ten distinct entries out of up to thirty, and a
    /// random gift pool: the pool is paid out exactly, each winner gets its share rounded down, and
    /// only the last positive share takes the rounding dust (under ten wei).
    /// forge-config: default.fuzz.runs = 512
    function testFuzzSettlementPaysThePoolExactly(uint256 shareSeed, uint256 pickSeed, uint8 entries, uint8 sales)
        public
    {
        uint16[10] memory shares;
        uint256 left = 10_000;
        for (uint256 i; i < 9; ++i) {
            uint256 roll = uint256(keccak256(abi.encode(shareSeed, i)));
            // Zero shares often, so the last positive share moves around.
            shares[i] = roll % 3 == 0 ? 0 : uint16(bound(roll >> 8, 0, left));
            left -= shares[i];
        }
        shares[9] = uint16(left);
        _launch(shares);

        uint256 count = bound(entries, 10, 30);
        _freeWishes(count);
        sales = uint8(bound(sales, 1, 40));
        for (uint256 s; s < sales; ++s) {
            uint8 kind = uint8(uint256(keccak256(abi.encode(pickSeed, "kind", s))) % 7 + 1);
            vm.prank(alice);
            tree.buy{value: tree.price(kind)}(uint16(s), kind, 0, "", address(0));
        }

        uint256[] memory pool = new uint256[](count);
        for (uint256 i; i < count; ++i) {
            pool[i] = i;
        }
        uint256[10] memory ids;
        for (uint256 i; i < 10; ++i) {
            uint256 k = i + uint256(keccak256(abi.encode(pickSeed, i))) % (count - i);
            (pool[i], pool[k]) = (pool[k], pool[i]);
            ids[i] = pool[i];
        }

        uint256 amount = tree.treasury();
        uint256 lastPositive;
        for (uint256 i; i < 10; ++i) {
            if (shares[i] != 0) lastPositive = i;
        }
        vm.warp(deadline);
        vm.expectEmit(false, false, false, true, address(tree));
        emit ImdChristmasTree.Settled(ids, amount);
        vm.prank(judge);
        tree.settle(ids);

        uint256 paid;
        for (uint256 i; i < 10; ++i) {
            uint256 got = tree.claimable(_author(ids[i]));
            uint256 floorShare = amount * shares[i] / 10_000;
            if (i == lastPositive) {
                assertGe(got, floorShare);
                assertLt(got - floorShare, 10);
            } else {
                assertEq(got, floorShare);
            }
            paid += got;
        }
        assertEq(paid, amount);
        assertEq(tree.treasury(), 0);
        // Authors not chosen receive nothing.
        for (uint256 i = 10; i < count; ++i) {
            assertEq(tree.claimable(_author(pool[i])), 0);
        }
        _solvent();
    }

    function testSettleWithAnEmptyPoolStillClosesTheRound() public {
        _launch();
        _freeWishes(10);
        vm.warp(deadline);
        vm.prank(judge);
        tree.settle(_firstTen());
        assertEq(uint256(tree.outcome()), uint256(ImdChristmasTree.Outcome.Settled));
        assertEq(tree.totalClaimable(), 0);
        vm.warp(deadline + WINDOW * 10);
        assertFalse(tree.refundsAvailable());
    }

    function testWinnerAlsoBuyerCannotRefundAfterSettlement() public {
        _launch();
        vm.deal(_author(0), 1 ether);
        vm.prank(_author(0));
        tree.buy{value: 0.02 ether}(0, 7, 0, "paid entry", address(0));
        for (uint256 i = 1; i < 10; ++i) {
            vm.prank(_author(i));
            tree.submitWish("w");
        }
        vm.warp(deadline);
        vm.prank(judge);
        tree.settle(_firstTen());
        uint256 credit = tree.claimable(_author(0));
        assertEq(credit, 0.0017 ether);
        vm.warp(deadline + WINDOW);
        vm.prank(_author(0));
        vm.expectRevert(ImdChristmasTree.RefundUnavailable.selector);
        tree.refund();
        assertEq(tree.treasuryContribution(_author(0)), 0.017 ether);
        assertEq(tree.claimable(_author(0)), credit);
        _solvent();
    }

    // ------------------------------------------------------------------ refunds

    function testRefundClosedBeforeLaunchAndBeforeDeadline() public {
        vm.prank(alice);
        vm.expectRevert(ImdChristmasTree.RefundUnavailable.selector);
        tree.refund();
        _launch();
        vm.prank(alice);
        tree.buy{value: 0.001 ether}(0, 1, 0, "", address(0));
        vm.warp(deadline - 1);
        vm.prank(alice);
        vm.expectRevert(ImdChristmasTree.RefundUnavailable.selector);
        tree.refund();
    }

    /// A refund returns the gift contribution only: not the fee, and not referral credit already
    /// earned, which stays claimable separately.
    function testRefundIsTheGiftContributionOnly() public {
        _launch();
        vm.prank(alice);
        tree.buy{value: 0.02 ether}(0, 7, 0, "", address(0)); // 0.017 to gifts
        vm.prank(bob);
        tree.buy{value: 0.012 ether}(1, 6, 0, "", alice); // 0.0072 to gifts, 0.003 to alice
        vm.prank(bob);
        tree.buy{value: 0.008 ether}(2, 5, 0, "", alice); // 0.0048 to gifts, 0.002 to alice
        vm.warp(deadline); // fewer than ten entries: refunds open
        vm.expectEmit(true, false, false, true, address(tree));
        emit ImdChristmasTree.RefundCredited(alice, 0.017 ether);
        vm.prank(alice);
        tree.refund();
        assertEq(tree.claimable(alice), 0.017 ether + 0.005 ether);
        vm.prank(bob);
        tree.refund();
        assertEq(tree.claimable(bob), 0.012 ether);
        assertEq(tree.treasury(), 0);
        assertEq(tree.claimable(OWNER), 0.006 ether);
        // Free entrants and strangers have nothing to refund.
        vm.prank(stranger);
        vm.expectRevert(ImdChristmasTree.NothingToClaim.selector);
        tree.refund();
        // Every participant and the beneficiary claim; nothing is left.
        uint256 before = alice.balance;
        vm.expectEmit(true, false, false, true, address(tree));
        emit ImdChristmasTree.Claimed(alice, 0.022 ether);
        vm.prank(alice);
        tree.claim();
        assertEq(alice.balance - before, 0.022 ether);
        vm.prank(bob);
        tree.claim();
        vm.prank(OWNER);
        tree.claim();
        assertEq(address(tree).balance, 0);
        _solvent();
    }

    function testFirstRefundEmitsRefundingStartedOnce() public {
        _launch();
        vm.prank(alice);
        tree.buy{value: 0.001 ether}(0, 1, 0, "", address(0));
        vm.prank(bob);
        tree.buy{value: 0.001 ether}(1, 1, 0, "", address(0));
        vm.warp(deadline);
        vm.expectEmit(false, false, false, false, address(tree));
        emit ImdChristmasTree.RefundingStarted();
        vm.prank(alice);
        tree.refund();
        vm.recordLogs();
        vm.prank(bob);
        tree.refund();
        assertEq(vm.getRecordedLogs().length, 1); // RefundCredited only
        // The judge can no longer settle or declare, even with ten entries later impossible.
        vm.prank(judge);
        vm.expectRevert(ImdChristmasTree.RefundUnavailable.selector);
        tree.declareShortfall();
    }

    // ------------------------------------------------------------------ no owner sweep

    /// The owner's only way to receive ETH is its own fee credit: 15% of sales.
    function testOwnerReceivesOnlyTheFeeCredit() public {
        _launch();
        for (uint256 i; i < 10; ++i) {
            address buyer = _author(i);
            vm.deal(buyer, 1 ether);
            vm.prank(buyer);
            tree.buy{value: 0.02 ether}(uint16(i), 7, 0, "w", i == 0 ? address(0) : _author(0));
        }
        uint256 before = OWNER.balance;
        vm.prank(OWNER);
        tree.claim();
        assertEq(OWNER.balance - before, 0.03 ether);
        vm.prank(OWNER);
        vm.expectRevert(ImdChristmasTree.NothingToClaim.selector);
        tree.claim();
        vm.prank(OWNER);
        vm.expectRevert(ImdChristmasTree.RefundUnavailable.selector);
        tree.refund();
        vm.warp(deadline + WINDOW); // timeout: refunds open, but the owner contributed nothing
        vm.prank(OWNER);
        vm.expectRevert(ImdChristmasTree.NothingToClaim.selector);
        tree.refund();
        vm.prank(OWNER);
        vm.expectRevert(ImdChristmasTree.Unauthorized.selector);
        tree.settle(_firstTen());
        assertEq(address(tree).balance, tree.treasury() + tree.totalClaimable());
        assertEq(tree.treasury(), 0.017 ether + 9 * 0.012 ether);
    }

    // ------------------------------------------------------------------ views

    function testFuzzPagesNeverOverrunOrSkip(uint8 sold, uint256 start, uint256 count) public {
        _launch();
        sold = uint8(bound(sold, 0, 25));
        for (uint256 i; i < sold; ++i) {
            vm.prank(alice);
            tree.buy{value: 0.001 ether}(uint16(9999 - i), 1, uint24(i), "", address(0));
        }
        start = bound(start, 0, 40);
        count = bound(count, 0, type(uint256).max);
        ImdChristmasTree.Ornament[] memory page = tree.ornamentsPage(start, count);
        uint256 expected = start >= sold ? 0 : (count < sold - start ? count : sold - start);
        assertEq(page.length, expected);
        for (uint256 i; i < page.length; ++i) {
            assertEq(page[i].slot, 9999 - (start + i));
            assertEq(page[i].color, start + i);
            assertEq(page[i].owner, alice);
        }
        assertEq(tree.slotsOf(alice).length, sold);
    }
}
