// SPDX-License-Identifier: MIT
pragma solidity ^0.8.21;

import {DisintermediatedGrants} from "../../contracts/DisintermediatedGrants.sol";

/// @dev Minimal token bookkeeping shared by the non-standard mocks below.
abstract contract MockTokenBase {
    mapping(address => uint256) public balanceOf;
    mapping(address => mapping(address => uint256)) public allowance;

    function mint(address _to, uint256 _amount) external {
        balanceOf[_to] += _amount;
    }

    function approve(address _spender, uint256 _amount) external returns (bool) {
        allowance[msg.sender][_spender] = _amount;
        return true;
    }

    function _move(address _from, address _to, uint256 _amount) internal {
        allowance[_from][msg.sender] -= _amount;
        balanceOf[_from] -= _amount;
        balanceOf[_to] += _amount;
    }
}

/// @dev Signals failure by returning `false` from `transferFrom` instead of reverting, and moves nothing.
contract FalseReturningERC20 is MockTokenBase {
    function transferFrom(address, address, uint256) external pure returns (bool) {
        return false;
    }
}

/// @dev Moves funds but returns nothing from `transferFrom`, like USDT on Ethereum mainnet.
contract NoReturnERC20 is MockTokenBase {
    function transferFrom(address _from, address _to, uint256 _amount) external {
        _move(_from, _to, _amount);
    }
}

/// @dev Calls back into `disburseGrant` once from inside `transferFrom`, before moving funds, and records the outcome.
contract ReentrantERC20 is MockTokenBase {
    DisintermediatedGrants internal target;
    uint256 internal reentryGrantId;
    bool internal armed;
    bool public reentrySucceeded;
    bytes public reentryRevertData;

    function armReentry(DisintermediatedGrants _target, uint256 _grantId) external {
        target = _target;
        reentryGrantId = _grantId;
        armed = true;
    }

    function transferFrom(address _from, address _to, uint256 _amount) external returns (bool) {
        if (armed) {
            armed = false;
            try target.disburseGrant(reentryGrantId) {
                reentrySucceeded = true;
            } catch (bytes memory revertData) {
                reentryRevertData = revertData;
            }
        }
        _move(_from, _to, _amount);
        return true;
    }
}
