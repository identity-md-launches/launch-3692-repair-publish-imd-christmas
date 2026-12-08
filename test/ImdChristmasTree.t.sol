// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "forge-std/Test.sol";
import {ImdChristmasTree} from "../src/ImdChristmasTree.sol";

contract RejectingReceiver {
    bool public accepting;

    function allowPayments() external {
        accepting = true;
    }

    receive() external payable {
        require(accepting);
    }

    function buy(ImdChristmasTree tree) external payable {
        tree.buy{value: msg.value}(50, 1, 0, "", address(0));
    }

    function claim(ImdChristmasTree tree) external {
        tree.claim();
    }
}

contract ImdChristmasTreeTest is Test {
    ImdChristmasTree tree;
    address constant founder = 0x48E4E74fE1d0c14404cEB57B9fec5b21329C6ec9;
    address judge = makeAddr("judge");
    address alice = makeAddr("alice");
    address bob = makeAddr("bob");
    address carol = makeAddr("carol");
    uint256 end;
    uint256 constant WINDOW = 7 days;

    function setUp() public {
        tree = new ImdChristmasTree(founder);
        end = block.timestamp + 1 days;
        vm.deal(alice, 100 ether);
        vm.deal(bob, 100 ether);
        vm.deal(carol, 100 ether);
    }

    function configure() internal {
        uint16[10] memory shares;
        for (uint256 i; i < 10; i++) {
            shares[i] = 1000;
        }
        vm.startPrank(founder);
        tree.setDeadline(end);
        tree.setJudge(judge);
        tree.setWinnerSharesBps(shares);
        tree.setSettlementWindow(WINDOW);
        tree.setFailureRule(ImdChristmasTree.FailureRule.RefundBuyers);
        tree.setJudgingPolicy(sha256("test rules"), "");
        tree.setSlotData(1, sha256("test slots"));
        vm.stopPrank();
    }

    function launch() internal {
        configure();
        vm.prank(founder);
        tree.launch();
    }

    function buy(address buyer, uint16 slot, uint8 kind, string memory wish, address referrer) internal {
        uint256 payment = tree.price(kind);
        vm.prank(buyer);
        tree.buy{value: payment}(slot, kind, 0x123456, wish, referrer);
        accounting();
    }

    function accounting() internal view {
        assertEq(address(tree).balance, tree.treasury() + tree.totalClaimable());
    }

    function entries() internal returns (uint256[10] memory ids) {
        for (uint256 i; i < 10; i++) {
            vm.prank(address(uint160(100 + i)));
            tree.submitWish("free wish");
            ids[i] = i;
        }
    }

    function testConfigurationAndFreeze() public {
        vm.expectRevert(ImdChristmasTree.InvalidAddress.selector);
        new ImdChristmasTree(address(0));
        vm.prank(founder);
        vm.expectRevert(ImdChristmasTree.InvalidConfiguration.selector);
        tree.launch();
        vm.expectRevert(ImdChristmasTree.Unauthorized.selector);
        tree.setDeadline(end);
        vm.expectRevert(ImdChristmasTree.NotOpen.selector);
        tree.submitWish("early");

        configure();
        vm.startPrank(founder);
        vm.expectRevert(ImdChristmasTree.InvalidConfiguration.selector);
        tree.setDeadline(block.timestamp);
        vm.expectRevert(ImdChristmasTree.InvalidConfiguration.selector);
        tree.setJudge(address(0));
        vm.expectRevert(ImdChristmasTree.InvalidConfiguration.selector);
        tree.setSettlementWindow(0);
        vm.expectRevert(ImdChristmasTree.InvalidConfiguration.selector);
        tree.setSlotData(0, bytes32(0));
        vm.expectRevert(ImdChristmasTree.InvalidConfiguration.selector);
        tree.setJudgingPolicy(bytes32(0), "test URI");
        vm.expectRevert(ImdChristmasTree.UnsupportedFailureRule.selector);
        tree.setFailureRule(ImdChristmasTree.FailureRule.KeepOpen);
        tree.setJudgingPolicy(sha256("test published rules"), "ipfs://test");
        uint16[10] memory invalid;
        vm.expectRevert(ImdChristmasTree.InvalidConfiguration.selector);
        tree.setWinnerSharesBps(invalid);
        tree.launch();
        vm.expectRevert(ImdChristmasTree.Frozen.selector);
        tree.launch();
        vm.expectRevert(ImdChristmasTree.Frozen.selector);
        tree.setDeadline(end + 1);
        vm.expectRevert(ImdChristmasTree.Frozen.selector);
        tree.setJudge(alice);
        vm.expectRevert(ImdChristmasTree.Frozen.selector);
        tree.setWinnerSharesBps(invalid);
        vm.expectRevert(ImdChristmasTree.Frozen.selector);
        tree.setSettlementWindow(1);
        vm.expectRevert(ImdChristmasTree.Frozen.selector);
        tree.setFailureRule(ImdChristmasTree.FailureRule.KeepOpen);
        vm.expectRevert(ImdChristmasTree.Frozen.selector);
        tree.setSlotData(2, sha256("new"));
        vm.expectRevert(ImdChristmasTree.Frozen.selector);
        tree.setJudgingPolicy(sha256("new"), "");
        vm.stopPrank();
        (uint16 version, bytes32 digest) = tree.slotData();
        assertEq(version, 1);
        assertEq(digest, sha256("test slots"));
        assertEq(tree.settlementEnd(), end + WINDOW);
        assertEq(tree.judgingPolicySha256(), sha256("test published rules"));
        assertEq(tree.judgingPolicyURI(), "ipfs://test");
    }

    function testPricesAndSlotValidation() public {
        launch();
        uint256[7] memory expected =
            [uint256(0.001 ether), 0.002 ether, 0.003 ether, 0.005 ether, 0.008 ether, 0.012 ether, 0.02 ether];
        uint256[7] memory actual = tree.prices();
        for (uint8 i; i < 7; i++) {
            assertEq(actual[i], expected[i]);
            buy(alice, i, i + 1, "", address(0));
        }
        buy(bob, 9999, 1, "", alice);
        uint256 balanceBefore = carol.balance;
        uint256 treasuryBefore = tree.treasury();
        uint256 creditsBefore = tree.totalClaimable();
        vm.prank(carol);
        vm.expectRevert(ImdChristmasTree.SlotTaken.selector);
        tree.buy{value: 0.001 ether}(9999, 1, 0, "losing wish", bob);
        assertEq(carol.balance, balanceBefore);
        assertEq(tree.treasury(), treasuryBefore);
        assertEq(tree.totalClaimable(), creditsBefore);
        assertEq(tree.treasuryContribution(carol), 0);
        assertEq(tree.slotsOf(carol).length, 0);
        assertFalse(tree.hasWish(carol));
        (address winner,,,,) = tree.ornaments(9999);
        assertEq(winner, bob);
        vm.startPrank(bob);
        vm.expectRevert(ImdChristmasTree.InvalidSlot.selector);
        tree.buy{value: 0.001 ether}(10000, 1, 0, "", alice);
        vm.expectRevert(ImdChristmasTree.InvalidKind.selector);
        tree.buy(50, 0, 0, "", alice);
        vm.expectRevert(ImdChristmasTree.InvalidKind.selector);
        tree.buy(50, 8, 0, "", alice);
        vm.expectRevert(ImdChristmasTree.WrongPrice.selector);
        tree.buy{value: 0.002 ether}(50, 1, 0, "", alice);
        vm.expectRevert(ImdChristmasTree.WrongPrice.selector);
        tree.buy(50, 1, 0, "", alice);
        vm.stopPrank();
        assertEq(tree.ornamentCount(), 8);
        accounting();
    }

    function testSplitsAndClaims() public {
        launch();
        buy(alice, 1, 1, "", bob); // not yet an owner
        buy(bob, 2, 1, "", alice);
        buy(carol, 3, 1, "", bob);
        buy(alice, 4, 1, "", alice);
        buy(bob, 5, 1, "", address(0));
        assertEq(tree.treasury(), 0.00375 ether);
        assertEq(tree.claimable(founder), 0.00075 ether);
        assertEq(tree.claimable(alice), 0.00025 ether);
        assertEq(tree.claimable(bob), 0.00025 ether);
        assertEq(tree.claimable(carol), 0);
        assertEq(tree.treasuryContribution(alice), 0.0017 ether);
        uint256 beforeBalance = alice.balance;
        vm.prank(alice);
        tree.claim();
        assertEq(alice.balance - beforeBalance, 0.00025 ether);
        assertEq(tree.claimable(alice), 0);
        vm.prank(alice);
        vm.expectRevert(ImdChristmasTree.NothingToClaim.selector);
        tree.claim();
        accounting();
        assertEq(tree.totalClaimable(), tree.claimable(founder) + tree.claimable(bob));
    }

    function testOwnershipAndFeeIsolation() public {
        launch();
        buy(alice, 1, 1, "", address(0));
        vm.prank(founder);
        tree.transferOwnership(carol);
        assertEq(tree.owner(), founder);
        vm.prank(bob);
        vm.expectRevert(ImdChristmasTree.Unauthorized.selector);
        tree.acceptOwnership();
        vm.prank(carol);
        tree.acceptOwnership();
        assertEq(tree.owner(), carol);
        assertEq(tree.pendingOwner(), address(0));
        buy(bob, 2, 1, "", alice);
        assertEq(tree.feeBeneficiary(), founder);
        assertEq(tree.claimable(founder), 0.0003 ether);
        assertEq(tree.claimable(carol), 0);
        vm.prank(carol);
        vm.expectRevert(ImdChristmasTree.NothingToClaim.selector);
        tree.claim();
        vm.prank(founder);
        tree.claim();
        assertEq(tree.treasury(), 0.00145 ether);
        assertEq(tree.claimable(alice), 0.00025 ether);
        accounting();
    }

    function testWishesAndPages() public {
        launch();
        vm.prank(alice);
        tree.submitWish("first free");
        buy(alice, 9999, 1, "later", address(0));
        buy(bob, 0, 2, "", alice);
        buy(bob, 81, 3, "first paid", alice);
        buy(bob, 82, 1, "later paid", alice);
        vm.prank(bob);
        vm.expectRevert(ImdChristmasTree.AlreadyEntered.selector);
        tree.submitWish("again");
        vm.prank(carol);
        vm.expectRevert(ImdChristmasTree.EmptyWish.selector);
        tree.submitWish("");
        string memory longWish = string(new bytes(281));
        vm.prank(carol);
        vm.expectRevert(ImdChristmasTree.WishTooLong.selector);
        tree.submitWish(longWish);
        vm.prank(carol);
        vm.expectRevert(ImdChristmasTree.WishTooLong.selector);
        tree.buy{value: 0.001 ether}(2, 1, 0, longWish, alice);
        vm.prank(carol);
        tree.submitWish(string(new bytes(280)));
        assertEq(tree.wishCount(), 3);
        ImdChristmasTree.Wish[] memory wishes = tree.wishesPage(0, 99);
        assertEq(wishes[0].author, alice);
        assertEq(wishes[0].wish, "first free");
        assertEq(wishes[1].author, bob);
        assertEq(wishes[1].wish, "first paid");
        assertEq(bytes(wishes[2].wish).length, 280);
        ImdChristmasTree.Ornament[] memory page = tree.ornamentsPage(1, 2);
        assertEq(page.length, 2);
        assertEq(page[0].owner, bob);
        assertEq(page[0].slot, 0);
        assertEq(page[1].slot, 81);
        assertEq(page[1].kind, 3);
        assertEq(page[1].color, 0x123456);
        assertEq(page[1].wish, "first paid");
        assertEq(tree.ornamentsPage(4, 1).length, 0);
        assertEq(tree.ornamentsPage(0, 0).length, 0);
        assertEq(tree.wishesPage(type(uint256).max, 10).length, 0);
        assertEq(tree.wishesPage(1, type(uint256).max).length, 2);
        uint16[] memory slots = tree.slotsOf(bob);
        assertEq(slots.length, 3);
        assertEq(slots[0], 0);
        assertEq(slots[2], 82);
        accounting();
    }

    function testSettlement() public {
        launch();
        uint256[10] memory ids = entries();
        buy(alice, 1, 1, "", address(0));
        vm.prank(judge);
        vm.expectRevert(ImdChristmasTree.SettlementUnavailable.selector);
        tree.settle(ids);
        vm.warp(end);
        vm.prank(alice);
        vm.expectRevert(ImdChristmasTree.NotOpen.selector);
        tree.submitWish("late");
        vm.prank(alice);
        vm.expectRevert(ImdChristmasTree.NotOpen.selector);
        tree.buy{value: 0.001 ether}(2, 1, 0, "", address(0));
        vm.prank(founder);
        vm.expectRevert(ImdChristmasTree.Unauthorized.selector);
        tree.settle(ids);
        ids[9] = 0;
        vm.prank(judge);
        vm.expectRevert(ImdChristmasTree.DuplicateWish.selector);
        tree.settle(ids);
        ids[9] = 10;
        vm.prank(judge);
        vm.expectRevert(ImdChristmasTree.InvalidWishId.selector);
        tree.settle(ids);
        ids[9] = 9;
        vm.prank(judge);
        tree.settle(ids);
        assertEq(tree.treasury(), 0);
        for (uint256 i; i < 10; i++) {
            address winner = address(uint160(100 + i));
            assertEq(tree.claimable(winner), 0.000085 ether);
            vm.prank(winner);
            tree.claim();
            accounting();
        }
        vm.prank(judge);
        vm.expectRevert(ImdChristmasTree.SettlementUnavailable.selector);
        tree.settle(ids);
        vm.warp(end + WINDOW);
        vm.prank(alice);
        vm.expectRevert(ImdChristmasTree.RefundUnavailable.selector);
        tree.refund();
    }

    function testRefundWindow() public {
        launch();
        uint256[10] memory ids = entries();
        buy(alice, 1, 1, "", address(0));
        buy(bob, 2, 2, "", alice);
        vm.warp(end + WINDOW - 1);
        vm.prank(alice);
        vm.expectRevert(ImdChristmasTree.RefundUnavailable.selector);
        tree.refund();
        vm.warp(end + WINDOW);
        vm.prank(judge);
        vm.expectRevert(ImdChristmasTree.SettlementUnavailable.selector);
        tree.settle(ids);
        vm.prank(alice);
        tree.refund();
        assertEq(tree.claimable(alice), 0.00135 ether);
        accounting();
        vm.prank(alice);
        vm.expectRevert(ImdChristmasTree.NothingToClaim.selector);
        tree.refund();
        vm.prank(bob);
        tree.refund();
        assertEq(tree.claimable(bob), 0.0012 ether);
        assertEq(tree.treasury(), 0);
        accounting();
        vm.prank(alice);
        tree.claim();
        vm.prank(bob);
        tree.claim();
        vm.prank(founder);
        tree.claim();
        assertEq(address(tree).balance, 0);
        accounting();
    }

    function testUnsupportedPolicyDoesNotConfigureLaunch() public {
        vm.prank(founder);
        vm.expectRevert(ImdChristmasTree.UnsupportedFailureRule.selector);
        tree.setFailureRule(ImdChristmasTree.FailureRule.KeepOpen);
        assertFalse(tree.failureRuleConfigured());
    }

    function testNineEntriesUnlockExactRefundsAtDeadline() public {
        launch();
        buy(alice, 1, 1, "paid wish", address(0));
        buy(bob, 2, 2, "", alice);
        for (uint160 i; i < 8; ++i) {
            vm.prank(address(100 + i));
            tree.submitWish("free wish");
        }
        assertEq(tree.wishCount(), 9);
        vm.warp(end - 1);
        assertFalse(tree.refundsAvailable());
        vm.warp(end);
        assertTrue(tree.refundsAvailable());
        vm.prank(alice);
        tree.refund();
        assertEq(tree.claimable(alice), 0.00135 ether);
        vm.prank(bob);
        tree.refund();
        assertEq(tree.claimable(bob), 0.0012 ether);
        assertEq(tree.treasury(), 0);
        assertEq(tree.claimable(founder), 0.00045 ether);
        accounting();
    }

    function testPaidAndFreeEntriesReceiveSameShares() public {
        launch();
        buy(alice, 1, 1, "paid", address(0));
        buy(alice, 2, 2, "also paid", address(0));
        vm.prank(bob);
        tree.submitWish("free");
        uint256[10] memory ids;
        ids[1] = 1;
        for (uint160 i = 2; i < 10; ++i) {
            vm.prank(address(100 + i));
            tree.submitWish("other free");
            ids[i] = i;
        }
        assertEq(tree.wishCount(), 10);
        uint256 share = tree.treasury() / 10;
        vm.warp(end + WINDOW - 1);
        vm.prank(judge);
        tree.settle(ids);
        assertEq(tree.claimable(alice), share);
        assertEq(tree.claimable(bob), share);
        accounting();
    }

    function testRejectedDeliveryPreservesBalance() public {
        launch();
        RejectingReceiver receiver = new RejectingReceiver();
        vm.deal(address(this), 1 ether);
        receiver.buy{value: 0.001 ether}(tree);
        buy(alice, 51, 1, "", address(receiver));
        assertEq(tree.claimable(address(receiver)), 0.00025 ether);
        vm.expectRevert(ImdChristmasTree.TransferFailed.selector);
        receiver.claim(tree);
        assertEq(tree.claimable(address(receiver)), 0.00025 ether);
        assertEq(address(receiver).balance, 0);
        accounting();
        receiver.allowPayments();
        receiver.claim(tree);
        assertEq(tree.claimable(address(receiver)), 0);
        assertEq(address(receiver).balance, 0.00025 ether);
        accounting();
    }

    function testUnequalSharesWithZeroShares() public {
        configure();
        uint16[10] memory shares;
        shares[0] = 3333;
        shares[7] = 6667;
        vm.startPrank(founder);
        tree.setWinnerSharesBps(shares);
        tree.launch();
        vm.stopPrank();
        uint256[10] memory ids = entries();
        buy(alice, 1, 1, "", address(0));
        uint256 gift = tree.treasury();
        vm.warp(end);
        vm.prank(judge);
        tree.settle(ids);
        assertEq(tree.claimable(address(100)), gift * 3333 / 10000);
        assertEq(tree.claimable(address(107)), gift - gift * 3333 / 10000);
        assertEq(tree.claimable(address(109)), 0);
        accounting();
    }

    function testExpiredConfigurationAndSettlementEndOverflow() public {
        configure();
        vm.startPrank(founder);
        vm.expectRevert(ImdChristmasTree.InvalidConfiguration.selector);
        tree.setDeadline(type(uint256).max);
        vm.expectRevert(ImdChristmasTree.InvalidConfiguration.selector);
        tree.setSettlementWindow(type(uint256).max);
        vm.warp(end);
        vm.expectRevert(ImdChristmasTree.InvalidConfiguration.selector);
        tree.launch();
        tree.setDeadline(end + 1);
        tree.launch();
        vm.stopPrank();
        assertTrue(tree.launched());
    }

    function testEachRequiredSetting() public {
        for (uint256 omitted; omitted < 7; omitted++) {
            tree = new ImdChristmasTree(founder);
            uint16[10] memory shares;
            shares[0] = 10000;
            vm.startPrank(founder);
            if (omitted != 0) tree.setDeadline(end);
            if (omitted != 1) tree.setJudge(judge);
            if (omitted != 2) tree.setWinnerSharesBps(shares);
            if (omitted != 3) tree.setSettlementWindow(WINDOW);
            if (omitted != 4) tree.setFailureRule(ImdChristmasTree.FailureRule.RefundBuyers);
            if (omitted != 5) tree.setSlotData(1, sha256("test"));
            if (omitted != 6) tree.setJudgingPolicy(sha256("test rules"), "");
            vm.expectRevert(ImdChristmasTree.InvalidConfiguration.selector);
            tree.launch();
            vm.stopPrank();
        }
    }

    function testFuzzExactAccounting(uint8 first, uint8 second, uint16 slot) public {
        first = uint8(bound(first, 1, 7));
        second = uint8(bound(second, 1, 7));
        slot = uint16(bound(slot, 0, 9998));
        launch();
        buy(alice, slot, first, "", address(0));
        buy(bob, slot + 1, second, "", alice);
        uint256 a = tree.price(first);
        uint256 b = tree.price(second);
        assertEq(tree.treasury(), a * 85 / 100 + b * 60 / 100);
        assertEq(tree.claimable(alice), b * 25 / 100);
        assertEq(tree.claimable(founder), (a + b) * 15 / 100);
        assertEq(tree.totalClaimable(), tree.claimable(alice) + tree.claimable(founder));
        accounting();
    }
}
