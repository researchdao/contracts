// SPDX-License-Identifier: MIT
pragma solidity ^0.8.27;

import {Script, console} from "forge-std/Script.sol";
import {DisintermediatedGrants} from "../contracts/DisintermediatedGrants.sol";

/// @notice Deploys DisintermediatedGrants.
/// @dev Reads `MULTISIG_ADDRESS` and `MAX_DONATION_GRACE_PERIOD` (in seconds) from the environment.
/// Sign with a keystore account, e.g.:
///   forge script script/Deploy.s.sol --rpc-url <url> --account <name> --broadcast
contract Deploy is Script {
    function run() external returns (DisintermediatedGrants dg) {
        address multisig = vm.envAddress("MULTISIG_ADDRESS");
        uint256 maxDonationGracePeriod = vm.envUint("MAX_DONATION_GRACE_PERIOD");
        validate(multisig, maxDonationGracePeriod);

        vm.startBroadcast();
        // `msg.sender` is the script's default sender here; the broadcasting account comes from the cheatcode.
        (, address deployer,) = vm.readCallers();
        console.log("Deploying contracts with the account:", deployer);
        console.log("Account balance:", deployer.balance);
        console.log("Multisig address:", multisig);
        console.log("Maximum donation grace period (in seconds):", maxDonationGracePeriod);

        // forge-lint: disable-next-line(unsafe-typecast) range checked in `validate`
        dg = new DisintermediatedGrants(multisig, uint32(maxDonationGracePeriod));
        vm.stopBroadcast();

        console.log("DisintermediatedGrants address:", address(dg));
    }

    /// @dev The contract accepts both values unchecked, so the script guards against obvious mistakes.
    /// A zero grace period would let grants be disbursed with no window for donors to veto.
    function validate(address _multisig, uint256 _maxDonationGracePeriod) public pure {
        require(_multisig != address(0), "MULTISIG_ADDRESS is the zero address");
        require(_maxDonationGracePeriod > 0, "MAX_DONATION_GRACE_PERIOD is zero");
        require(_maxDonationGracePeriod <= type(uint32).max, "MAX_DONATION_GRACE_PERIOD does not fit in uint32");
    }
}
