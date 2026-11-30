// SPDX-License-Identifier: MIT
pragma solidity ^0.8.21;

import {Test} from "forge-std/Test.sol";
import {DisintermediatedGrants} from "../../contracts/DisintermediatedGrants.sol";
import {TestERC20} from "../../contracts/test/TestERC20.sol";
import {DisintermediatedGrantsHandler} from "./DisintermediatedGrantsHandler.sol";

contract DisintermediatedGrantsInvariantTest is Test {
    uint32 internal constant MAX_DONATION_GRACE_PERIOD = 10;

    DisintermediatedGrants internal dg;
    TestERC20 internal token;
    DisintermediatedGrantsHandler internal handler;

    function setUp() public {
        address multisig = makeAddr("multisig");
        dg = new DisintermediatedGrants(multisig, MAX_DONATION_GRACE_PERIOD);
        token = new TestERC20();
        handler = new DisintermediatedGrantsHandler(dg, token, multisig);

        bytes4[] memory selectors = new bytes4[](7);
        selectors[0] = DisintermediatedGrantsHandler.whitelistDonor.selector;
        selectors[1] = DisintermediatedGrantsHandler.donate.selector;
        selectors[2] = DisintermediatedGrantsHandler.proposeGrant.selector;
        selectors[3] = DisintermediatedGrantsHandler.disburseGrant.selector;
        selectors[4] = DisintermediatedGrantsHandler.setAllowance.selector;
        selectors[5] = DisintermediatedGrantsHandler.retire.selector;
        selectors[6] = DisintermediatedGrantsHandler.advanceBlocks.selector;
        targetSelector(FuzzSelector({addr: address(handler), selectors: selectors}));
        targetContract(address(handler));
    }

    function invariant_GrantIsDisbursedAtMostOnce() public view {
        for (uint256 grantId = 0; grantId < dg.grantCount(); grantId++) {
            uint256 disbursals = handler.disbursalsPerGrant(grantId);
            (, , , bool disbursed, ) = dg.grants(grantId);
            assertLe(disbursals, 1);
            assertEq(disbursed, disbursals == 1);
        }
    }

    function invariant_CountsNeverDecrease() public view {
        assertFalse(handler.countDecreased());
    }

    /// @dev Holds for every call the handler makes. The known `proposeGrants([])` gap is not exercised here;
    /// see DisintermediatedGrants.KnownIssues.t.sol.
    function invariant_NothingChangesStateAfterRetirement() public view {
        assertFalse(handler.stateChangedAfterRetirement());
    }

    /// @dev Grants can only be proposed for existing donations. This is why the
    /// "donation does not exist" check in `disburseGrant` can never fail.
    function invariant_GrantsReferenceExistingDonations() public view {
        for (uint256 grantId = 0; grantId < dg.grantCount(); grantId++) {
            (uint256 donationId, , , , ) = dg.grants(grantId);
            assertLt(donationId, dg.donationCount());
        }
    }

    function invariant_RecipientsReceiveExactlyWhatWasDisbursed() public view {
        uint256 received;
        for (uint256 i = 0; i < handler.recipientCount(); i++) {
            received += token.balanceOf(handler.recipients(i));
        }
        assertEq(received, handler.totalDisbursed());
    }

    function invariant_ContractNeverHoldsFunds() public view {
        assertEq(token.balanceOf(address(dg)), 0);
        assertEq(address(dg).balance, 0);
    }
}
