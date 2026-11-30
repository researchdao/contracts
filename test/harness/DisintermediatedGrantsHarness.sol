// SPDX-License-Identifier: MIT
pragma solidity ^0.8.21;

import {DisintermediatedGrants} from "../../contracts/DisintermediatedGrants.sol";

/// @dev Test-only subclass that can write state the public API cannot reach.
contract DisintermediatedGrantsHarness is DisintermediatedGrants {
    constructor(address _multisig, uint32 _maxDonationGracePeriod)
        DisintermediatedGrants(_multisig, _maxDonationGracePeriod)
    {}

    /// @dev Stores a grant without `proposeGrant`'s checks, e.g. one referencing a nonexistent donation.
    function exposed_setGrant(uint256 _grantId, Grant memory _grant) external {
        grants[_grantId] = _grant;
        if (_grantId >= grantCount) {
            grantCount = _grantId + 1;
        }
    }
}
