// SPDX-License-Identifier: MIT
pragma solidity ^0.8.27;

import {DisintermediatedGrants} from "../contracts/DisintermediatedGrants.sol";
import {DisintermediatedGrantsSetup} from "./utils/DisintermediatedGrantsSetup.sol";

/// @dev Records the gas each operation costs in `snapshots/DisintermediatedGrants.json`. CI fails if a change alters
/// any of them without updating the file (run `forge test --match-contract Gas` to regenerate it).
/// Every call runs as its own transaction, so storage starts cold as it would on chain.
/// forge-config: default.isolate = true
contract DisintermediatedGrantsGasTest is DisintermediatedGrantsSetup {
    string internal constant GROUP = "DisintermediatedGrants";

    function test_Gas_Deploy() public {
        vm.startSnapshotGas(GROUP, "deploy");
        new DisintermediatedGrants(multisig, MAX_DONATION_GRACE_PERIOD);
        vm.stopSnapshotGas();
    }

    function test_Gas_WhitelistDonor() public {
        vm.prank(multisig);
        dg.whitelistDonor(alice);
        vm.snapshotGasLastCall(GROUP, "whitelistDonor");
    }

    function test_Gas_Donate() public {
        _whitelist(alice);
        vm.startPrank(alice);
        token.approve(address(dg), TEST_DONATION_AMOUNT);
        dg.donate(address(token), TEST_DONATION_AMOUNT, TEST_GRACE_PERIOD);
        vm.snapshotGasLastCall(GROUP, "donate (first)");
        dg.donate(address(token), TEST_DONATION_AMOUNT, TEST_GRACE_PERIOD);
        vm.snapshotGasLastCall(GROUP, "donate (subsequent)");
        vm.stopPrank();
    }

    function test_Gas_ProposeGrant() public {
        uint256 donationId = _defaultDonation();
        vm.startPrank(multisig);
        dg.proposeGrant(_proposal(donationId, bob, TEST_DONATION_AMOUNT));
        vm.snapshotGasLastCall(GROUP, "proposeGrant (first)");
        dg.proposeGrant(_proposal(donationId, bob, TEST_DONATION_AMOUNT));
        vm.snapshotGasLastCall(GROUP, "proposeGrant (subsequent)");
        vm.stopPrank();
    }

    function test_Gas_ProposeGrants() public {
        uint256 donationId = _defaultDonation();
        _propose(donationId, bob, TEST_DONATION_AMOUNT);
        DisintermediatedGrants.GrantProposal[] memory proposals = new DisintermediatedGrants.GrantProposal[](5);
        for (uint256 i = 0; i < proposals.length; i++) {
            proposals[i] = _proposal(donationId, bob, TEST_DONATION_AMOUNT);
        }
        vm.prank(multisig);
        dg.proposeGrants(proposals);
        vm.snapshotGasLastCall(GROUP, "proposeGrants (5 grants)");
    }

    function test_Gas_DisburseGrant() public {
        uint256 donationId = _defaultDonation();
        uint256 grantId = _propose(donationId, bob, TEST_DONATION_AMOUNT / 2);
        vm.warp(block.timestamp + TEST_GRACE_PERIOD);
        dg.disburseGrant(grantId);
        vm.snapshotGasLastCall(GROUP, "disburseGrant");
    }

    function test_Gas_Retire() public {
        vm.prank(multisig);
        dg.retire();
        vm.snapshotGasLastCall(GROUP, "retire");
    }
}
