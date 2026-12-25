// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/// @notice Minimal token interface.
interface IToken {
    function transfer(address to, uint256 amount) external returns (bool);
    function balanceOf(address who) external view returns (uint256);
}
