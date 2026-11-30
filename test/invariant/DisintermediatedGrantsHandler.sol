// SPDX-License-Identifier: MIT
pragma solidity ^0.8.21;

import {CommonBase} from "forge-std/Base.sol";
import {StdUtils} from "forge-std/StdUtils.sol";
import {DisintermediatedGrants} from "../../contracts/DisintermediatedGrants.sol";
import {TestERC20} from "../../contracts/test/TestERC20.sol";

/// @dev Drives random sequences of calls against the contract and records ghost state for the invariants.
/// Calls are made through try/catch, so the handler itself never reverts; outcomes are recorded instead.
contract DisintermediatedGrantsHandler is CommonBase, StdUtils {
    uint256 internal constant MAX_AMOUNT = 1_000;
    uint256 internal constant MAX_BLOCKS_PER_STEP = 20;

    DisintermediatedGrants public immutable dg;
    TestERC20 public immutable token;
    address public immutable multisig;
    uint32 public immutable maxGracePeriod;

    /// Donors only ever give; recipients only ever receive. Kept disjoint so recipient balances
    /// can be reconciled against disbursed amounts.
    address[] public donors;
    address[] public recipients;

    mapping(uint256 => uint256) public disbursalsPerGrant;
    uint256 public totalDisbursed;

    uint256 internal lastDonationCount;
    uint256 internal lastGrantCount;
    bool public countDecreased;
    bool public stateChangedAfterRetirement;
    bool internal wasRetired;

    constructor(
        DisintermediatedGrants _dg,
        TestERC20 _token,
        address _multisig
    ) {
        dg = _dg;
        token = _token;
        multisig = _multisig;
        maxGracePeriod = _dg.maxDonationGracePeriod();
        for (uint256 i = 0; i < 3; i++) {
            donors.push(vm.addr(0xD0000 + i));
            recipients.push(vm.addr(0xE0000 + i));
        }
    }

    modifier trackCounts() {
        _;
        if (dg.donationCount() < lastDonationCount || dg.grantCount() < lastGrantCount) {
            countDecreased = true;
        }
        lastDonationCount = dg.donationCount();
        lastGrantCount = dg.grantCount();
    }

    /// @dev Records whether the contract was retired before the action, for `_succeeded`.
    modifier noteRetirement() {
        wasRetired = dg.retired();
        _;
    }

    function recipientCount() external view returns (uint256) {
        return recipients.length;
    }

    /// @dev Called when a state-changing call went through.
    function _succeeded() internal {
        if (wasRetired) {
            stateChangedAfterRetirement = true;
        }
    }

    // ---------------------------------------------------------------------
    // Actions
    // ---------------------------------------------------------------------

    function whitelistDonor(uint256 _donorSeed) external trackCounts noteRetirement {
        address donor = donors[_donorSeed % donors.length];
        vm.prank(multisig);
        try dg.whitelistDonor(donor) {
            _succeeded();
        } catch {}
    }

    function donate(
        uint256 _donorSeed,
        uint256 _amount,
        uint32 _gracePeriod
    ) external trackCounts noteRetirement {
        address donor = donors[_donorSeed % donors.length];
        _amount = bound(_amount, 1, MAX_AMOUNT);
        _gracePeriod = uint32(bound(_gracePeriod, 0, maxGracePeriod));

        vm.startPrank(donor);
        token.mint(_amount);
        token.approve(address(dg), token.allowance(donor, address(dg)) + _amount);
        try dg.donate(address(token), _amount, _gracePeriod) {
            _succeeded();
        } catch {}
        vm.stopPrank();
    }

    function proposeGrant(
        uint256 _donationSeed,
        uint256 _recipientSeed,
        uint256 _amount
    ) external trackCounts noteRetirement {
        uint256 donationCount = dg.donationCount();
        if (donationCount == 0) return;
        DisintermediatedGrants.GrantProposal memory proposal = DisintermediatedGrants.GrantProposal({
            donationId: _donationSeed % donationCount,
            recipient: recipients[_recipientSeed % recipients.length],
            amount: bound(_amount, 1, MAX_AMOUNT)
        });
        vm.prank(multisig);
        try dg.proposeGrant(proposal) {
            _succeeded();
        } catch {}
    }

    function disburseGrant(uint256 _grantSeed) external trackCounts noteRetirement {
        uint256 grantCount = dg.grantCount();
        if (grantCount == 0) return;
        uint256 grantId = _grantSeed % grantCount;
        (, , uint256 amount, , ) = dg.grants(grantId);
        try dg.disburseGrant(grantId) {
            disbursalsPerGrant[grantId] += 1;
            totalDisbursed += amount;
            _succeeded();
        } catch {}
    }

    /// @dev Donors revoking or lowering allowances is how they veto, so exercise it.
    function setAllowance(uint256 _donorSeed, uint256 _allowance) external trackCounts {
        address donor = donors[_donorSeed % donors.length];
        vm.prank(donor);
        token.approve(address(dg), bound(_allowance, 0, MAX_AMOUNT * 10));
    }

    /// @dev Retirement is terminal, so only attempt it occasionally to keep runs interesting.
    function retire(uint256 _seed) external trackCounts noteRetirement {
        if (_seed % 25 != 0) return;
        vm.prank(multisig);
        try dg.retire() {
            _succeeded();
        } catch {}
    }

    function advanceBlocks(uint256 _blocks) external trackCounts {
        vm.roll(block.number + bound(_blocks, 1, MAX_BLOCKS_PER_STEP));
    }
}
