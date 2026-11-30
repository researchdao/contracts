// SPDX-License-Identifier: MIT
pragma solidity ^0.8.27;

import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {DisintermediatedGrants} from "../contracts/DisintermediatedGrants.sol";
import {DisintermediatedGrantsSetup} from "./utils/DisintermediatedGrantsSetup.sol";
import {FalseReturningERC20, MockTokenBase, NoReturnERC20, ReentrantERC20} from "./mocks/NonStandardERC20s.sol";

/// @dev Disbursal with tokens that don't follow the usual ERC20 conventions.
contract DisintermediatedGrantsTokensTest is DisintermediatedGrantsSetup {
    /// @dev Donates `TEST_DONATION_AMOUNT` of `_token` from alice and proposes `_amount` of it to `_recipient`,
    /// with the grace period already over.
    function _disbursableGrantIn(address _token, address _recipient, uint256 _amount)
        internal
        returns (uint256 grantId)
    {
        MockTokenBase(_token).mint(alice, TEST_DONATION_AMOUNT);
        _whitelist(alice);
        uint256 donationId = dg.donationCount();
        vm.startPrank(alice);
        MockTokenBase(_token).approve(address(dg), TEST_DONATION_AMOUNT);
        dg.donate(_token, TEST_DONATION_AMOUNT, TEST_GRACE_PERIOD);
        vm.stopPrank();
        grantId = _propose(donationId, _recipient, _amount);
        vm.warp(block.timestamp + TEST_GRACE_PERIOD);
    }

    function test_Disbursal_RevertsAndChangesNothingIfTransferReturnsFalse() public {
        FalseReturningERC20 falseToken = new FalseReturningERC20();
        uint256 grantId = _disbursableGrantIn(address(falseToken), bob, TEST_DONATION_AMOUNT);

        vm.expectRevert(abi.encodeWithSelector(SafeERC20.SafeERC20FailedOperation.selector, address(falseToken)));
        dg.disburseGrant(grantId);

        assertFalse(_grant(grantId).disbursed);
        assertEq(falseToken.balanceOf(alice), TEST_DONATION_AMOUNT);
        assertEq(falseToken.balanceOf(bob), 0);
    }

    /// @dev Tokens like USDT on Ethereum mainnet return nothing from `transferFrom`.
    function test_Disbursal_SucceedsIfTransferReturnsNothing() public {
        NoReturnERC20 noReturnToken = new NoReturnERC20();
        uint256 grantId = _disbursableGrantIn(address(noReturnToken), bob, TEST_DONATION_AMOUNT);

        dg.disburseGrant(grantId);

        assertTrue(_grant(grantId).disbursed);
        assertEq(noReturnToken.balanceOf(alice), 0);
        assertEq(noReturnToken.balanceOf(bob), TEST_DONATION_AMOUNT);
    }

    /// @dev The grant is marked disbursed before the token is called, so re-entering for it fails.
    function test_Disbursal_CannotBeReenteredForTheSameGrant() public {
        ReentrantERC20 reentrantToken = new ReentrantERC20();
        uint256 grantId = _disbursableGrantIn(address(reentrantToken), bob, 40);
        reentrantToken.armReentry(dg, grantId);

        dg.disburseGrant(grantId);

        assertFalse(reentrantToken.reentrySucceeded());
        assertEq(
            reentrantToken.reentryRevertData(),
            abi.encodeWithSelector(DisintermediatedGrants.GrantAlreadyDisbursed.selector)
        );
        assertEq(reentrantToken.balanceOf(bob), 40);
        assertEq(reentrantToken.balanceOf(alice), TEST_DONATION_AMOUNT - 40);
    }

    /// @dev Re-entering to disburse a different, payable grant is allowed (anyone may disburse),
    /// and both grants are paid exactly once.
    function test_Disbursal_ReenteringForAnotherGrantPaysEachOnce() public {
        ReentrantERC20 reentrantToken = new ReentrantERC20();
        uint256 grantToBob = _disbursableGrantIn(address(reentrantToken), bob, 40);
        uint256 grantToEve = _propose(_grant(grantToBob).donationId, eve, 60);
        vm.warp(block.timestamp + TEST_GRACE_PERIOD);
        reentrantToken.armReentry(dg, grantToEve);

        dg.disburseGrant(grantToBob);

        assertTrue(reentrantToken.reentrySucceeded());
        assertTrue(_grant(grantToBob).disbursed);
        assertTrue(_grant(grantToEve).disbursed);
        assertEq(reentrantToken.balanceOf(bob), 40);
        assertEq(reentrantToken.balanceOf(eve), 60);
        assertEq(reentrantToken.balanceOf(alice), 0);
    }
}
