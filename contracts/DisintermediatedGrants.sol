// SPDX-License-Identifier: MIT
pragma solidity ^0.8.27;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";

/// @title Disintermediated grants
/// @notice Directs donations to grant recipients without ever holding the funds: tokens move straight from the
/// donor to the recipient.
/// @dev Flow:
/// 1. The multisig whitelists a donor.
/// 2. The donor approves this contract to spend a token, then donates: a commitment amount and a grace period.
///    Nothing is transferred.
/// 3. The multisig proposes grants against the donation.
/// 4. Once the grace period has passed since a proposal, anyone can disburse it, pulling the amount from the donor.
///
/// During the grace period, a donor can stop payment by reducing or revoking their allowance, or moving the tokens.
/// That transaction must be confirmed before the grace period ends: once a grant is payable, anyone who sees it pending
/// can disburse the grant ahead of it.
///
/// Limitations:
/// - The commitment amount is checked when donating and emitted, but not stored or enforced. Grants are limited only
///   by the donor's balance and allowance at disbursal time.
/// - Grants never expire and can't be cancelled. A grant blocked by revoking the allowance becomes payable again as
///   soon as the donor approves the same token, even for a new donation.
/// - Proposals refer to donations by ID only. A proposal signed for an expected ID before the donation is confirmed
///   can end up attached to another donor's donation.
/// - Grants drawing on the same donor's funds are paid first come, first served.
/// - Retiring the contract strands every pending grant.
/// - Only standard ERC20 tokens are supported. Fee-on-transfer and rebasing tokens are not.
/// - Tokens sent to this contract directly can't be recovered.
contract DisintermediatedGrants {
    using SafeERC20 for IERC20;

    /// @notice The only account that can whitelist donors, propose grants and retire the contract.
    address public immutable multisig;
    /// @notice The longest grace period, in seconds, a donor can choose.
    uint32 public immutable maxDonationGracePeriod;

    // `retired` and the counters share one storage slot, which nearly every call reads.

    /// @notice Whether the contract has been retired. Once retired, nothing can change any more.
    bool public retired;
    /// @notice The number of donations made; also the ID the next donation will get.
    uint64 public donationCount;
    /// @notice The number of grants proposed; also the ID the next grant will get.
    uint64 public grantCount;

    struct Donation {
        /// The donor, who grants are paid from.
        address donor;
        /// The ERC20 token grants are paid in.
        address token;
        /// Seconds that must pass after a grant is proposed before it can be disbursed.
        uint32 gracePeriod;
    }

    /// @dev `recipient`, `disbursed` and `proposedAt` share one storage slot.
    struct Grant {
        /// The donation the grant is paid from.
        uint256 donationId;
        /// How many tokens the grant pays.
        uint256 amount;
        /// Who receives the grant.
        address recipient;
        /// Whether the grant has been paid.
        bool disbursed;
        /// The timestamp the grant was proposed at.
        uint64 proposedAt;
    }

    struct GrantProposal {
        /// The donation to pay the grant from.
        uint256 donationId;
        /// Who receives the grant.
        address recipient;
        /// How many tokens the grant pays.
        uint256 amount;
    }

    /// @notice Whether an account may donate.
    mapping(address => bool) public donorWhitelisted;
    /// @notice Donations by ID.
    mapping(uint256 => Donation) public donations;
    /// @notice Grants by ID.
    mapping(uint256 => Grant) public grants;

    /// @notice Emitted when the multisig whitelists `donor`.
    event WhitelistDonor(address indexed donor);
    /// @notice Emitted when `donor` makes donation `donationId`. `commitmentAmount` is informational only.
    event Donate(
        uint256 indexed donationId,
        address indexed donor,
        address indexed token,
        uint256 commitmentAmount,
        uint32 gracePeriod
    );
    /// @notice Emitted when the multisig proposes grant `grantId`, paying `amount` from donation `donationId`.
    event ProposeGrant(uint256 indexed grantId, uint256 indexed donationId, address indexed recipient, uint256 amount);
    /// @notice Emitted when grant `grantId` is paid to `recipient`.
    event DisburseGrant(uint256 indexed grantId, uint256 indexed donationId, address indexed recipient, uint256 amount);
    /// @notice Emitted when the multisig retires the contract.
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

    /// @param _multisig The account that will administer the contract. Can't be the zero address.
    /// @param _maxDonationGracePeriod The longest grace period, in seconds, a donor can choose. Zero allows only
    /// donations whose grants are payable as soon as they're proposed.
    constructor(address _multisig, uint32 _maxDonationGracePeriod) {
        require(_multisig != address(0), MultisigIsZeroAddress());
        multisig = _multisig;
        maxDonationGracePeriod = _maxDonationGracePeriod;
    }

    /// @notice Allows `_donor` to donate. Only the multisig can call this. Donors can't be removed.
    function whitelistDonor(address _donor) external whenNotRetired onlyMultisig {
        donorWhitelisted[_donor] = true;
        emit WhitelistDonor(_donor);
    }

    /// @notice Registers a donation of `_token`, against which the multisig can then propose grants.
    /// No tokens are transferred: grants are paid from the caller's balance, using their allowance to this
    /// contract, when they're disbursed.
    /// @dev The commitment is only checked against the caller's current balance and allowance, then emitted.
    /// It isn't stored, so it doesn't limit the grants proposed against the donation.
    /// @param _token The ERC20 token grants will be paid in.
    /// @param _commitmentAmount How much the caller intends to give. Informational.
    /// @param _gracePeriod Seconds after each grant proposal during which the caller can stop payment.
    /// At most `maxDonationGracePeriod`.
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

    /// @notice Rejects native token transfers: the contract never holds funds.
    receive() external payable {
        revert DepositsNotPermitted();
    }

    /// @notice Proposes a grant paid from an existing donation. Only the multisig can call this.
    /// @dev Nothing checks that the donor can cover the grant; that is only checked at disbursal.
    function proposeGrant(GrantProposal calldata _grantProposal) external whenNotRetired onlyMultisig {
        _proposeGrant(_grantProposal);
    }

    /// @notice Proposes several grants at once, all or nothing. Only the multisig can call this.
    function proposeGrants(GrantProposal[] calldata _grantProposals) external whenNotRetired onlyMultisig {
        for (uint256 i = 0; i < _grantProposals.length; i++) {
            _proposeGrant(_grantProposals[i]);
        }
    }

    function _proposeGrant(GrantProposal calldata _grantProposal) internal {
        uint256 donationId = _grantProposal.donationId;
        address recipient = _grantProposal.recipient;
        uint256 amount = _grantProposal.amount;
        require(donationId < donationCount, DonationDoesNotExist());
        require(recipient != address(0), RecipientIsZeroAddress());
        require(amount > 0, GrantAmountIsZero());
        uint256 grantId = grantCount;
        grants[grantId] = Grant({
            donationId: donationId,
            amount: amount,
            recipient: recipient,
            disbursed: false,
            // forge-lint: disable-next-line(unsafe-typecast) timestamps fit in uint64 for billions of years
            proposedAt: uint64(block.timestamp)
        });
        grantCount += 1;

        emit ProposeGrant(grantId, donationId, recipient, amount);
    }

    /// @notice Pays grant `_grantId` from its donor to its recipient, once the donation's grace period has passed
    /// since the grant was proposed. Anyone can call this.
    /// @dev Fails if the donor's balance or allowance can't cover the grant; the grant then stays payable, and can be
    /// retried later.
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

    /// @notice Permanently stops the contract: no more whitelisting, donations, proposals or disbursals. Pending
    /// grants can never be paid. Only the multisig can call this.
    function retire() external whenNotRetired onlyMultisig {
        retired = true;
        emit Retire();
    }
}
