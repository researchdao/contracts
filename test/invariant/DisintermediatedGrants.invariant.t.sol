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

        bytes4[] memory selectors = new bytes4[](9);
        selectors[0] = DisintermediatedGrantsHandler.whitelistDonor.selector;
        selectors[1] = DisintermediatedGrantsHandler.donate.selector;
        selectors[2] = DisintermediatedGrantsHandler.proposeGrant.selector;
        selectors[3] = DisintermediatedGrantsHandler.proposeGrants.selector;
        selectors[4] = DisintermediatedGrantsHandler.disburseGrant.selector;
        selectors[5] = DisintermediatedGrantsHandler.unauthorizedCall.selector;
        selectors[6] = DisintermediatedGrantsHandler.setAllowance.selector;
        selectors[7] = DisintermediatedGrantsHandler.retire.selector;
        selectors[8] = DisintermediatedGrantsHandler.advanceBlocks.selector;
        targetSelector(FuzzSelector({addr: address(handler), selectors: selectors}));
        targetContract(address(handler));
    }

    // ---------------------------------------------------------------------
    // Invariants
    // ---------------------------------------------------------------------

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

    /// @dev Compares the contract's state before and after every call made once retired. The known
    /// `proposeGrants([])` gap succeeds after retirement but changes nothing, so it does not trip this;
    /// see DisintermediatedGrants.KnownIssues.t.sol.
    function invariant_NothingChangesStateAfterRetirement() public view {
        assertFalse(handler.stateChangedAfterRetirement());
    }

    /// @dev Covers whitelisting, proposing (single and batched) and retiring by anyone but the multisig,
    /// and donating by a donor who was never whitelisted.
    function invariant_UnauthorizedCallsNeverChangeState() public view {
        assertFalse(handler.unauthorizedCallChangedState());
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

    /// @dev Holds because the handler never sends tokens to the contract directly. The contract cannot
    /// stop a direct ERC20 transfer, and has no way to recover one.
    function invariant_ContractNeverHoldsFunds() public view {
        assertEq(token.balanceOf(address(dg)), 0);
        assertEq(address(dg).balance, 0);
    }

    // ---------------------------------------------------------------------
    // Handler checks
    // ---------------------------------------------------------------------

    /// @dev The handler swallows reverts, so a broken handler would let every invariant pass vacuously.
    /// Drive one full lifecycle through it and check each action really succeeds.
    function test_Handler_EveryActionCanSucceed() public {
        handler.whitelistDonor(0);
        handler.donate(0, 500, MAX_DONATION_GRACE_PERIOD);
        handler.proposeGrant(0, 0, 100);
        handler.proposeGrants(_batchSeedOfSize(2));
        handler.advanceBlocks(MAX_DONATION_GRACE_PERIOD);
        handler.disburseGrant(0);
        handler.unauthorizedCall(0, 0, 0);
        handler.retire(_retiringSeed());

        assertEq(handler.successes("whitelistDonor"), 1);
        assertEq(handler.successes("donate"), 1);
        assertEq(handler.successes("proposeGrant"), 1);
        assertEq(handler.successes("proposeGrants"), 1);
        assertEq(handler.successes("disburseGrant"), 1);
        assertEq(handler.successes("unauthorizedCall"), 1);
        assertEq(handler.successes("retire"), 1);
        assertEq(dg.grantCount(), 3);
        assertEq(handler.totalDisbursed(), 100);
        assertTrue(dg.retired());
    }

    /// @dev A seed for which `proposeGrants` builds a batch of `_size` proposals, all for donation 0.
    /// With one donation, the handler picks donation 0 for even item seeds.
    function _batchSeedOfSize(uint256 _size) internal view returns (uint256 seed) {
        for (seed = _size; ; seed += handler.MAX_BATCH_SIZE() + 1) {
            bool allValid = true;
            for (uint256 i = 0; i < _size; i++) {
                if (uint256(keccak256(abi.encode(seed, i))) % (dg.donationCount() + 1) != 0) {
                    allValid = false;
                    break;
                }
            }
            if (allValid) return seed;
        }
    }

    /// @dev A seed that passes the handler's random retirement gate.
    function _retiringSeed() internal view returns (uint256 seed) {
        while (uint256(keccak256(abi.encode(seed))) % handler.RETIRE_ODDS() != 0) {
            seed++;
        }
    }
}
