// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "forge-std/Test.sol";
import {ImdChristmasTree} from "../../src/ImdChristmasTree.sol";

contract ClaimCallbackProbe {
    ImdChristmasTree public immutable tree = new ImdChristmasTree(address(this));
    uint256 public callbacks;
    uint256 public received;
    uint256 public observedCredit;
    // The probe is owner and fee beneficiary, so the judge must be another address (role separation).
    address public constant JUDGE = address(0x1D6E);

    function configure(uint256 deadline) external {
        uint16[10] memory shares;
        shares[0] = 10_000;
        tree.setDeadline(deadline);
        tree.setJudge(JUDGE);
        tree.setWinnerSharesBps(shares);
        tree.setSettlementWindow(1 days);
        tree.setFailureRule(ImdChristmasTree.FailureRule.RefundBuyers);
        tree.setJudgingPolicy(sha256("test policy"), "");
        tree.setSlotData(1, sha256("test positions"));
        tree.transferOwnership(address(this));
        tree.launch();
    }

    function claim() external {
        tree.claim();
    }

    function refund() external {
        tree.refund();
    }

    receive() external payable {
        ++callbacks;
        received += msg.value;
        observedCredit = tree.claimable(address(this));
        uint256[10] memory ids;
        uint16[10] memory shares;
        _blocked(abi.encodeCall(tree.claim, ()), 0);
        _blocked(abi.encodeCall(tree.refund, ()), 0);
        _blocked(abi.encodeCall(tree.buy, (2, 1, 0, "callback buy", address(0))), 0.001 ether);
        _blocked(abi.encodeCall(tree.submitWish, ("callback wish")), 0);
        _blocked(abi.encodeCall(tree.settle, (ids)), 0);
        _blocked(abi.encodeCall(tree.declareShortfall, ()), 0);
        _blocked(abi.encodeCall(tree.transferOwnership, (address(1))), 0);
        _blocked(abi.encodeCall(tree.acceptOwnership, ()), 0);
        _blocked(abi.encodeCall(tree.setDeadline, (1)), 0);
        _blocked(abi.encodeCall(tree.setJudge, (address(1))), 0);
        _blocked(abi.encodeCall(tree.setWinnerSharesBps, (shares)), 0);
        _blocked(abi.encodeCall(tree.setSettlementWindow, (1)), 0);
        _blocked(abi.encodeCall(tree.setFailureRule, (ImdChristmasTree.FailureRule.RefundBuyers)), 0);
        _blocked(abi.encodeCall(tree.setJudgingPolicy, (bytes32(uint256(1)), "")), 0);
        _blocked(abi.encodeCall(tree.setSlotData, (1, bytes32(uint256(1)))), 0);
        _blocked(abi.encodeCall(tree.launch, ()), 0);
    }

    function _blocked(bytes memory data, uint256 value) private {
        (bool success, bytes memory reason) = address(tree).call{value: value}(data);
        require(!success && keccak256(reason) == keccak256(abi.encodeWithSelector(ImdChristmasTree.Reentrant.selector)));
    }
}

contract ForcedEther {
    constructor(address payable target) payable {
        selfdestruct(target);
    }
}

contract ClaimCallbacksTest is Test {
    receive() external payable {}

    function testClaimBlocksEveryMutatorDuringDeliveryAndRefundStillWorks() public {
        ClaimCallbackProbe probe = new ClaimCallbackProbe();
        ImdChristmasTree tree = probe.tree();
        uint256 deadline = block.timestamp + 1 days;
        probe.configure(deadline);
        vm.deal(address(probe), 1 ether);
        vm.prank(address(probe));
        tree.buy{value: 0.001 ether}(0, 1, 0, "", address(0));

        probe.claim();
        assertEq(probe.callbacks(), 1);
        assertEq(probe.received(), 0.00015 ether);
        assertEq(probe.observedCredit(), 0);
        assertEq(tree.owner(), address(probe));
        assertEq(tree.pendingOwner(), address(probe));
        assertEq(tree.ornamentCount(), 1);
        assertEq(tree.wishCount(), 0);
        assertEq(tree.treasury(), 0.00085 ether);
        assertEq(tree.totalClaimable(), 0);

        // Refill the fee credit so the receiver can also probe an otherwise available refund.
        vm.deal(address(this), 1 ether);
        tree.buy{value: 0.001 ether}(1, 1, 0, "", address(0));
        vm.warp(deadline);
        probe.claim();
        assertEq(probe.callbacks(), 2);
        assertEq(tree.treasuryContribution(address(probe)), 0.00085 ether);
        assertEq(tree.treasury(), 0.0017 ether);
        probe.refund();
        probe.claim();
        assertEq(probe.received(), 0.00115 ether);
        assertEq(tree.treasuryContribution(address(probe)), 0);
        assertEq(tree.totalClaimable(), 0);
        assertEq(address(tree).balance, tree.treasury());

        vm.expectRevert(ImdChristmasTree.NothingToClaim.selector);
        probe.claim();
        vm.expectRevert(ImdChristmasTree.NothingToClaim.selector);
        probe.refund();
    }

    function testForcedEtherSurvivesCompleteRefundAndClaims() public {
        ClaimCallbackProbe probe = new ClaimCallbackProbe();
        ImdChristmasTree tree = probe.tree();
        uint256 deadline = block.timestamp + 1 days;
        probe.configure(deadline);
        vm.deal(address(probe), 1 ether);
        vm.deal(address(this), 1 ether);
        tree.buy{value: 0.001 ether}(0, 1, 0, "", address(0));
        new ForcedEther{value: 0.5 ether}(payable(address(tree)));
        assertEq(tree.totalClaimable(), 0.00015 ether);
        assertEq(tree.treasury(), 0.00085 ether);
        vm.warp(deadline);
        probe.claim();
        tree.refund();
        vm.prank(address(probe));
        vm.expectRevert(ImdChristmasTree.NothingToClaim.selector);
        tree.claim();
        tree.claim();
        assertEq(tree.totalClaimable(), 0);
        assertEq(tree.treasury(), 0);
        assertEq(address(tree).balance, 0.5 ether);
        vm.prank(address(probe));
        vm.expectRevert(ImdChristmasTree.NothingToClaim.selector);
        tree.claim();
    }
}
