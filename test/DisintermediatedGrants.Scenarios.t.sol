// SPDX-License-Identifier: MIT
pragma solidity ^0.8.27;

import {DisintermediatedGrants} from "../contracts/DisintermediatedGrants.sol";
import {DisintermediatedGrantsSetup} from "./utils/DisintermediatedGrantsSetup.sol";

/// @dev End-to-end flows, boundary cases and fuzz tests, beyond what the original JS suite covered.
contract DisintermediatedGrantsScenariosTest is DisintermediatedGrantsSetup {
    // ---------------------------------------------------------------------
    // End to end
    // ---------------------------------------------------------------------

    function test_EndToEnd_DonationFundsMultipleGrants() public {
        uint256 donationId = _defaultDonation();
        uint256 grantToBob = _propose(donationId, bob, 60);
        uint256 grantToEve = _propose(donationId, eve, 40);
        vm.warp(block.timestamp + TEST_GRACE_PERIOD);

        dg.disburseGrant(grantToBob);
        dg.disburseGrant(grantToEve);

        assertEq(token.balanceOf(alice), 0);
        assertEq(token.balanceOf(bob), TEST_DONATION_AMOUNT + 60);
        assertEq(token.balanceOf(eve), TEST_DONATION_AMOUNT + 40);
        assertEq(token.allowance(alice, address(dg)), 0);
        assertEq(token.balanceOf(address(dg)), 0);
    }

    function test_EndToEnd_DonorVetoesByRevokingAllowanceThenReinstates() public {
        uint256 grantId = _propose(_defaultDonation(), bob, TEST_DONATION_AMOUNT);
        vm.warp(block.timestamp + TEST_GRACE_PERIOD);

        vm.prank(alice);
        token.approve(address(dg), 0);
        vm.expectRevert(DisintermediatedGrants.InsufficientDonorAllowance.selector);
        dg.disburseGrant(grantId);

        // A pending grant becomes payable again as soon as the allowance is restored.
        vm.prank(alice);
        token.approve(address(dg), TEST_DONATION_AMOUNT);
        dg.disburseGrant(grantId);
        assertTrue(_grant(grantId).disbursed);
    }

    /// @dev Documented limitation: blocking a grant doesn't cancel it. Approving the same token for a new
    /// donation revives the old grant, which anyone can then pay out of the new allowance first.
    function test_EndToEnd_BlockedGrantRevivesWhenDonorApprovesForNewDonation() public {
        uint256 blockedGrantId = _propose(_defaultDonation(), eve, TEST_DONATION_AMOUNT);
        vm.warp(block.timestamp + TEST_GRACE_PERIOD);
        vm.prank(alice);
        token.approve(address(dg), 0);

        // Later, alice donates again, intending the funds for bob.
        uint256 newGrantId = _propose(_defaultDonation(), bob, TEST_DONATION_AMOUNT);
        vm.warp(block.timestamp + TEST_GRACE_PERIOD);

        dg.disburseGrant(blockedGrantId);
        assertEq(token.balanceOf(eve), 2 * TEST_DONATION_AMOUNT);

        vm.expectRevert(DisintermediatedGrants.InsufficientDonorBalance.selector);
        dg.disburseGrant(newGrantId);
    }

    // ---------------------------------------------------------------------
    // Boundaries
    // ---------------------------------------------------------------------

    function test_Boundary_DisbursableExactlyWhenGracePeriodEnds() public {
        uint256 grantId = _propose(_defaultDonation(), bob, TEST_DONATION_AMOUNT);
        uint256 proposedAt = block.timestamp;

        vm.warp(proposedAt + TEST_GRACE_PERIOD - 1);
        vm.expectRevert(DisintermediatedGrants.GracePeriodHasNotEnded.selector);
        dg.disburseGrant(grantId);

        vm.warp(proposedAt + TEST_GRACE_PERIOD);
        dg.disburseGrant(grantId);
        assertTrue(_grant(grantId).disbursed);
    }

    function test_Boundary_ZeroGracePeriodIsDisbursableImmediately() public {
        uint256 donationId = _donate(alice, TEST_DONATION_AMOUNT, 0);
        uint256 grantId = _propose(donationId, bob, TEST_DONATION_AMOUNT);
        dg.disburseGrant(grantId);
        assertTrue(_grant(grantId).disbursed);
    }

    function test_Boundary_GracePeriodEqualToMaximumIsAccepted() public {
        uint256 donationId = _donate(alice, TEST_DONATION_AMOUNT, MAX_DONATION_GRACE_PERIOD);
        assertEq(_donation(donationId).gracePeriod, MAX_DONATION_GRACE_PERIOD);
    }

    function test_Boundary_CommitmentEqualToBalanceAndAllowanceIsAccepted() public {
        uint256 donorBalance = token.balanceOf(alice);
        uint256 donationId = _donate(alice, donorBalance, TEST_GRACE_PERIOD);
        assertEq(_donation(donationId).donor, alice);
    }

    function test_Boundary_GrantForExactDonorBalanceAndAllowanceIsDisbursable() public {
        uint256 donorBalance = token.balanceOf(alice);
        uint256 donationId = _donate(alice, donorBalance, TEST_GRACE_PERIOD);
        uint256 grantId = _propose(donationId, bob, donorBalance);
        vm.warp(block.timestamp + TEST_GRACE_PERIOD);
        dg.disburseGrant(grantId);
        assertEq(token.balanceOf(alice), 0);
    }

    // ---------------------------------------------------------------------
    // Fuzz
    // ---------------------------------------------------------------------

    function testFuzz_Donate_AcceptsGracePeriodUpToMaximum(uint32 _gracePeriod) public {
        _gracePeriod = uint32(bound(_gracePeriod, 0, MAX_DONATION_GRACE_PERIOD));
        uint256 donationId = _donate(alice, TEST_DONATION_AMOUNT, _gracePeriod);
        assertEq(_donation(donationId).gracePeriod, _gracePeriod);
    }

    function testFuzz_Donate_RejectsGracePeriodAboveMaximum(uint32 _gracePeriod) public {
        _gracePeriod = uint32(bound(_gracePeriod, uint256(MAX_DONATION_GRACE_PERIOD) + 1, type(uint32).max));
        _whitelist(alice);
        vm.startPrank(alice);
        token.approve(address(dg), TEST_DONATION_AMOUNT);
        vm.expectRevert(DisintermediatedGrants.GracePeriodTooLong.selector);
        dg.donate(address(token), TEST_DONATION_AMOUNT, _gracePeriod);
        vm.stopPrank();
        assertEq(dg.donationCount(), 0);
    }

    function testFuzz_Donate_ChecksCommitmentAgainstBalanceAndAllowance(
        uint256 _balance,
        uint256 _allowance,
        uint256 _commitment
    ) public {
        address donor = makeAddr("fuzzDonor");
        _balance = bound(_balance, 0, type(uint256).max - token.totalSupply());
        _whitelist(donor);
        vm.startPrank(donor);
        token.mint(_balance);
        token.approve(address(dg), _allowance);

        if (_commitment == 0) {
            vm.expectRevert(DisintermediatedGrants.CommitmentIsZero.selector);
        } else if (_balance < _commitment) {
            vm.expectRevert(DisintermediatedGrants.InsufficientBalanceForCommitment.selector);
        } else if (_allowance < _commitment) {
            vm.expectRevert(DisintermediatedGrants.InsufficientAllowanceForCommitment.selector);
        }
        dg.donate(address(token), _commitment, TEST_GRACE_PERIOD);
        vm.stopPrank();

        // Donating never moves funds.
        assertEq(token.balanceOf(donor), _balance);
        assertEq(token.allowance(donor, address(dg)), _allowance);
    }

    function testFuzz_Disburse_OnlyOnceGracePeriodHasEnded(uint32 _gracePeriod, uint32 _secondsElapsed) public {
        dg = new DisintermediatedGrants(multisig, type(uint32).max);
        uint256 donationId = _donate(alice, TEST_DONATION_AMOUNT, _gracePeriod);
        uint256 grantId = _propose(donationId, bob, TEST_DONATION_AMOUNT);

        vm.warp(block.timestamp + _secondsElapsed);
        if (_secondsElapsed < _gracePeriod) {
            vm.expectRevert(DisintermediatedGrants.GracePeriodHasNotEnded.selector);
        }
        dg.disburseGrant(grantId);
        assertEq(_grant(grantId).disbursed, _secondsElapsed >= _gracePeriod);
    }

    function testFuzz_Disburse_ChecksDonorBalanceAndAllowanceAtDisbursal(
        uint256 _amount,
        uint256 _balanceLeft,
        uint256 _allowanceLeft
    ) public {
        _amount = bound(_amount, 1, TEST_DONATION_AMOUNT);
        _balanceLeft = bound(_balanceLeft, 0, TEST_DONATION_AMOUNT);
        uint256 grantId = _propose(_defaultDonation(), bob, _amount);
        vm.warp(block.timestamp + TEST_GRACE_PERIOD);

        // After donating, alice moves funds away and changes her allowance.
        vm.startPrank(alice);
        assertTrue(token.transfer(eve, TEST_DONATION_AMOUNT - _balanceLeft));
        token.approve(address(dg), _allowanceLeft);
        vm.stopPrank();

        bool payable_ = _balanceLeft >= _amount && _allowanceLeft >= _amount;
        if (_balanceLeft < _amount) {
            vm.expectRevert(DisintermediatedGrants.InsufficientDonorBalance.selector);
        } else if (_allowanceLeft < _amount) {
            vm.expectRevert(DisintermediatedGrants.InsufficientDonorAllowance.selector);
        }
        dg.disburseGrant(grantId);

        assertEq(_grant(grantId).disbursed, payable_);
        assertEq(token.balanceOf(bob), TEST_DONATION_AMOUNT + (payable_ ? _amount : 0));
    }
}
