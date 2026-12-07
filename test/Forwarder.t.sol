// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Base} from "./Base.t.sol";
import {StealthForwarder, Sponsor, IRegistryView, IGasTank} from "../src/StealthForwarder.sol";
import {StealthDelegate} from "../src/StealthDelegate.sol";
import {SafeERC20} from "../src/lib/SafeERC20.sol";
import {ECDSA} from "../src/lib/ECDSA.sol";

/// @notice Tries two withdrawals in one transaction.
contract DoubleRelayer {
    function run(
        StealthForwarder f,
        StealthForwarder.Withdrawal calldata a,
        bytes calldata sa,
        StealthForwarder.Withdrawal calldata b,
        bytes calldata sb,
        StealthForwarder.Pull calldata p
    ) external {
        Sponsor memory none;
        f.withdraw(a, sa, p, 0, none);
        f.withdraw(b, sb, p, 0, none);
    }
}

contract ForwarderTest is Base {
    // ------------------------------------------------------------ permit path ($EPH supports EIP-2612)

    function test_permit_withdraw_paysRecipientAndRelayer() public {
        StealthForwarder.Withdrawal memory w = _w(address(eph), 50_000e18, 500e18);
        bytes memory sig = _signW(w);
        StealthForwarder.Pull memory p = _permitPull(w.amount);
        vm.prank(relayer);
        bytes32 d = fwd.withdraw(w, sig, p, 400e18, _noSponsor());
        assertEq(eph.balanceOf(recipient), 49_600e18);
        assertEq(eph.balanceOf(stealth), 0);
        assertEq(eph.balanceOf(relayer), 10 * BOND + 400e18);
        assertEq(eph.balanceOf(address(fwd)), 0, "forwarder never holds funds");
        (uint64 at, address by) = fwd.executions(d);
        assertEq(at, _now());
        assertEq(by, relayer);
        assertEq(stealth.balance, 0, "stealth address never needed ETH");
    }

    function test_permit_frontRunPermitStillWorks() public {
        StealthForwarder.Withdrawal memory w = _w(address(eph), 10_000e18, 0);
        bytes memory sig = _signW(w);
        StealthForwarder.Pull memory p = _permitPull(w.amount);
        // Someone copies the permit from the mempool and submits it first.
        eph.permit(stealth, address(fwd), w.amount, p.permitDeadline, p.v, p.r, p.s);
        vm.prank(relayer);
        fwd.withdraw(w, sig, p, 0, _noSponsor());
        assertEq(eph.balanceOf(recipient), 10_000e18);
    }

    function test_permit_zeroFee() public {
        StealthForwarder.Withdrawal memory w = _w(address(eph), 1e18, 0);
        bytes memory sig = _signW(w);
        StealthForwarder.Pull memory p = _permitPull(w.amount);
        vm.prank(relayer);
        fwd.withdraw(w, sig, p, 0, _noSponsor());
        assertEq(eph.balanceOf(recipient), 1e18);
    }

    // ------------------------------------------------------------ Permit2 path

    function test_permit2_withdraw() public {
        // The stealth address approved Permit2 earlier (for example in a 7702 batch or a wallet flow).
        vm.prank(stealth);
        plain.approve(permit2, type(uint256).max);
        StealthForwarder.Withdrawal memory w = _w(address(plain), 1_000e6, 10e6);
        bytes memory sig = _signW(w);
        StealthForwarder.Pull memory p = _permit2Pull(address(plain), w.amount, w.maxFee, 7);
        vm.prank(relayer);
        fwd.withdraw(w, sig, p, 10e6, _noSponsor());
        assertEq(plain.balanceOf(recipient), 990e6);
        assertEq(plain.balanceOf(relayer), 10e6);
        assertEq(plain.balanceOf(stealth), 0);
    }

    function test_permit2_feeAboveSignedMaxReverts() public {
        vm.prank(stealth);
        plain.approve(permit2, type(uint256).max);
        StealthForwarder.Withdrawal memory w = _w(address(plain), 1_000e6, 10e6);
        bytes memory sig = _signW(w);
        StealthForwarder.Pull memory p = _permit2Pull(address(plain), w.amount, 5e6, 8); // permit2 cap 5
        vm.prank(relayer);
        vm.expectRevert();
        fwd.withdraw(w, sig, p, 10e6, _noSponsor());
    }

    // ------------------------------------------------------------ EIP-7702 delegate path

    function test_delegate7702_plainToken() public {
        vm.signAndAttachDelegation(address(delegate), stealthPk);
        StealthForwarder.Withdrawal memory w = _w(address(plain), 1_000e6, 20e6);
        bytes memory sig = _signW(w);
        vm.prank(relayer);
        fwd.withdraw(w, sig, _delegatePull(), 15e6, _noSponsor());
        assertEq(plain.balanceOf(recipient), 985e6);
        assertEq(plain.balanceOf(relayer), 15e6);
    }

    function test_delegate7702_noReturnToken() public {
        vm.signAndAttachDelegation(address(delegate), stealthPk);
        StealthForwarder.Withdrawal memory w = _w(address(noret), 500e6, 0);
        bytes memory sig = _signW(w);
        vm.prank(relayer);
        fwd.withdraw(w, sig, _delegatePull(), 0, _noSponsor());
        assertEq(noret.balanceOf(recipient), 500e6);
    }

    function test_delegate7702_ephToken() public {
        vm.signAndAttachDelegation(address(delegate), stealthPk);
        StealthForwarder.Withdrawal memory w = _w(address(eph), 50_000e18, 100e18);
        bytes memory sig = _signW(w);
        vm.prank(relayer);
        fwd.withdraw(w, sig, _delegatePull(), 100e18, _noSponsor());
        assertEq(eph.balanceOf(recipient), 49_900e18);
    }

    function test_delegate_onlyForwarderCanPull() public {
        vm.signAndAttachDelegation(address(delegate), stealthPk);
        vm.prank(relayer);
        vm.expectRevert(StealthDelegate.OnlyForwarder.selector);
        StealthDelegate(stealth).pull(address(plain), relayer, 1);
    }

    function test_delegate_withoutDelegationReverts() public {
        StealthForwarder.Withdrawal memory w = _w(address(plain), 1_000e6, 0);
        bytes memory sig = _signW(w);
        vm.prank(relayer);
        vm.expectRevert();
        fwd.withdraw(w, sig, _delegatePull(), 0, _noSponsor());
    }

    // ------------------------------------------------------------ signed limits

    function test_revert_feeAboveMaxFee() public {
        StealthForwarder.Withdrawal memory w = _w(address(eph), 10_000e18, 10e18);
        bytes memory sig = _signW(w);
        StealthForwarder.Pull memory p = _permitPull(w.amount);
        vm.prank(relayer);
        vm.expectRevert(StealthForwarder.FeeTooHigh.selector);
        fwd.withdraw(w, sig, p, 11e18, _noSponsor());
    }

    function test_revert_feeAboveProtocolCap() public {
        // User signs a generous max fee, but the protocol cap (3% by default) still applies.
        StealthForwarder.Withdrawal memory w = _w(address(eph), 10_000e18, 5_000e18);
        bytes memory sig = _signW(w);
        StealthForwarder.Pull memory p = _permitPull(w.amount);
        vm.prank(relayer);
        vm.expectRevert(StealthForwarder.FeeTooHigh.selector);
        fwd.withdraw(w, sig, p, 301e18, _noSponsor());
        vm.prank(relayer);
        fwd.withdraw(w, sig, p, 300e18, _noSponsor());
    }

    function test_revert_expired() public {
        StealthForwarder.Withdrawal memory w = _w(address(eph), 1e18, 0);
        bytes memory sig = _signW(w);
        StealthForwarder.Pull memory p = _permitPull(w.amount);
        _skip(1 days + 1);
        vm.prank(relayer);
        vm.expectRevert(StealthForwarder.Expired.selector);
        fwd.withdraw(w, sig, p, 0, _noSponsor());
    }

    function test_revert_notBefore_userChosenDelay() public {
        StealthForwarder.Withdrawal memory w = _w(address(eph), 1e18, 0);
        w.notBefore = uint64(_now() + 3 hours);
        bytes memory sig = _signW(w);
        StealthForwarder.Pull memory p = _permitPull(w.amount);
        vm.prank(relayer);
        vm.expectRevert(StealthForwarder.NotYet.selector);
        fwd.withdraw(w, sig, p, 0, _noSponsor());
        _skip(3 hours);
        vm.prank(relayer);
        fwd.withdraw(w, sig, p, 0, _noSponsor());
    }

    function test_exclusiveWindow() public {
        StealthForwarder.Withdrawal memory w = _w(address(eph), 1e18, 0);
        w.exclusiveRelayer = relayer;
        w.exclusiveUntil = uint64(_now() + 10 minutes);
        bytes memory sig = _signW(w);
        StealthForwarder.Pull memory p = _permitPull(w.amount);
        vm.prank(relayer2);
        vm.expectRevert(StealthForwarder.Exclusive.selector);
        fwd.withdraw(w, sig, p, 0, _noSponsor());
        _skip(10 minutes);
        vm.prank(relayer2);
        fwd.withdraw(w, sig, p, 0, _noSponsor());
    }

    function test_revert_replay() public {
        StealthForwarder.Withdrawal memory w = _w(address(eph), 1e18, 0);
        bytes memory sig = _signW(w);
        StealthForwarder.Pull memory p = _permitPull(w.amount);
        vm.prank(relayer);
        fwd.withdraw(w, sig, p, 0, _noSponsor());
        vm.prank(relayer2);
        vm.expectRevert(StealthForwarder.AlreadyExecuted.selector);
        fwd.withdraw(w, sig, p, 0, _noSponsor());
    }

    function test_revert_wrongSigner() public {
        StealthForwarder.Withdrawal memory w = _w(address(eph), 1e18, 0);
        bytes memory sig = _sign(relayerPk, fwd.hashWithdrawal(w));
        StealthForwarder.Pull memory p = _permitPull(w.amount);
        vm.prank(relayer);
        vm.expectRevert(StealthForwarder.BadSigner.selector);
        fwd.withdraw(w, sig, p, 0, _noSponsor());
    }

    function test_revert_tamperedRecipient() public {
        StealthForwarder.Withdrawal memory w = _w(address(eph), 1e18, 0);
        bytes memory sig = _signW(w);
        w.recipient = relayer;
        StealthForwarder.Pull memory p = _permitPull(w.amount);
        vm.prank(relayer);
        vm.expectRevert(StealthForwarder.BadSigner.selector);
        fwd.withdraw(w, sig, p, 0, _noSponsor());
    }

    function test_revert_malleableSignature() public {
        StealthForwarder.Withdrawal memory w = _w(address(eph), 1e18, 0);
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(stealthPk, fwd.hashWithdrawal(w));
        uint256 n = 0xfffffffffffffffffffffffffffffffebaaedce6af48a03bbfd25e8cd0364141;
        bytes memory bad = abi.encodePacked(r, bytes32(n - uint256(s)), v == 27 ? uint8(28) : uint8(27));
        StealthForwarder.Pull memory p = _permitPull(w.amount);
        vm.prank(relayer);
        vm.expectRevert(ECDSA.BadSignature.selector);
        fwd.withdraw(w, bad, p, 0, _noSponsor());
    }

    function test_revert_twoWithdrawalsInOneTx() public {
        vm.signAndAttachDelegation(address(delegate), stealthPk);
        StealthForwarder.Withdrawal memory a = _w(address(plain), 100e6, 0);
        StealthForwarder.Withdrawal memory b = _w(address(plain), 100e6, 0);
        b.nonce = 2;
        bytes memory sa = _signW(a);
        bytes memory sb = _signW(b);
        DoubleRelayer dr = new DoubleRelayer();
        vm.expectRevert(StealthForwarder.OneWithdrawalPerTx.selector);
        dr.run(fwd, a, sa, b, sb, _delegatePull());
    }

    function test_twoWithdrawalsInTwoTxs() public {
        vm.signAndAttachDelegation(address(delegate), stealthPk);
        StealthForwarder.Withdrawal memory a = _w(address(plain), 100e6, 0);
        StealthForwarder.Withdrawal memory b = _w(address(plain), 100e6, 0);
        b.nonce = 2;
        bytes memory sa = _signW(a);
        bytes memory sb = _signW(b);
        vm.prank(relayer);
        fwd.withdraw(a, sa, _delegatePull(), 0, _noSponsor());
        vm.prank(relayer);
        fwd.withdraw(b, sb, _delegatePull(), 0, _noSponsor());
        assertEq(plain.balanceOf(recipient), 200e6);
    }

    function test_revert_wireTwice() public {
        vm.expectRevert(StealthForwarder.AlreadyWired.selector);
        fwd.wire(IRegistryView(address(registry)), IGasTank(address(tank)));
    }

    function test_safeERC20_rejectsNonContract() public {
        vm.signAndAttachDelegation(address(delegate), stealthPk);
        StealthForwarder.Withdrawal memory w = _w(makeAddr("notAToken"), 1, 0);
        bytes memory sig = _signW(w);
        vm.prank(relayer);
        vm.expectRevert();
        fwd.withdraw(w, sig, _delegatePull(), 0, _noSponsor());
    }

    // ------------------------------------------------------------ fuzz

    /// @notice Value is conserved: recipient + relayer == amount, and fee never exceeds either cap.
    function testFuzz_conservation(uint256 amount, uint256 maxFee, uint256 fee) public {
        amount = bound(amount, 1, 50_000e18);
        maxFee = bound(maxFee, 0, amount);
        fee = bound(fee, 0, maxFee);
        vm.signAndAttachDelegation(address(delegate), stealthPk);
        StealthForwarder.Withdrawal memory w = _w(address(eph), amount, maxFee);
        bytes memory sig = _signW(w);
        uint256 before = eph.balanceOf(relayer);
        vm.prank(relayer);
        if (fee * 10_000 > amount * 300) {
            vm.expectRevert(StealthForwarder.FeeTooHigh.selector);
            fwd.withdraw(w, sig, _delegatePull(), fee, _noSponsor());
            return;
        }
        fwd.withdraw(w, sig, _delegatePull(), fee, _noSponsor());
        assertEq(eph.balanceOf(recipient) + (eph.balanceOf(relayer) - before), amount);
        assertEq(eph.balanceOf(address(fwd)), 0);
    }
}
