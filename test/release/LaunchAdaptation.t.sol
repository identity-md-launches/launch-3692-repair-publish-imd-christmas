// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test, stdStorage, StdStorage} from "forge-std/Test.sol";
import {ImdChristmasTree} from "../../src/ImdChristmasTree.sol";

/// @notice Deploys the tree the way the launch factory does: the deployer is not the owner.
contract FactoryStandIn {
    function deploy(address initialOwner) external returns (ImdChristmasTree) {
        return new ImdChristmasTree(initialOwner);
    }
}

/// @notice Regression tests for the launch adaptation (see ADAPTATION.md).
contract LaunchAdaptationTest is Test {
    using stdStorage for StdStorage;

    address constant OWNER = 0x48E4E74fE1d0c14404cEB57B9fec5b21329C6ec9;
    uint256 constant START = 1_800_000_000;
    uint256 constant WINDOW = 7 days;

    ImdChristmasTree tree;
    FactoryStandIn factory;
    address judge = makeAddr("judge");
    address stranger = makeAddr("stranger");
    uint256 deadline;

    event ShortfallDeclared(address indexed judge);
    event RefundingStarted();

    function setUp() public {
        vm.warp(START);
        factory = new FactoryStandIn();
        tree = factory.deploy(OWNER);
        deadline = START + 30 days;
    }

    function _configureExceptJudge() internal {
        uint16[10] memory shares;
        for (uint256 i; i < 10; ++i) {
            shares[i] = 1000;
        }
        vm.startPrank(tree.owner());
        tree.setDeadline(deadline);
        tree.setWinnerSharesBps(shares);
        tree.setSettlementWindow(WINDOW);
        tree.setFailureRule(ImdChristmasTree.FailureRule.RefundBuyers);
        tree.setJudgingPolicy(sha256("test rules"), "");
        tree.setSlotData(1, sha256("test slots"));
        vm.stopPrank();
    }

    function _launch() internal {
        _configureExceptJudge();
        vm.startPrank(OWNER);
        tree.setJudge(judge);
        tree.launch();
        vm.stopPrank();
    }

    function _buyer(uint256 index) internal pure returns (address) {
        return address(uint160(0x1001 + index));
    }

    function _spammer(uint256 index) internal pure returns (address) {
        return address(uint160(0x2001 + index));
    }

    function _buyStars(uint256 count, string memory wish) internal {
        for (uint256 i; i < count; ++i) {
            vm.deal(_buyer(i), 0.02 ether);
            vm.prank(_buyer(i));
            tree.buy{value: 0.02 ether}(uint16(i), 7, 0, wish, address(0));
        }
    }

    function _freeWishes(uint256 count) internal {
        for (uint256 i; i < count; ++i) {
            vm.prank(_spammer(i));
            tree.submitWish("x");
        }
    }

    function _firstTen() internal pure returns (uint256[10] memory ids) {
        for (uint256 i; i < 10; ++i) {
            ids[i] = i;
        }
    }

    function _accounting() internal view {
        assertEq(address(tree).balance, tree.treasury() + tree.totalClaimable());
    }

    // ---------------------------------------------------------------- factory deployment

    function testFactoryDeploymentGivesControlToNamedOwnerWithSalesClosed() public {
        assertEq(tree.owner(), OWNER);
        assertEq(tree.feeBeneficiary(), OWNER);
        assertEq(tree.pendingOwner(), address(0));
        assertFalse(tree.launched());
        assertEq(address(tree).balance, 0);

        // The factory that deployed it holds no role.
        vm.startPrank(address(factory));
        vm.expectRevert(ImdChristmasTree.Unauthorized.selector);
        tree.setDeadline(deadline);
        vm.expectRevert(ImdChristmasTree.Unauthorized.selector);
        tree.launch();
        vm.expectRevert(ImdChristmasTree.Unauthorized.selector);
        tree.transferOwnership(address(factory));
        vm.stopPrank();

        // Sales are closed until the owner launches.
        vm.deal(stranger, 1 ether);
        vm.startPrank(stranger);
        vm.expectRevert(ImdChristmasTree.NotOpen.selector);
        tree.buy{value: 0.001 ether}(0, 1, 0, "", address(0));
        vm.expectRevert(ImdChristmasTree.NotOpen.selector);
        tree.submitWish("early");
        vm.expectRevert(ImdChristmasTree.RefundUnavailable.selector);
        tree.refund();
        vm.expectRevert(ImdChristmasTree.NothingToClaim.selector);
        tree.claim();
        vm.stopPrank();
    }

    // ---------------------------------------------------------------- bounded deadline and window

    function testSettlementWindowIsBounded() public {
        assertEq(tree.MAX_SETTLEMENT_WINDOW(), 365 days);
        vm.startPrank(OWNER);
        tree.setDeadline(deadline);
        vm.expectRevert(ImdChristmasTree.InvalidConfiguration.selector);
        tree.setSettlementWindow(365 days + 1);
        vm.expectRevert(ImdChristmasTree.InvalidConfiguration.selector);
        tree.setSettlementWindow(36_500 days);
        vm.expectRevert(ImdChristmasTree.InvalidConfiguration.selector);
        tree.setSettlementWindow(type(uint256).max - deadline);
        vm.expectRevert(ImdChristmasTree.InvalidConfiguration.selector);
        tree.setSettlementWindow(0);
        assertEq(tree.settlementWindow(), 0);
        tree.setSettlementWindow(365 days);
        assertEq(tree.settlementWindow(), 365 days);
        tree.setSettlementWindow(1);
        assertEq(tree.settlementWindow(), 1);
        vm.stopPrank();
    }

    function testDeadlineIsBounded() public {
        assertEq(tree.MAX_DEADLINE_DELAY(), 366 days);
        vm.startPrank(OWNER);
        vm.expectRevert(ImdChristmasTree.InvalidConfiguration.selector);
        tree.setDeadline(START + 366 days + 1);
        // A JavaScript millisecond timestamp passed as seconds.
        vm.expectRevert(ImdChristmasTree.InvalidConfiguration.selector);
        tree.setDeadline(START * 1000);
        vm.expectRevert(ImdChristmasTree.InvalidConfiguration.selector);
        tree.setDeadline(type(uint256).max);
        vm.expectRevert(ImdChristmasTree.InvalidConfiguration.selector);
        tree.setDeadline(START);
        assertEq(tree.deadline(), 0);
        tree.setDeadline(START + 366 days);
        assertEq(tree.deadline(), START + 366 days);
        tree.setDeadline(START + 1);
        assertEq(tree.deadline(), START + 1);
        vm.stopPrank();
    }

    /// The bound moves with the clock: a later call may set a later deadline, never one further ahead.
    function testFuzzDeadlineBoundFollowsTheClock(uint32 elapsed, uint256 value) public {
        vm.warp(START + elapsed);
        vm.prank(OWNER);
        if (value <= block.timestamp || value - block.timestamp > 366 days) {
            vm.expectRevert(ImdChristmasTree.InvalidConfiguration.selector);
            tree.setDeadline(value);
        } else {
            tree.setDeadline(value);
            assertEq(tree.deadline(), value);
        }
    }

    function testFuzzWindowBound(uint256 value) public {
        vm.prank(OWNER);
        if (value == 0 || value > 365 days) {
            vm.expectRevert(ImdChristmasTree.InvalidConfiguration.selector);
            tree.setSettlementWindow(value);
        } else {
            tree.setSettlementWindow(value);
            assertEq(tree.settlementWindow(), value);
        }
    }

    /// The setters make these states unreachable; launch() still refuses them if storage held one.
    function testLaunchRechecksDeadlineAndWindowBounds() public {
        _configureExceptJudge();
        vm.prank(OWNER);
        tree.setJudge(judge);

        stdstore.target(address(tree)).sig("settlementWindow()").checked_write(365 days + 1);
        vm.prank(OWNER);
        vm.expectRevert(ImdChristmasTree.InvalidConfiguration.selector);
        tree.launch();
        stdstore.target(address(tree)).sig("settlementWindow()").checked_write(WINDOW);

        stdstore.target(address(tree)).sig("deadline()").checked_write(START + 366 days + 1);
        vm.prank(OWNER);
        vm.expectRevert(ImdChristmasTree.InvalidConfiguration.selector);
        tree.launch();
        stdstore.target(address(tree)).sig("deadline()").checked_write(START * 1000);
        vm.prank(OWNER);
        vm.expectRevert(ImdChristmasTree.InvalidConfiguration.selector);
        tree.launch();

        stdstore.target(address(tree)).sig("deadline()").checked_write(START + 366 days);
        stdstore.target(address(tree)).sig("settlementWindow()").checked_write(365 days);
        vm.prank(OWNER);
        tree.launch();
        assertTrue(tree.launched());
    }

    /// Audit finding 93e84d25: with the longest launchable deadline and window, the timeout refund
    /// still opens, at a known time, when the judge never settles.
    function testTimeoutRefundReachableAtLongestLaunchableConfiguration() public {
        deadline = START + 366 days;
        uint16[10] memory shares;
        shares[0] = 10_000;
        vm.startPrank(OWNER);
        tree.setDeadline(deadline);
        tree.setJudge(judge);
        tree.setWinnerSharesBps(shares);
        tree.setSettlementWindow(365 days);
        tree.setFailureRule(ImdChristmasTree.FailureRule.RefundBuyers);
        tree.setJudgingPolicy(sha256("test rules"), "");
        tree.setSlotData(1, sha256("test slots"));
        tree.launch();
        vm.stopPrank();
        assertEq(tree.settlementEnd(), START + 731 days);

        _buyStars(10, "wish");
        assertEq(tree.treasury(), 0.17 ether);
        assertEq(tree.wishCount(), 10);

        vm.warp(tree.settlementEnd() - 1);
        assertFalse(tree.refundsAvailable());
        vm.prank(_buyer(0));
        vm.expectRevert(ImdChristmasTree.RefundUnavailable.selector);
        tree.refund();

        vm.warp(tree.settlementEnd());
        assertTrue(tree.refundsAvailable());
        for (uint256 i; i < 10; ++i) {
            vm.prank(_buyer(i));
            tree.refund();
            assertEq(tree.claimable(_buyer(i)), 0.017 ether);
            vm.prank(_buyer(i));
            tree.claim();
            assertEq(_buyer(i).balance, 0.017 ether);
        }
        assertEq(tree.treasury(), 0);
        _accounting();
    }

    // ---------------------------------------------------------------- judge kept apart from owner roles

    function testJudgeCannotBeOwnerPendingOwnerOrFeeBeneficiary() public {
        address successor = makeAddr("successor");
        vm.startPrank(OWNER);
        vm.expectRevert(ImdChristmasTree.InvalidConfiguration.selector);
        tree.setJudge(OWNER);
        tree.transferOwnership(successor);
        vm.expectRevert(ImdChristmasTree.InvalidConfiguration.selector);
        tree.setJudge(successor);
        vm.stopPrank();
        assertEq(tree.judge(), address(0));

        vm.prank(successor);
        tree.acceptOwnership();
        vm.startPrank(successor);
        // The previous owner is still the immutable fee beneficiary.
        vm.expectRevert(ImdChristmasTree.InvalidConfiguration.selector);
        tree.setJudge(OWNER);
        vm.expectRevert(ImdChristmasTree.InvalidConfiguration.selector);
        tree.setJudge(successor);
        tree.setJudge(judge);
        vm.stopPrank();
        assertEq(tree.judge(), judge);
    }

    function testLaunchRefusesJudgeThatLaterTookAnOwnerRole() public {
        _configureExceptJudge();
        vm.startPrank(OWNER);
        tree.setJudge(judge);
        // The configured judge is nominated as owner afterwards.
        tree.transferOwnership(judge);
        vm.expectRevert(ImdChristmasTree.InvalidConfiguration.selector);
        tree.launch();
        vm.stopPrank();

        vm.prank(judge);
        tree.acceptOwnership();
        vm.startPrank(judge);
        vm.expectRevert(ImdChristmasTree.InvalidConfiguration.selector);
        tree.launch();
        assertFalse(tree.launched());

        address otherJudge = makeAddr("other judge");
        tree.setJudge(otherJudge);
        tree.launch();
        vm.stopPrank();
        assertTrue(tree.launched());
        assertEq(tree.judge(), otherJudge);
    }

    /// Audit finding 87d53a40 as reported: the owner may not hold the judge role, so it cannot
    /// settle the gift pool to addresses of its choosing.
    function testOwnerCannotSettle() public {
        _launch();
        _buyStars(20, "");
        _freeWishes(10);
        vm.warp(deadline);
        vm.prank(OWNER);
        vm.expectRevert(ImdChristmasTree.Unauthorized.selector);
        tree.settle(_firstTen());
        vm.prank(OWNER);
        vm.expectRevert(ImdChristmasTree.Unauthorized.selector);
        tree.declareShortfall();
        assertEq(tree.treasury(), 0.34 ether);
    }

    // ---------------------------------------------------------------- judge-declared shortfall

    /// Audit finding f9e7850e: seven free wishes lift three genuine entries to ten recorded ones.
    /// Refunds no longer wait for the whole window: the judge declares the shortfall.
    function testJudgeDeclaresShortfallWhenFreeWishesReachTheThreshold() public {
        _launch();
        _buyStars(3, "real");
        vm.warp(deadline - 1);
        _freeWishes(7);
        vm.warp(deadline);
        assertEq(tree.wishCount(), 10);
        assertEq(tree.treasury(), 0.051 ether);

        // Unchanged: ten recorded wishes alone keep refunds closed during the window.
        assertFalse(tree.refundsAvailable());
        vm.prank(_buyer(0));
        vm.expectRevert(ImdChristmasTree.RefundUnavailable.selector);
        tree.refund();

        vm.expectEmit(true, false, false, true, address(tree));
        emit ShortfallDeclared(judge);
        vm.expectEmit(false, false, false, true, address(tree));
        emit RefundingStarted();
        vm.prank(judge);
        tree.declareShortfall();

        assertEq(uint256(tree.outcome()), uint256(ImdChristmasTree.Outcome.Refunding));
        assertTrue(tree.refundsAvailable());
        assertEq(tree.treasury(), 0.051 ether);

        // Settlement is closed for good, and the declaration cannot be repeated.
        vm.startPrank(judge);
        vm.expectRevert(ImdChristmasTree.SettlementUnavailable.selector);
        tree.settle(_firstTen());
        vm.expectRevert(ImdChristmasTree.RefundUnavailable.selector);
        tree.declareShortfall();
        vm.stopPrank();

        // A free entrant has nothing to refund; each buyer recovers exactly its gift contribution.
        vm.prank(_spammer(0));
        vm.expectRevert(ImdChristmasTree.NothingToClaim.selector);
        tree.refund();
        for (uint256 i; i < 3; ++i) {
            vm.prank(_buyer(i));
            tree.refund();
            assertEq(tree.claimable(_buyer(i)), 0.017 ether);
            assertEq(tree.treasuryContribution(_buyer(i)), 0);
            vm.prank(_buyer(i));
            tree.claim();
            assertEq(_buyer(i).balance, 0.017 ether);
        }
        assertEq(tree.treasury(), 0);
        // Founder and operations credit is untouched by the refund.
        assertEq(tree.claimable(OWNER), 0.009 ether);
        _accounting();

        // Still refunding after the window ends.
        vm.warp(deadline + WINDOW);
        assertTrue(tree.refundsAvailable());
        vm.prank(judge);
        vm.expectRevert(ImdChristmasTree.SettlementUnavailable.selector);
        tree.settle(_firstTen());
    }

    function testDeclareShortfallIsJudgeOnlyAndOnlyAfterTheDeadline() public {
        // Before launch nothing can be declared, even by a configured judge after a set deadline.
        _configureExceptJudge();
        vm.prank(OWNER);
        tree.setJudge(judge);
        vm.warp(deadline);
        vm.prank(judge);
        vm.expectRevert(ImdChristmasTree.RefundUnavailable.selector);
        tree.declareShortfall();
        assertEq(uint256(tree.outcome()), uint256(ImdChristmasTree.Outcome.Pending));

        vm.warp(START);
        vm.prank(OWNER);
        tree.launch();
        _buyStars(10, "wish");

        vm.warp(deadline - 1);
        vm.prank(judge);
        vm.expectRevert(ImdChristmasTree.RefundUnavailable.selector);
        tree.declareShortfall();

        vm.warp(deadline);
        vm.prank(OWNER);
        vm.expectRevert(ImdChristmasTree.Unauthorized.selector);
        tree.declareShortfall();
        vm.prank(_buyer(0));
        vm.expectRevert(ImdChristmasTree.Unauthorized.selector);
        tree.declareShortfall();
        assertFalse(tree.refundsAvailable());
        assertEq(uint256(tree.outcome()), uint256(ImdChristmasTree.Outcome.Pending));

        // The judge can still settle normally.
        vm.prank(judge);
        tree.settle(_firstTen());
        assertEq(tree.claimable(_buyer(0)), 0.017 ether);
    }

    function testDeclareShortfallUnavailableAfterSettlement() public {
        _launch();
        _buyStars(10, "wish");
        vm.warp(deadline);
        vm.startPrank(judge);
        tree.settle(_firstTen());
        vm.expectRevert(ImdChristmasTree.RefundUnavailable.selector);
        tree.declareShortfall();
        vm.stopPrank();
        assertEq(uint256(tree.outcome()), uint256(ImdChristmasTree.Outcome.Settled));
        assertFalse(tree.refundsAvailable());
        vm.prank(_buyer(0));
        vm.expectRevert(ImdChristmasTree.RefundUnavailable.selector);
        tree.refund();
        _accounting();
    }

    /// The declaration is also accepted where refunds are already open; it changes no balance.
    function testDeclareShortfallIsHarmlessWhereRefundsAreAlreadyOpen() public {
        _launch();
        _buyStars(3, "real");
        vm.warp(deadline);
        assertTrue(tree.refundsAvailable());
        vm.prank(judge);
        tree.declareShortfall();
        assertTrue(tree.refundsAvailable());
        assertEq(tree.treasury(), 0.051 ether);
        vm.prank(_buyer(1));
        tree.refund();
        assertEq(tree.claimable(_buyer(1)), 0.017 ether);
        _accounting();
    }

    /// A refund that was started without a declaration closes the declaration too.
    function testDeclareShortfallUnavailableOnceRefundingStarted() public {
        _launch();
        _buyStars(10, "wish");
        vm.warp(deadline + WINDOW);
        vm.prank(_buyer(0));
        tree.refund();
        vm.prank(judge);
        vm.expectRevert(ImdChristmasTree.RefundUnavailable.selector);
        tree.declareShortfall();
    }

    // ---------------------------------------------------------------- referral rule, unchanged

    /// Audit finding 6c4008be, left as the brief states it: a referrer is any other address that
    /// already owns an ornament. One person using two addresses is not distinguishable on chain.
    function testReferralRuleIsAddressBasedAsApproved() public {
        _launch();
        address first = makeAddr("first address");
        address second = makeAddr("second address");
        vm.deal(first, 1 ether);
        vm.deal(second, 1 ether);

        vm.prank(first);
        tree.buy{value: 0.001 ether}(0, 1, 0, "", address(0));
        uint256 treasuryBefore = tree.treasury();

        // Naming oneself is ignored: 85% to gifts.
        vm.prank(first);
        tree.buy{value: 0.02 ether}(1, 7, 0, "", first);
        assertEq(tree.treasury() - treasuryBefore, 0.017 ether);
        assertEq(tree.claimable(first), 0);

        // Another address naming an ornament owner is a valid referral: 60% to gifts, 25% to the referrer.
        treasuryBefore = tree.treasury();
        vm.prank(second);
        tree.buy{value: 0.02 ether}(2, 7, 0, "", first);
        assertEq(tree.treasury() - treasuryBefore, 0.012 ether);
        assertEq(tree.claimable(first), 0.005 ether);
        assertEq(tree.treasuryContribution(second), 0.012 ether);
        _accounting();

        uint256 balanceBefore = first.balance;
        vm.prank(first);
        tree.claim();
        assertEq(first.balance - balanceBefore, 0.005 ether);
        _accounting();
    }
}
