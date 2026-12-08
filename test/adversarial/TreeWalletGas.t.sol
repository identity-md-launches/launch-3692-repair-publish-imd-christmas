// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {WalletGas} from "../properties/WalletGas.sol";
import {ImdChristmasTree} from "../../src/ImdChristmasTree.sol";

/// @dev A smart-wallet payee whose receive hook spends real gas (several fresh storage writes).
contract HeavyPayee {
    uint256[8] public marks;

    receive() external payable {
        for (uint256 i; i < marks.length; ++i) {
            marks[i] = msg.value + i + 1;
        }
    }
}

/// @dev A payee that accepts only when it is given plenty of gas: at a short limit `claim` must
///      revert rather than succeed with the credit gone and the ETH undelivered.
contract PickyPayee {
    receive() external payable {
        require(gasleft() > 200_000, "short");
    }
}

/// @notice `claim` performs the only external call and checks its result; every user and judge
/// entry point is checked at the gas a wallet's estimate sends against gas to spare.
contract TreeWalletGasTest is WalletGas {
    address constant OWNER = 0x48E4E74fE1d0c14404cEB57B9fec5b21329C6ec9;
    uint256 constant START = 1_800_000_000;
    uint256 constant WINDOW = 7 days;

    ImdChristmasTree tree;
    address judge = makeAddr("judge");
    address alice = makeAddr("alice");
    uint256 deadline;

    function setUp() public {
        vm.warp(START);
        tree = new ImdChristmasTree(OWNER);
        deadline = START + 30 days;
        vm.deal(alice, 10 ether);
    }

    function _configure() internal {
        uint16[10] memory shares;
        for (uint256 i; i < 10; ++i) {
            shares[i] = 1000;
        }
        vm.startPrank(OWNER);
        tree.setDeadline(deadline);
        tree.setJudge(judge);
        tree.setWinnerSharesBps(shares);
        tree.setSettlementWindow(WINDOW);
        tree.setFailureRule(ImdChristmasTree.FailureRule.RefundBuyers);
        tree.setJudgingPolicy(sha256("rules"), "");
        tree.setSlotData(1, sha256("slots"));
        vm.stopPrank();
    }

    function _launch() internal {
        _configure();
        vm.prank(OWNER);
        tree.launch();
    }

    function _buy(address buyer, uint16 slot) internal {
        vm.deal(buyer, 1 ether);
        vm.prank(buyer);
        tree.buy{value: 0.02 ether}(slot, 7, 0, "", address(0));
    }

    function testClaimByAnAccountAtWalletGas() public {
        _launch();
        _buy(alice, 0);
        assertSameAtWalletGas(OWNER, address(tree), abi.encodeCall(tree.claim, ()));
        // The helper leaves nothing changed; the real claim then pays in full.
        uint256 before = OWNER.balance;
        vm.prank(OWNER);
        tree.claim();
        assertEq(OWNER.balance - before, 0.003 ether);
    }

    function testClaimByAGasHungryContractWalletAtWalletGas() public {
        _launch();
        HeavyPayee payee = new HeavyPayee();
        _buy(address(payee), 0);
        vm.warp(deadline); // fewer than ten entries: refunds open
        vm.prank(address(payee));
        tree.refund();
        assertSameAtWalletGas(address(payee), address(tree), abi.encodeCall(tree.claim, ()));
        uint256 before = address(payee).balance;
        vm.prank(address(payee));
        tree.claim();
        assertEq(address(payee).balance - before, 0.017 ether);
        assertEq(payee.marks(7), 0.017 ether + 8);
        assertEq(tree.claimable(address(payee)), 0);
    }

    function testClaimToAGasCheckingPayeeAtWalletGas() public {
        _launch();
        PickyPayee payee = new PickyPayee();
        _buy(address(payee), 0);
        vm.warp(deadline);
        vm.prank(address(payee));
        tree.refund();
        assertSameAtWalletGas(address(payee), address(tree), abi.encodeCall(tree.claim, ()));
        // At too little gas the claim reverts and the credit survives.
        vm.prank(address(payee));
        (bool ok,) = address(tree).call{gas: 150_000}(abi.encodeCall(tree.claim, ()));
        assertFalse(ok);
        assertEq(tree.claimable(address(payee)), 0.017 ether);
        assertEq(address(tree).balance, tree.treasury() + tree.totalClaimable());
    }

    function testBuyAndSubmitWishAtWalletGas() public {
        _launch();
        _buy(alice, 0);
        address bob = makeAddr("bob");
        vm.deal(bob, 1 ether);
        assertSameAtWalletGas(
            bob, address(tree), 0.012 ether, abi.encodeCall(tree.buy, (1, 6, 0xffd700, "a wish of some length", alice))
        );
        assertSameAtWalletGas(bob, address(tree), abi.encodeCall(tree.submitWish, ("free wish")));
    }

    function testLaunchSettleRefundAndShortfallAtWalletGas() public {
        _configure();
        assertSameAtWalletGas(OWNER, address(tree), abi.encodeCall(tree.launch, ()));
        vm.prank(OWNER);
        tree.launch();
        for (uint256 i; i < 10; ++i) {
            _buy(address(uint160(0xB000 + i)), uint16(i));
            vm.prank(address(uint160(0xB000 + i)));
            tree.submitWish("wish");
        }
        vm.warp(deadline);
        uint256[10] memory ids;
        for (uint256 i; i < 10; ++i) {
            ids[i] = 9 - i;
        }
        assertSameAtWalletGas(judge, address(tree), abi.encodeCall(tree.settle, (ids)));
        assertSameAtWalletGas(judge, address(tree), abi.encodeCall(tree.declareShortfall, ()));
        vm.prank(judge);
        tree.declareShortfall();
        assertSameAtWalletGas(address(uint160(0xB000)), address(tree), abi.encodeCall(tree.refund, ()));
    }

    function testOwnershipHandoverAtWalletGas() public {
        assertSameAtWalletGas(OWNER, address(tree), abi.encodeCall(tree.transferOwnership, (alice)));
        vm.prank(OWNER);
        tree.transferOwnership(alice);
        assertSameAtWalletGas(alice, address(tree), abi.encodeCall(tree.acceptOwnership, ()));
    }
}
