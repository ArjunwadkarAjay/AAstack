// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

contract Vault {
    uint256 public stored;

    function store(uint256 amount) external {
        stored = amount;
    }
}
