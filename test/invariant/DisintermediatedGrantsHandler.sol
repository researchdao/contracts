// SPDX-License-Identifier: MIT
pragma solidity ^0.8.27;

import {CommonBase} from "forge-std/Base.sol";
import {StdUtils} from "forge-std/StdUtils.sol";
import {DisintermediatedGrants} from "../../contracts/DisintermediatedGrants.sol";
import {TestERC20} from "../../contracts/test/TestERC20.sol";

/// @dev Drives random sequences of calls against the contract and records ghost state for the invariants.
/// Calls are made through try/catch, so the handler itself never reverts; outcomes are recorded instead.
/// `fail_on_revert` is on, so a revert in the handler is a bug in the handler and fails the run.
contract DisintermediatedGrantsHandler is CommonBase, StdUtils {
    uint256 internal constant MAX_AMOUNT = 1_000;
    uint256 internal constant MAX_SECONDS_PER_STEP = 20;
    uint256 public constant MAX_BATCH_SIZE = 3;
    uint256 public constant RETIRE_ODDS = 32;

    DisintermediatedGrants public immutable dg;
    TestERC20 public immutable token;
    address public immutable multisig;
    uint32 public immutable maxGracePeriod;

    /// Donors only ever give; recipients only ever receive. Kept disjoint so recipient balances
    /// can be reconciled against disbursed amounts. Strangers are never whitelisted.
    address[] public donors;
    address[] public recipients;
    address[] public strangers;

    mapping(uint256 => uint256) public disbursalsPerGrant;
    uint256 public totalDisbursed;

    /// Number of successful calls per action, so tests can check runs actually exercise the contract.
    mapping(bytes32 => uint256) public successes;

    uint256 internal lastDonationCount;
    uint256 internal lastGrantCount;
    bool public countDecreased;
    bool public stateChangedAfterRetirement;
    bool public unauthorizedCallChangedState;

    constructor(DisintermediatedGrants _dg, TestERC20 _token, address _multisig) {
        dg = _dg;
        token = _token;
        multisig = _multisig;
        maxGracePeriod = _dg.maxDonationGracePeriod();
        for (uint256 i = 0; i < 3; i++) {
            donors.push(vm.addr(0xD0000 + i));
            recipients.push(vm.addr(0xE0000 + i));
            strangers.push(vm.addr(0xF0000 + i));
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

    /// @dev Flags any change to the contract's state made by an action that started after retirement.
    modifier checkRetirement() {
        bool wasRetired = dg.retired();
        bytes32 stateBefore = stateHash();
        _;
        if (wasRetired && stateHash() != stateBefore) {
            stateChangedAfterRetirement = true;
        }
    }

    function recipientCount() external view returns (uint256) {
        return recipients.length;
    }

    /// @dev Everything about the contract a caller could change: counts, retirement, whitelist entries, every field
    /// of every donation and grant, and where the token's funds sit.
    function stateHash() public view returns (bytes32 hash) {
        uint256 donationCount = dg.donationCount();
        uint256 grantCount = dg.grantCount();
        hash = keccak256(abi.encode(donationCount, grantCount, dg.retired(), token.balanceOf(address(dg))));
        for (uint256 i = 0; i < donors.length; i++) {
            hash = keccak256(
                abi.encode(
                    hash,
                    dg.donorWhitelisted(donors[i]),
                    dg.donorWhitelisted(recipients[i]),
                    dg.donorWhitelisted(strangers[i]),
                    token.balanceOf(recipients[i])
                )
            );
        }
        for (uint256 donationId = 0; donationId < donationCount; donationId++) {
            (address donor, address donationToken, uint32 gracePeriod) = dg.donations(donationId);
            hash = keccak256(abi.encode(hash, donor, donationToken, gracePeriod));
        }
        for (uint256 grantId = 0; grantId < grantCount; grantId++) {
            (uint256 donationId, uint256 amount, address recipient, bool disbursed, uint64 proposedAt) =
                dg.grants(grantId);
            hash = keccak256(abi.encode(hash, donationId, amount, recipient, disbursed, proposedAt));
        }
    }

    function _proposal(uint256 _donationSeed, uint256 _recipientSeed, uint256 _amount)
        internal
        view
        returns (DisintermediatedGrants.GrantProposal memory)
    {
        // Occasionally reference a donation that does not exist yet, to exercise that rejection.
        uint256 donationId = _donationSeed % (dg.donationCount() + 1);
        // Grants are mostly smaller than donations, so most are payable, but larger ones still occur
        // and exercise the balance and allowance checks.
        return DisintermediatedGrants.GrantProposal({
            donationId: donationId,
            recipient: recipients[_recipientSeed % recipients.length],
            amount: bound(_amount, 1, MAX_AMOUNT / 4)
        });
    }

    function _batch(uint256 _seed) internal view returns (DisintermediatedGrants.GrantProposal[] memory batch) {
        batch = new DisintermediatedGrants.GrantProposal[](_seed % (MAX_BATCH_SIZE + 1));
        for (uint256 i = 0; i < batch.length; i++) {
            uint256 itemSeed = uint256(keccak256(abi.encode(_seed, i)));
            batch[i] = _proposal(itemSeed, itemSeed >> 8, itemSeed >> 16);
        }
    }

    // ---------------------------------------------------------------------
    // Actions
    // ---------------------------------------------------------------------

    function whitelistDonor(uint256 _donorSeed) external trackCounts checkRetirement {
        address donor = donors[_donorSeed % donors.length];
        vm.prank(multisig);
        try dg.whitelistDonor(donor) {
            successes["whitelistDonor"] += 1;
        } catch {}
    }

    function donate(uint256 _donorSeed, uint256 _amount, uint32 _gracePeriod) external trackCounts checkRetirement {
        address donor = donors[_donorSeed % donors.length];
        _amount = bound(_amount, 1, MAX_AMOUNT);
        _gracePeriod = uint32(bound(_gracePeriod, 0, maxGracePeriod));

        vm.startPrank(donor);
        token.mint(_amount);
        token.approve(address(dg), token.allowance(donor, address(dg)) + _amount);
        try dg.donate(address(token), _amount, _gracePeriod) {
            successes["donate"] += 1;
        } catch {}
        vm.stopPrank();
    }

    function proposeGrant(uint256 _donationSeed, uint256 _recipientSeed, uint256 _amount)
        external
        trackCounts
        checkRetirement
    {
        DisintermediatedGrants.GrantProposal memory proposal = _proposal(_donationSeed, _recipientSeed, _amount);
        vm.prank(multisig);
        try dg.proposeGrant(proposal) {
            successes["proposeGrant"] += 1;
        } catch {}
    }

    function proposeGrants(uint256 _seed) external trackCounts checkRetirement {
        DisintermediatedGrants.GrantProposal[] memory batch = _batch(_seed);
        vm.prank(multisig);
        try dg.proposeGrants(batch) {
            if (batch.length > 0) {
                successes["proposeGrants"] += 1;
            }
        } catch {}
    }

    function disburseGrant(uint256 _grantSeed) external trackCounts checkRetirement {
        uint256 grantCount = dg.grantCount();
        if (grantCount == 0) return;
        // Prefer a grant that has not been disbursed yet, starting from a random one, so runs pay out
        // grants rather than mostly retrying paid ones. Falls back to a disbursed grant if all are paid.
        uint256 grantId = _grantSeed % grantCount;
        for (uint256 i = 0; i < grantCount; i++) {
            uint256 candidate = ((_grantSeed % grantCount) + i) % grantCount;
            (,,, bool disbursed,) = dg.grants(candidate);
            if (!disbursed) {
                grantId = candidate;
                break;
            }
        }
        (, uint256 amount,,,) = dg.grants(grantId);
        try dg.disburseGrant(grantId) {
            disbursalsPerGrant[grantId] += 1;
            totalDisbursed += amount;
            successes["disburseGrant"] += 1;
        } catch {}
    }

    /// @dev Anyone other than the multisig (donors, recipients, strangers) tries a privileged action, or a
    /// stranger tries to donate. None of these may change the contract's state.
    function unauthorizedCall(uint256 _callerSeed, uint256 _actionSeed, uint256 _argSeed)
        external
        trackCounts
        checkRetirement
    {
        address[] storage group = _callerSeed % 3 == 0 ? donors : _callerSeed % 3 == 1 ? recipients : strangers;
        address caller = group[(_callerSeed / 3) % group.length];
        bytes32 stateBefore = stateHash();

        uint256 action = _actionSeed % 5;
        vm.startPrank(action == 4 ? strangers[_argSeed % strangers.length] : caller);
        if (action == 0) {
            try dg.whitelistDonor(caller) {} catch {}
        } else if (action == 1) {
            try dg.proposeGrant(_proposal(_argSeed, _argSeed >> 8, _argSeed >> 16)) {} catch {}
        } else if (action == 2) {
            try dg.proposeGrants(_batch(_argSeed)) {} catch {}
        } else if (action == 3) {
            try dg.retire() {} catch {}
        } else {
            uint256 amount = bound(_argSeed, 1, MAX_AMOUNT);
            token.mint(amount);
            token.approve(address(dg), amount);
            try dg.donate(address(token), amount, 0) {} catch {}
        }
        vm.stopPrank();

        if (stateHash() != stateBefore) {
            unauthorizedCallChangedState = true;
        }
        successes["unauthorizedCall"] += 1;
    }

    /// @dev Donors revoking or lowering allowances is how they veto, so exercise it.
    function setAllowance(uint256 _donorSeed, uint256 _allowance) external trackCounts {
        address donor = donors[_donorSeed % donors.length];
        vm.prank(donor);
        token.approve(address(dg), bound(_allowance, 0, MAX_AMOUNT * 10));
    }

    /// @dev Retirement is terminal, so only attempt it occasionally to keep runs interesting. The seed is
    /// hashed because the fuzzer favours values like 0, which would otherwise retire most runs early.
    function retire(uint256 _seed) external trackCounts checkRetirement {
        if (uint256(keccak256(abi.encode(_seed))) % RETIRE_ODDS != 0) return;
        vm.prank(multisig);
        try dg.retire() {
            successes["retire"] += 1;
        } catch {}
    }

    function advanceTime(uint256 _seconds) external trackCounts {
        vm.warp(block.timestamp + bound(_seconds, 1, MAX_SECONDS_PER_STEP));
        vm.roll(block.number + 1);
    }
}
