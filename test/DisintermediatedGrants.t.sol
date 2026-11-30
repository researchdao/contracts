// SPDX-License-Identifier: MIT
pragma solidity ^0.8.27;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {DisintermediatedGrants} from "../contracts/DisintermediatedGrants.sol";
import {DisintermediatedGrantsSetup} from "./utils/DisintermediatedGrantsSetup.sol";

/// @dev Port of the original Hardhat test suite. Test names mirror its `describe`/`it` names.
contract DisintermediatedGrantsTest is DisintermediatedGrantsSetup {
    // ---------------------------------------------------------------------
    // deployment
    // ---------------------------------------------------------------------

    function test_Deployment_FailsIfMultisigIsZeroAddress() public {
        vm.expectRevert(DisintermediatedGrants.MultisigIsZeroAddress.selector);
        new DisintermediatedGrants(address(0), MAX_DONATION_GRACE_PERIOD);
    }

    function test_Deployment_SetsMultisigAndMaxGracePeriod() public view {
        assertEq(dg.multisig(), multisig);
        assertEq(dg.maxDonationGracePeriod(), MAX_DONATION_GRACE_PERIOD);
        assertFalse(dg.retired());
    }

    // ---------------------------------------------------------------------
    // donors
    // ---------------------------------------------------------------------

    function test_Donors_CannotBeWhitelistedByNonMultisig() public {
        assertFalse(dg.donorWhitelisted(alice));
        vm.prank(eve);
        vm.expectRevert(DisintermediatedGrants.CallerIsNotMultisig.selector);
        dg.whitelistDonor(eve);
    }

    function test_Donors_CannotBeWhitelistedIfContractHasRetired() public {
        _retire();
        vm.prank(multisig);
        vm.expectRevert(DisintermediatedGrants.ContractHasRetired.selector);
        dg.whitelistDonor(alice);
    }

    function test_Donors_CanBeWhitelistedByMultisig() public {
        assertFalse(dg.donorWhitelisted(alice));
        vm.expectEmit(address(dg));
        emit DisintermediatedGrants.WhitelistDonor(alice);
        vm.prank(multisig);
        dg.whitelistDonor(alice);
        assertTrue(dg.donorWhitelisted(alice));
    }

    // ---------------------------------------------------------------------
    // donations
    // ---------------------------------------------------------------------

    function test_Donations_CannotBeMadeByNonWhitelistedDonors() public {
        vm.prank(eve);
        vm.expectRevert(DisintermediatedGrants.CallerIsNotWhitelistedDonor.selector);
        dg.donate(address(token), TEST_DONATION_AMOUNT, TEST_GRACE_PERIOD);
    }

    function test_Donations_FailIfDonorBalanceCannotCoverCommitment() public {
        _whitelist(alice);
        uint256 donationAmount = token.balanceOf(alice) + 1;
        vm.startPrank(alice);
        token.approve(address(dg), donationAmount);
        vm.expectRevert(DisintermediatedGrants.InsufficientBalanceForCommitment.selector);
        dg.donate(address(token), donationAmount, TEST_GRACE_PERIOD);
        vm.stopPrank();
    }

    function test_Donations_FailIfDonorAllowanceCannotCoverCommitment() public {
        _whitelist(alice);
        uint256 donorBalance = token.balanceOf(alice);
        vm.startPrank(alice);
        token.approve(address(dg), donorBalance - 1);
        vm.expectRevert(DisintermediatedGrants.InsufficientAllowanceForCommitment.selector);
        dg.donate(address(token), donorBalance, TEST_GRACE_PERIOD);
        vm.stopPrank();
    }

    function test_Donations_FailIfCommitmentIsZero() public {
        _whitelist(alice);
        vm.prank(alice);
        vm.expectRevert(DisintermediatedGrants.CommitmentIsZero.selector);
        dg.donate(address(token), 0, TEST_GRACE_PERIOD);
    }

    function test_Donations_FailIfGracePeriodIsTooLong() public {
        _whitelist(alice);
        uint32 gracePeriod = dg.maxDonationGracePeriod() + 1;
        vm.prank(alice);
        vm.expectRevert(DisintermediatedGrants.GracePeriodTooLong.selector);
        dg.donate(address(token), TEST_DONATION_AMOUNT, gracePeriod);
    }

    function test_Donations_FailIfContractHasRetired() public {
        _retire();
        vm.prank(alice);
        vm.expectRevert(DisintermediatedGrants.ContractHasRetired.selector);
        dg.donate(address(token), TEST_DONATION_AMOUNT, TEST_GRACE_PERIOD);
    }

    function test_Donations_CanBeMadeByWhitelistedDonors() public {
        uint256 initialDonorBalance = token.balanceOf(alice);
        _whitelist(alice);
        uint256 donationId = dg.donationCount();

        vm.startPrank(alice);
        token.approve(address(dg), TEST_DONATION_AMOUNT);
        vm.expectEmit(address(dg));
        emit DisintermediatedGrants.Donate(
            TEST_DONATION_AMOUNT,
            DisintermediatedGrants.Donation({donor: alice, token: address(token), gracePeriod: TEST_GRACE_PERIOD})
        );
        dg.donate(address(token), TEST_DONATION_AMOUNT, TEST_GRACE_PERIOD);
        vm.stopPrank();

        DisintermediatedGrants.Donation memory donation = _donation(donationId);
        assertEq(dg.donationCount(), donationId + 1);
        assertEq(donation.donor, alice);
        assertEq(donation.token, address(token));
        assertEq(donation.gracePeriod, TEST_GRACE_PERIOD);
        assertEq(token.allowance(donation.donor, address(dg)), TEST_DONATION_AMOUNT);
        assertEq(token.balanceOf(alice), initialDonorBalance);
    }

    // ---------------------------------------------------------------------
    // grant proposals
    // ---------------------------------------------------------------------

    function test_GrantProposals_CannotBeCreatedByNonMultisig() public {
        uint256 donationId = _defaultDonation();
        vm.prank(eve);
        vm.expectRevert(DisintermediatedGrants.CallerIsNotMultisig.selector);
        dg.proposeGrant(_proposal(donationId, eve, TEST_DONATION_AMOUNT));
    }

    function test_GrantProposals_FailIfDonationDoesNotExist() public {
        vm.prank(multisig);
        vm.expectRevert(DisintermediatedGrants.DonationDoesNotExist.selector);
        dg.proposeGrant(_proposal(404, eve, TEST_DONATION_AMOUNT));
    }

    function test_GrantProposals_FailIfRecipientIsZeroAddress() public {
        uint256 donationId = _defaultDonation();
        vm.prank(multisig);
        vm.expectRevert(DisintermediatedGrants.RecipientIsZeroAddress.selector);
        dg.proposeGrant(_proposal(donationId, address(0), TEST_DONATION_AMOUNT));
    }

    function test_GrantProposals_FailIfAmountIsZero() public {
        uint256 donationId = _defaultDonation();
        vm.prank(multisig);
        vm.expectRevert(DisintermediatedGrants.GrantAmountIsZero.selector);
        dg.proposeGrant(_proposal(donationId, bob, 0));
    }

    function test_MultipleGrantProposals_FailIfAnyProposalIsInvalid() public {
        DisintermediatedGrants.GrantProposal[] memory proposals = _twoProposals();
        proposals[1].amount = 0;
        vm.prank(multisig);
        vm.expectRevert(DisintermediatedGrants.GrantAmountIsZero.selector);
        dg.proposeGrants(proposals);
        assertEq(dg.grantCount(), 0);
    }

    function test_GrantProposals_FailIfContractHasRetired() public {
        uint256 donationId = _defaultDonation();
        _retire();
        vm.prank(multisig);
        vm.expectRevert(DisintermediatedGrants.ContractHasRetired.selector);
        dg.proposeGrant(_proposal(donationId, bob, TEST_DONATION_AMOUNT));
    }

    function test_GrantProposals_CanBeCreatedByMultisig() public {
        uint256 donationId = _defaultDonation();
        uint256 grantId = dg.grantCount();

        vm.expectEmit(address(dg));
        emit DisintermediatedGrants.ProposeGrant(DisintermediatedGrants.Grant({
                donationId: donationId,
                recipient: bob,
                amount: TEST_DONATION_AMOUNT,
                disbursed: false,
                proposedAt: block.timestamp
            }));
        vm.prank(multisig);
        dg.proposeGrant(_proposal(donationId, bob, TEST_DONATION_AMOUNT));

        DisintermediatedGrants.Grant memory grant = _grant(grantId);
        assertEq(dg.grantCount(), grantId + 1);
        assertEq(grant.donationId, donationId);
        assertEq(grant.recipient, bob);
        assertEq(grant.amount, TEST_DONATION_AMOUNT);
        assertFalse(grant.disbursed);
        assertEq(grant.proposedAt, block.timestamp);
    }

    // ---------------------------------------------------------------------
    // multiple grant proposals
    // ---------------------------------------------------------------------

    function _twoProposals() internal returns (DisintermediatedGrants.GrantProposal[] memory proposals) {
        uint256 donationAId = _defaultDonation();
        uint256 donationBId = _defaultDonation();
        proposals = new DisintermediatedGrants.GrantProposal[](2);
        proposals[0] = _proposal(donationAId, bob, TEST_DONATION_AMOUNT);
        proposals[1] = _proposal(donationBId, bob, TEST_DONATION_AMOUNT);
    }

    function test_MultipleGrantProposals_CannotBeCreatedByNonMultisigAccounts() public {
        DisintermediatedGrants.GrantProposal[] memory proposals = _twoProposals();
        vm.prank(eve);
        vm.expectRevert(DisintermediatedGrants.CallerIsNotMultisig.selector);
        dg.proposeGrants(proposals);
    }

    function test_MultipleGrantProposals_EmptyBatchCannotBeSubmittedByNonMultisig() public {
        vm.prank(eve);
        vm.expectRevert(DisintermediatedGrants.CallerIsNotMultisig.selector);
        dg.proposeGrants(new DisintermediatedGrants.GrantProposal[](0));
    }

    function test_MultipleGrantProposals_FailIfContractHasRetired() public {
        DisintermediatedGrants.GrantProposal[] memory proposals = _twoProposals();
        _retire();
        vm.prank(multisig);
        vm.expectRevert(DisintermediatedGrants.ContractHasRetired.selector);
        dg.proposeGrants(proposals);
    }

    function test_MultipleGrantProposals_EmptyBatchFailsIfContractHasRetired() public {
        _retire();
        vm.prank(multisig);
        vm.expectRevert(DisintermediatedGrants.ContractHasRetired.selector);
        dg.proposeGrants(new DisintermediatedGrants.GrantProposal[](0));
    }

    function test_MultipleGrantProposals_CanBeCreatedByMultisig() public {
        DisintermediatedGrants.GrantProposal[] memory proposals = _twoProposals();
        uint256 grantCount = dg.grantCount();

        for (uint256 i = 0; i < proposals.length; i++) {
            vm.expectEmit(address(dg));
            emit DisintermediatedGrants.ProposeGrant(DisintermediatedGrants.Grant({
                    donationId: proposals[i].donationId,
                    recipient: proposals[i].recipient,
                    amount: proposals[i].amount,
                    disbursed: false,
                    proposedAt: block.timestamp
                }));
        }
        vm.prank(multisig);
        dg.proposeGrants(proposals);

        assertEq(dg.grantCount(), grantCount + 2);
        assertEq(_grant(grantCount).proposedAt, block.timestamp);
        assertEq(_grant(grantCount + 1).proposedAt, block.timestamp);
    }

    // ---------------------------------------------------------------------
    // grant disbursals
    // ---------------------------------------------------------------------

    /// @dev Donation + proposal by alice to bob, with the grace period already over.
    function _disbursableGrant() internal returns (uint256 grantId) {
        uint256 donationId = _defaultDonation();
        grantId = _propose(donationId, bob, TEST_DONATION_AMOUNT);
        vm.warp(block.timestamp + TEST_GRACE_PERIOD);
    }

    function test_GrantDisbursals_FailIfGrantHasAlreadyBeenDisbursed() public {
        uint256 grantId = _disbursableGrant();
        dg.disburseGrant(grantId);
        vm.prank(bob);
        vm.expectRevert(DisintermediatedGrants.GrantAlreadyDisbursed.selector);
        dg.disburseGrant(grantId);
    }

    function test_GrantDisbursals_FailIfGrantDoesNotExist() public {
        vm.prank(bob);
        vm.expectRevert(DisintermediatedGrants.GrantDoesNotExist.selector);
        dg.disburseGrant(404);
    }

    function test_GrantDisbursals_FailIfDonationGracePeriodHasNotEnded() public {
        uint256 donationId = _defaultDonation();
        uint256 grantId = _propose(donationId, bob, TEST_DONATION_AMOUNT);
        vm.prank(bob);
        vm.expectRevert(DisintermediatedGrants.GracePeriodHasNotEnded.selector);
        dg.disburseGrant(grantId);
    }

    function test_GrantDisbursals_FailIfDonorHasRemovedAllowance() public {
        uint256 grantId = _disbursableGrant();
        vm.prank(alice);
        token.approve(address(dg), 0);
        vm.expectRevert(DisintermediatedGrants.InsufficientDonorAllowance.selector);
        dg.disburseGrant(grantId);
    }

    function test_GrantDisbursals_FailIfDonationExceedsDonorBalance() public {
        uint256 donorBalance = token.balanceOf(alice);
        uint256 donationId = _donate(alice, donorBalance, TEST_GRACE_PERIOD);
        vm.prank(alice);
        assertTrue(token.transfer(bob, donorBalance));
        uint256 grantId = _propose(donationId, bob, donorBalance);
        vm.warp(block.timestamp + TEST_GRACE_PERIOD);
        vm.prank(bob);
        vm.expectRevert(DisintermediatedGrants.InsufficientDonorBalance.selector);
        dg.disburseGrant(grantId);
    }

    function test_GrantDisbursals_FailIfContractHasRetired() public {
        uint256 grantId = _disbursableGrant();
        _retire();
        vm.prank(bob);
        vm.expectRevert(DisintermediatedGrants.ContractHasRetired.selector);
        dg.disburseGrant(grantId);
    }

    function test_GrantDisbursals_TransferGrantAmountToRecipient() public {
        uint256 grantId = _disbursableGrant();
        uint256 donorBalance = token.balanceOf(alice);
        uint256 recipientBalance = token.balanceOf(bob);
        DisintermediatedGrants.Grant memory expected = _grant(grantId);
        expected.disbursed = true;

        vm.expectEmit(address(dg));
        emit DisintermediatedGrants.DisburseGrant(expected);
        vm.expectEmit(address(token));
        emit IERC20.Transfer(alice, bob, expected.amount);
        vm.prank(bob);
        dg.disburseGrant(grantId);

        assertTrue(_grant(grantId).disbursed);
        assertEq(token.balanceOf(alice), donorBalance - expected.amount);
        assertEq(token.balanceOf(bob), recipientBalance + expected.amount);
    }

    // ---------------------------------------------------------------------
    // retirement
    // ---------------------------------------------------------------------

    function test_Retirement_CannotBeImposedByNonMultisig() public {
        vm.prank(eve);
        vm.expectRevert(DisintermediatedGrants.CallerIsNotMultisig.selector);
        dg.retire();
    }

    function test_Retirement_CannotBeImposedIfContractHasAlreadyRetired() public {
        _retire();
        vm.prank(multisig);
        vm.expectRevert(DisintermediatedGrants.ContractHasRetired.selector);
        dg.retire();
    }

    function test_Retirement_CanBeImposedByMultisig() public {
        vm.expectEmit(address(dg));
        emit DisintermediatedGrants.Retire();
        vm.prank(multisig);
        dg.retire();
        assertTrue(dg.retired());
    }

    // ---------------------------------------------------------------------
    // native transfers
    // ---------------------------------------------------------------------

    function test_NativeTransfers_NotPermitted() public {
        vm.deal(alice, 1 ether);
        vm.prank(alice);
        (bool success, bytes memory revertData) = address(dg).call{value: 100}("");
        assertFalse(success);
        assertEq(revertData, abi.encodeWithSelector(DisintermediatedGrants.DepositsNotPermitted.selector));
        assertEq(address(dg).balance, 0);
    }
}
