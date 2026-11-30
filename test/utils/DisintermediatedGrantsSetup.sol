// SPDX-License-Identifier: MIT
pragma solidity ^0.8.21;

import {Test} from "forge-std/Test.sol";
import {DisintermediatedGrants} from "../../contracts/DisintermediatedGrants.sol";
import {TestERC20} from "../../contracts/test/TestERC20.sol";

/// @dev Shared fixture: a fresh contract and token, with alice, bob and eve holding 100 tokens each.
abstract contract DisintermediatedGrantsSetup is Test {
    uint256 internal constant TEST_DONATION_AMOUNT = 100;
    uint32 internal constant TEST_GRACE_PERIOD = 10;
    uint32 internal constant MAX_DONATION_GRACE_PERIOD = 10;

    address internal multisig = makeAddr("multisig");
    address internal alice = makeAddr("alice");
    address internal bob = makeAddr("bob");
    address internal eve = makeAddr("eve");

    DisintermediatedGrants internal dg;
    TestERC20 internal token;

    function setUp() public {
        dg = new DisintermediatedGrants(multisig, MAX_DONATION_GRACE_PERIOD);
        token = new TestERC20();
        address[3] memory parties = [alice, bob, eve];
        for (uint256 i = 0; i < parties.length; i++) {
            vm.prank(parties[i]);
            token.mint(TEST_DONATION_AMOUNT);
        }
    }

    // ---------------------------------------------------------------------
    // Helpers
    // ---------------------------------------------------------------------

    function _whitelist(address _donor) internal {
        vm.prank(multisig);
        dg.whitelistDonor(_donor);
    }

    /// @dev Whitelists `_donor`, approves `_amount` and donates it.
    function _donate(
        address _donor,
        uint256 _amount,
        uint32 _gracePeriod
    ) internal returns (uint256 donationId) {
        _whitelist(_donor);
        donationId = dg.donationCount();
        vm.startPrank(_donor);
        token.approve(address(dg), _amount);
        dg.donate(address(token), _amount, _gracePeriod);
        vm.stopPrank();
    }

    function _defaultDonation() internal returns (uint256) {
        return _donate(alice, TEST_DONATION_AMOUNT, TEST_GRACE_PERIOD);
    }

    function _proposal(
        uint256 _donationId,
        address _recipient,
        uint256 _amount
    ) internal pure returns (DisintermediatedGrants.GrantProposal memory) {
        return DisintermediatedGrants.GrantProposal({donationId: _donationId, recipient: _recipient, amount: _amount});
    }

    function _propose(
        uint256 _donationId,
        address _recipient,
        uint256 _amount
    ) internal returns (uint256 grantId) {
        grantId = dg.grantCount();
        vm.prank(multisig);
        dg.proposeGrant(_proposal(_donationId, _recipient, _amount));
    }

    function _retire() internal {
        vm.prank(multisig);
        dg.retire();
    }

    function _donation(uint256 _donationId) internal view returns (DisintermediatedGrants.Donation memory d) {
        (d.donor, d.token, d.gracePeriod) = dg.donations(_donationId);
    }

    function _grant(uint256 _grantId) internal view returns (DisintermediatedGrants.Grant memory g) {
        (g.donationId, g.recipient, g.amount, g.disbursed, g.proposedAt) = dg.grants(_grantId);
    }
}
