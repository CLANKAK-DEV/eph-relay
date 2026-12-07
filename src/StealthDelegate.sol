// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {SafeERC20} from "./lib/SafeERC20.sol";

/// @title StealthDelegate
/// @notice EIP-7702 delegation target for a stealth address. It has one function, and only the forwarder
///         may call it. The forwarder only calls it after checking the stealth key's signature over the exact
///         token, amount, recipient and fee cap. Works for any ERC-20, with or without permit. No storage.
contract StealthDelegate {
    using SafeERC20 for address;

    address public immutable forwarder;

    error OnlyForwarder();

    constructor(address forwarder_) {
        forwarder = forwarder_;
    }

    function pull(address token, address to, uint256 amount) external returns (bool) {
        if (msg.sender != forwarder) revert OnlyForwarder();
        token.safeTransfer(to, amount);
        return true;
    }
}
