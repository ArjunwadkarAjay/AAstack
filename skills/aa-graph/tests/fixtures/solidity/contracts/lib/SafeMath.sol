// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

library SafeMath {
    /// @dev Adds two numbers, reverting on overflow.
    function add(uint256 a, uint256 b) internal pure returns (uint256) {
        uint256 c = a + b;
        require(c >= a, "overflow");
        return c;
    }
}
