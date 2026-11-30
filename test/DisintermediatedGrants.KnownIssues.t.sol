// SPDX-License-Identifier: MIT
pragma solidity ^0.8.21;

import {DisintermediatedGrants} from "../contracts/DisintermediatedGrants.sol";
import {DisintermediatedGrantsSetup} from "./utils/DisintermediatedGrantsSetup.sol";

/// @dev Each test pins down the contract's CURRENT behavior for a known defect.
/// They pass today on purpose; when a defect is fixed, flip its test to assert the corrected behavior.
contract DisintermediatedGrantsKnownIssuesTest is DisintermediatedGrantsSetup {
    /// Known issue: `proposeGrants` only checks access inside its loop, so an empty batch
    /// skips `whenNotRetired` and `onlyMultisig` entirely.
    /// Expected once fixed: reverts with "contract has retired".
    function test_KnownIssue_EmptyProposeGrantsBatchSucceedsForAnyoneAfterRetirement() public {
        _retire();
        vm.prank(eve);
        dg.proposeGrants(new DisintermediatedGrants.GrantProposal[](0));
        assertEq(dg.grantCount(), 0);
    }
}
