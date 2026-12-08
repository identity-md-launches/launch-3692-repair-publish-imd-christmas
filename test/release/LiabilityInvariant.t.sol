// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "forge-std/Test.sol";
import {ImdChristmasTree} from "../../src/ImdChristmasTree.sol";

contract LiabilityHandler is Test {
    ImdChristmasTree public immutable tree;
    address public constant BENEFICIARY = address(0xFEE);
    uint256 public constant ACTORS = 12;
    uint256 public immutable deadline;
    uint256 public immutable settlementEnd;
    uint256 public soldCount;
    uint256 public giftPool;
    uint256 public totalPaid;
    uint256 public totalDelivered;
    ImdChristmasTree.Outcome public expectedOutcome;
    mapping(uint16 => address) public slotOwner;
    mapping(address => bool) public bought;
    mapping(address => bool) public entered;
    mapping(address => uint256) public giftContribution;
    mapping(address => uint256) public credit;
    address[] public authors;

    constructor() {
        deadline = block.timestamp + 1 days;
        settlementEnd = deadline + 1 days;
        tree = new ImdChristmasTree(BENEFICIARY);
        uint16[10] memory shares;
        for (uint256 i; i < 10; ++i) {
            shares[i] = 1000;
        }
        vm.startPrank(BENEFICIARY);
        tree.setDeadline(deadline);
        tree.setJudge(address(this));
        tree.setWinnerSharesBps(shares);
        tree.setSettlementWindow(1 days);
        tree.setFailureRule(ImdChristmasTree.FailureRule.RefundBuyers);
        tree.setJudgingPolicy(sha256("test policy"), "");
        tree.setSlotData(1, sha256("test slots"));
        // The handler is the judge, so it can no longer also take ownership: the owner launches.
        tree.launch();
        vm.stopPrank();
        for (uint256 i; i < ACTORS; ++i) {
            vm.deal(actor(i), 100 ether);
        }
    }

    function actor(uint256 index) public pure returns (address) {
        return address(uint160(0x1000 + index));
    }

    function entryCount() external view returns (uint256) {
        return authors.length;
    }

    function purchase(uint8 buyerSeed, uint16 slotSeed, uint8 kindSeed, uint8 referralSeed, bool withWish) external {
        address buyer = actor(buyerSeed % ACTORS);
        address referrer = actor(referralSeed % ACTORS);
        uint16 slot = slotSeed % 24;
        uint8 kind = kindSeed % 7 + 1;
        uint256[7] memory prices = [uint256(1), 2, 3, 5, 8, 12, 20];
        uint256 payment = prices[kind - 1] * 0.001 ether;
        string memory wish = withWish ? "paid" : "";
        vm.prank(buyer);
        if (block.timestamp >= deadline) {
            vm.expectRevert(ImdChristmasTree.NotOpen.selector);
            tree.buy{value: payment}(slot, kind, 0, wish, referrer);
            return;
        }
        if (slotOwner[slot] != address(0)) {
            vm.expectRevert(ImdChristmasTree.SlotTaken.selector);
            tree.buy{value: payment}(slot, kind, 0, wish, referrer);
            return;
        }
        tree.buy{value: payment}(slot, kind, 0, wish, referrer);

        bool validReferral = bought[referrer] && buyer != referrer;
        uint256 contribution = payment * (validReferral ? 60 : 85) / 100;
        if (validReferral) credit[referrer] += payment / 4;
        credit[BENEFICIARY] += payment * 15 / 100;
        giftPool += contribution;
        giftContribution[buyer] += contribution;
        totalPaid += payment;
        slotOwner[slot] = buyer;
        ++soldCount;
        bought[buyer] = true;
        if (withWish && !entered[buyer]) _recordEntry(buyer);
    }

    function enter(uint8 seed) external {
        address author = actor(seed % ACTORS);
        vm.prank(author);
        if (block.timestamp >= deadline) {
            vm.expectRevert(ImdChristmasTree.NotOpen.selector);
            tree.submitWish("free");
        } else if (entered[author]) {
            vm.expectRevert(ImdChristmasTree.AlreadyEntered.selector);
            tree.submitWish("free");
        } else {
            tree.submitWish("free");
            _recordEntry(author);
        }
    }

    function _recordEntry(address author) private {
        authors.push(author);
        entered[author] = true;
    }

    function advance(uint8 seed) external {
        // Sample the shortfall, settlement and timeout boundaries across runs.
        if (seed % 32 != 0) return;
        if (block.timestamp < deadline) vm.warp(deadline);
        else vm.warp(settlementEnd);
    }

    function declareShortfall(uint8 seed) external {
        // Rare, so settlement and the timeout branch stay reachable in most runs.
        if (seed % 16 != 0) return;
        if (block.timestamp < deadline || expectedOutcome != ImdChristmasTree.Outcome.Pending) {
            vm.expectRevert(ImdChristmasTree.RefundUnavailable.selector);
            tree.declareShortfall();
            return;
        }
        tree.declareShortfall();
        expectedOutcome = ImdChristmasTree.Outcome.Refunding;
    }

    function settle() external {
        uint256[10] memory ids;
        for (uint256 i; i < 10; ++i) {
            ids[i] = i;
        }
        if (
            block.timestamp < deadline || block.timestamp >= settlementEnd || authors.length < 10
                || expectedOutcome != ImdChristmasTree.Outcome.Pending
        ) {
            vm.expectRevert(ImdChristmasTree.SettlementUnavailable.selector);
            tree.settle(ids);
            return;
        }
        tree.settle(ids);
        for (uint256 i; i < 10; ++i) {
            credit[authors[i]] += giftPool / 10;
        }
        giftPool = 0;
        expectedOutcome = ImdChristmasTree.Outcome.Settled;
    }

    function refund(uint8 seed) external {
        address buyer = actor(seed % ACTORS);
        uint256 amount = giftContribution[buyer];
        vm.prank(buyer);
        if (
            expectedOutcome == ImdChristmasTree.Outcome.Settled || block.timestamp < deadline
                || (expectedOutcome != ImdChristmasTree.Outcome.Refunding
                    && authors.length >= 10
                    && block.timestamp < settlementEnd)
        ) {
            vm.expectRevert(ImdChristmasTree.RefundUnavailable.selector);
            tree.refund();
        } else if (amount == 0) {
            vm.expectRevert(ImdChristmasTree.NothingToClaim.selector);
            tree.refund();
        } else {
            tree.refund();
            giftContribution[buyer] = 0;
            giftPool -= amount;
            credit[buyer] += amount;
            expectedOutcome = ImdChristmasTree.Outcome.Refunding;
        }
    }

    function claim(uint8 seed) external {
        uint256 index = seed % (ACTORS + 1);
        address account = index == ACTORS ? BENEFICIARY : actor(index);
        uint256 amount = credit[account];
        uint256 balanceBefore = account.balance;
        vm.prank(account);
        if (amount == 0) {
            vm.expectRevert(ImdChristmasTree.NothingToClaim.selector);
            tree.claim();
        } else {
            tree.claim();
            assertEq(account.balance - balanceBefore, amount);
            credit[account] = 0;
            totalDelivered += amount;
        }
    }
}

