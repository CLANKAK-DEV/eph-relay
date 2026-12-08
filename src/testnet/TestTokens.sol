// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {ERC20} from "solmate/src/tokens/ERC20.sol";

/// @notice TESTNET ONLY. Stands in for $EPH on Sepolia: the same solmate ERC-20 base with EIP-2612 permit that the
///         verified mainnet token uses, plus an open faucet. It has no value and is never deployed on mainnet.
contract TestEPH is ERC20 {
    constructor() ERC20("ephemeral test token", "tEPH", 18) {}

    function mint(address to, uint256 amount) external {
        require(amount <= 100_000_000e18, "faucet cap");
        _mint(to, amount);
    }
}

/// @notice TESTNET ONLY. ERC-20 with no permit, to exercise the EIP-7702 delegate path.
contract TestPlain is ERC20 {
    constructor() ERC20("test plain token", "tPLAIN", 6) {}

    function mint(address to, uint256 amount) external {
        require(amount <= 1_000_000_000e6, "faucet cap");
        _mint(to, amount);
    }

    /// @dev Strip permit: calling it reverts, like a token that never had it.
    function permit(address, address, uint256, uint256, uint8, bytes32, bytes32) public pure override {
        revert("no permit");
    }
}

/// @notice TESTNET ONLY. Settable price source for the sampled TWAP (Sepolia has no EPH pool).
contract TestSpot {
    uint256 public spotWeiPerEph = 2e10;
    address public immutable owner = msg.sender;

    function set(uint256 p) external {
        require(msg.sender == owner, "owner");
        spotWeiPerEph = p;
    }
}
