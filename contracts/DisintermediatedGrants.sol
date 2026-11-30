// SPDX-License-Identifier: MIT
pragma solidity ^0.8.27;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";

contract DisintermediatedGrants {
    using SafeERC20 for IERC20;

    address public immutable multisig;
    uint32 public immutable maxDonationGracePeriod;

    bool public retired;

    uint256 public donationCount = 0;
    uint256 public grantCount = 0;

    struct Donation {
        address donor;
        address token;
        uint32 gracePeriod;
    }

    struct Grant {
        uint256 donationId;
        address recipient;
        uint256 amount;
        bool disbursed;
        uint256 proposedAt;
    }

    struct GrantProposal {
        uint256 donationId;
        address recipient;
        uint256 amount;
    }

    mapping(address => bool) public donorWhitelisted;
    mapping(uint256 => Donation) public donations;
    mapping(uint256 => Grant) public grants;

    event WhitelistDonor(address indexed donor);
    event Donate(
        uint256 indexed donationId,
        address indexed donor,
        address indexed token,
        uint256 commitmentAmount,
        uint32 gracePeriod
    );
    event ProposeGrant(uint256 indexed grantId, uint256 indexed donationId, address indexed recipient, uint256 amount);
    event DisburseGrant(uint256 indexed grantId, uint256 indexed donationId, address indexed recipient, uint256 amount);
    event Retire();

    error MultisigIsZeroAddress();
    error CallerIsNotMultisig();
    error ContractHasRetired();
    error CallerIsNotWhitelistedDonor();
    error InsufficientBalanceForCommitment();
    error InsufficientAllowanceForCommitment();
    error CommitmentIsZero();
    error GracePeriodTooLong();
    error DonationDoesNotExist();
    error RecipientIsZeroAddress();
    error GrantAmountIsZero();
    error GrantAlreadyDisbursed();
    error GrantDoesNotExist();
    error GracePeriodHasNotEnded();
    error InsufficientDonorBalance();
    error InsufficientDonorAllowance();
    error DepositsNotPermitted();

    modifier whenNotRetired() {
        require(!retired, ContractHasRetired());
        _;
    }

    modifier onlyWhitelistedDonor() {
        require(donorWhitelisted[msg.sender], CallerIsNotWhitelistedDonor());
        _;
    }

    modifier onlyMultisig() {
        require(msg.sender == multisig, CallerIsNotMultisig());
        _;
    }

    constructor(address _multisig, uint32 _maxDonationGracePeriod) {
        require(_multisig != address(0), MultisigIsZeroAddress());
        retired = false;
        multisig = _multisig;
        maxDonationGracePeriod = _maxDonationGracePeriod;
    }

    function whitelistDonor(address _donor) external whenNotRetired onlyMultisig {
        donorWhitelisted[_donor] = true;
        emit WhitelistDonor(_donor);
    }

    function donate(address _token, uint256 _commitmentAmount, uint32 _gracePeriod)
        external
        whenNotRetired
        onlyWhitelistedDonor
    {
        require(_commitmentAmount > 0, CommitmentIsZero());
        require(_gracePeriod <= maxDonationGracePeriod, GracePeriodTooLong());
        require(IERC20(_token).balanceOf(msg.sender) >= _commitmentAmount, InsufficientBalanceForCommitment());
        require(
            IERC20(_token).allowance(msg.sender, address(this)) >= _commitmentAmount,
            InsufficientAllowanceForCommitment()
        );

        uint256 donationId = donationCount;
        donations[donationId] = Donation({donor: msg.sender, token: _token, gracePeriod: _gracePeriod});
        donationCount += 1;

        emit Donate(donationId, msg.sender, _token, _commitmentAmount, _gracePeriod);
    }

    receive() external payable {
        revert DepositsNotPermitted();
    }

    function proposeGrant(GrantProposal memory _grantProposal) public whenNotRetired onlyMultisig {
        require(_grantProposal.donationId < donationCount, DonationDoesNotExist());
        require(_grantProposal.recipient != address(0), RecipientIsZeroAddress());
        require(_grantProposal.amount > 0, GrantAmountIsZero());
        uint256 grantId = grantCount;
        grants[grantId] = Grant({
            donationId: _grantProposal.donationId,
            recipient: _grantProposal.recipient,
            amount: _grantProposal.amount,
            disbursed: false,
            proposedAt: block.timestamp
        });
        grantCount += 1;

        emit ProposeGrant(grantId, _grantProposal.donationId, _grantProposal.recipient, _grantProposal.amount);
    }

    function proposeGrants(GrantProposal[] memory _grantProposals) external whenNotRetired onlyMultisig {
        for (uint16 i = 0; i < _grantProposals.length; i++) {
            proposeGrant(_grantProposals[i]);
        }
    }

    function disburseGrant(uint256 _grantId) external whenNotRetired {
        require(_grantId < grantCount, GrantDoesNotExist());
        Grant storage grant = grants[_grantId];
        require(!grant.disbursed, GrantAlreadyDisbursed());
        Donation storage donation = donations[grant.donationId];
        require(block.timestamp >= grant.proposedAt + donation.gracePeriod, GracePeriodHasNotEnded());
        require(IERC20(donation.token).balanceOf(donation.donor) >= grant.amount, InsufficientDonorBalance());
        require(
            IERC20(donation.token).allowance(donation.donor, address(this)) >= grant.amount,
            InsufficientDonorAllowance()
        );

        grant.disbursed = true;

        emit DisburseGrant(_grantId, grant.donationId, grant.recipient, grant.amount);
        IERC20(donation.token).safeTransferFrom(donation.donor, grant.recipient, grant.amount);
    }

    function retire() external whenNotRetired onlyMultisig {
        retired = true;
        emit Retire();
    }
}