contract LiabilityInvariantTest is Test {
    LiabilityHandler handler;
    ImdChristmasTree tree;

    function setUp() public {
        handler = new LiabilityHandler();
        tree = handler.tree();
        bytes4[] memory selectors = new bytes4[](7);
        selectors[0] = handler.purchase.selector;
        selectors[1] = handler.enter.selector;
        selectors[2] = handler.advance.selector;
        selectors[3] = handler.settle.selector;
        selectors[4] = handler.refund.selector;
        selectors[5] = handler.claim.selector;
        selectors[6] = handler.declareShortfall.selector;
        targetSelector(FuzzSelector(address(handler), selectors));
        targetContract(address(handler));
    }

    /// forge-config: default.invariant.fail-on-revert = true
    /// forge-config: default.invariant.runs = 64
    /// forge-config: default.invariant.depth = 200
    function invariant_LiabilitiesMatchModel() public view {
        uint256 totalCredits = _assertCredit(handler.BENEFICIARY());
        uint256 totalContributions;
        for (uint256 i; i < handler.ACTORS(); ++i) {
            address account = handler.actor(i);
            totalCredits += _assertCredit(account);
            uint256 contribution = tree.treasuryContribution(account);
            assertEq(contribution, handler.giftContribution(account));
            totalContributions += contribution;
            assertEq(tree.hasWish(account), handler.entered(account));
        }
        assertEq(tree.totalClaimable(), totalCredits);
        assertEq(tree.treasury(), handler.giftPool());
        assertEq(address(tree).balance, totalCredits + handler.giftPool());
        assertEq(address(tree).balance + handler.totalDelivered(), handler.totalPaid());
        assertEq(uint256(tree.outcome()), uint256(handler.expectedOutcome()));
        if (tree.outcome() != ImdChristmasTree.Outcome.Settled) assertEq(tree.treasury(), totalContributions);
        assertEq(tree.wishCount(), handler.entryCount());
        assertEq(tree.ornamentCount(), handler.soldCount());
        for (uint16 slot; slot < 24; ++slot) {
            (address owner,,,,) = tree.ornaments(slot);
            assertEq(owner, handler.slotOwner(slot));
        }
    }

    function _assertCredit(address account) private view returns (uint256 amount) {
        amount = tree.claimable(account);
        assertEq(amount, handler.credit(account));
    }
}
