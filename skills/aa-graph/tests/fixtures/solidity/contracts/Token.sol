// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import "./interfaces/IToken.sol";
import {SafeMath} from "./lib/SafeMath.sol";
import "./Vault.sol";

/**
 * @title Token
 * @notice A small owned token.
 */
contract Token is IToken, Ownable {
    uint256 public constant MAX_SUPPLY = 1_000_000;
    mapping(address => uint256) private balances;
    Vault private vault;

    event Moved(address indexed to, uint256 amount);
    error Insufficient(uint256 have, uint256 want);

    modifier positive(uint256 amount) {
        require(amount > 0, "zero");
        _;
    }

    enum State { Open, Closed }

    struct Grant { address to; uint256 amount; }

    constructor() Ownable(msg.sender) {
        vault = new Vault();
    }

    /// @notice Move tokens to `to`.
    function transfer(address to, uint256 amount) external positive(amount) returns (bool) {
        _debit(msg.sender, amount);
        balances[to] = SafeMath.add(balances[to], amount);
        vault.store(amount);
        emit Moved(to, amount);
        return true;
    }

    function balanceOf(address who) external view returns (uint256) {
        return balances[who];
    }

    function _debit(address from, uint256 amount) internal {
        if (balances[from] < amount) revert Insufficient(balances[from], amount);
        balances[from] -= amount;
    }
}
