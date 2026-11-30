// SPDX-License-Identifier: MIT
pragma solidity ^0.8.21;

import {DisintermediatedGrants} from "../contracts/DisintermediatedGrants.sol";
import {DisintermediatedGrantsSetup} from "./utils/DisintermediatedGrantsSetup.sol";
import {FalseReturningERC20, MockTokenBase, NoReturnERC20} from "./mocks/NonStandardERC20s.sol";

/// @dev Each test pins down the contract's CURRENT behavior for a known defect.
/// They pass today on purpose; when a defect is fixed, flip its test to assert the corrected behavior.
contract DisintermediatedGrantsKnownIssuesTest is DisintermediatedGrantsSetup {
    /// @dev Donates `TEST_DONATION_AMOUNT` of `_token` from alice and proposes it all to bob,
    /// with the grace period already over.
    function _disbursableGrantIn(address _token) internal returns (uint256 grantId) {
        MockTokenBase(_token).mint(alice, TEST_DONATION_AMOUNT);
        _whitelist(alice);
        uint256 donationId = dg.donationCount();
        vm.startPrank(alice);
        MockTokenBase(_token).approve(address(dg), TEST_DONATION_AMOUNT);
        dg.donate(_token, TEST_DONATION_AMOUNT, TEST_GRACE_PERIOD);
        vm.stopPrank();
        grantId = _propose(donationId, bob, TEST_DONATION_AMOUNT);
        vm.roll(block.number + TEST_GRACE_PERIOD);
    }

    /// Known issue: `proposeGrants` only checks access inside its loop, so an empty batch
    /// skips `whenNotRetired` and `onlyMultisig` entirely.
    /// Expected once fixed: reverts with "contract has retired".
    function test_KnownIssue_EmptyProposeGrantsBatchSucceedsForAnyoneAfterRetirement() public {
        _retire();
        vm.prank(eve);
        dg.proposeGrants(new DisintermediatedGrants.GrantProposal[](0));
        assertEq(dg.grantCount(), 0);
    }

    /// Known issue: `disburseGrant` ignores `transferFrom`'s return value.
    /// Expected once fixed: reverts, and the grant stays undisbursed.
    function test_KnownIssue_FalseReturningTokenMarksGrantDisbursedWithoutTransfer() public {
        FalseReturningERC20 falseToken = new FalseReturningERC20();
        uint256 grantId = _disbursableGrantIn(address(falseToken));

        dg.disburseGrant(grantId);

        assertTrue(_grant(grantId).disbursed);
        assertEq(falseToken.balanceOf(alice), TEST_DONATION_AMOUNT);
        assertEq(falseToken.balanceOf(bob), 0);
    }

    /// Known issue: `disburseGrant` expects `transferFrom` to return a bool, so tokens that
    /// return nothing (USDT-style) revert while decoding the empty return data.
    /// Expected once fixed: the grant is disbursed and bob receives the tokens.
    function test_KnownIssue_NoReturnTokenCannotBeDisbursed() public {
        NoReturnERC20 noReturnToken = new NoReturnERC20();
        uint256 grantId = _disbursableGrantIn(address(noReturnToken));

        vm.expectRevert();
        dg.disburseGrant(grantId);

        assertFalse(_grant(grantId).disbursed);
        assertEq(noReturnToken.balanceOf(bob), 0);
    }
}
