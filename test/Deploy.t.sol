// SPDX-License-Identifier: MIT
pragma solidity ^0.8.21;

import {Test} from "forge-std/Test.sol";
import {DisintermediatedGrants} from "../contracts/DisintermediatedGrants.sol";
import {Deploy} from "../script/Deploy.s.sol";

contract DeployTest is Test {
    Deploy internal deploy;
    address internal multisig = makeAddr("multisig");

    function setUp() public {
        deploy = new Deploy();
    }

    function test_Run_DeploysWithConfiguredValues() public {
        vm.setEnv("MULTISIG_ADDRESS", vm.toString(multisig));
        vm.setEnv("MAX_DONATION_GRACE_PERIOD", "100");

        DisintermediatedGrants dg = deploy.run();

        assertEq(dg.multisig(), multisig);
        assertEq(dg.maxDonationGracePeriod(), 100);
        assertFalse(dg.retired());
    }

    function test_Validate_RejectsZeroMultisig() public {
        vm.expectRevert(bytes("MULTISIG_ADDRESS is the zero address"));
        deploy.validate(address(0), 100);
    }

    function test_Validate_RejectsZeroGracePeriod() public {
        vm.expectRevert(bytes("MAX_DONATION_GRACE_PERIOD is zero"));
        deploy.validate(multisig, 0);
    }

    function testFuzz_Validate_RejectsGracePeriodAboveUint32(uint256 _gracePeriod) public {
        _gracePeriod = bound(_gracePeriod, uint256(type(uint32).max) + 1, type(uint256).max);
        vm.expectRevert(bytes("MAX_DONATION_GRACE_PERIOD does not fit in uint32"));
        deploy.validate(multisig, _gracePeriod);
    }

    function testFuzz_Validate_AcceptsAnyNonZeroUint32(uint32 _gracePeriod) public view {
        vm.assume(_gracePeriod > 0);
        deploy.validate(multisig, _gracePeriod);
    }
}
