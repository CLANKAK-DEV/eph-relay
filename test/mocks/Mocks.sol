// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {ERC20} from "solmate/src/tokens/ERC20.sol";

/// @notice Same behaviour as the verified $EPH token (solmate ERC20 with EIP-2612 permit, fixed supply minted to
///         a launcher, trading gate). Source on Sourcify: chain 1, 0xc1A5D2A623C44408553Fe720570530e1710b9F46.
contract MockEPH is ERC20 {
    error TradingNotOpen();

    address public immutable launcher;
    bool public tradingOpen;

    constructor(address _launcher) ERC20("ephemeral", "EPH", 18) {
        launcher = _launcher;
        _mint(_launcher, 1_000_000_000e18);
    }

    function owner() external pure returns (address) {
        return address(0);
    }

    function openTrading() external {
        require(msg.sender == launcher && !tradingOpen);
        tradingOpen = true;
    }

    function transfer(address to, uint256 amount) public override returns (bool) {
        if (!tradingOpen && msg.sender != launcher) revert TradingNotOpen();
        return super.transfer(to, amount);
    }

    function transferFrom(address from, address to, uint256 amount) public override returns (bool) {
        if (!tradingOpen && from != launcher) revert TradingNotOpen();
        return super.transferFrom(from, to, amount);
    }
}

/// @notice ERC-20 without permit.
contract PlainToken {
    string public name = "Plain";
    string public symbol = "PLN";
    uint8 public decimals = 6;
    mapping(address => uint256) public balanceOf;
    mapping(address => mapping(address => uint256)) public allowance;

    function mint(address to, uint256 a) external {
        balanceOf[to] += a;
    }

    function approve(address s, uint256 a) external returns (bool) {
        allowance[msg.sender][s] = a;
        return true;
    }

    function transfer(address to, uint256 a) external returns (bool) {
        balanceOf[msg.sender] -= a;
        balanceOf[to] += a;
        return true;
    }

    function transferFrom(address f, address to, uint256 a) external returns (bool) {
        uint256 al = allowance[f][msg.sender];
        if (al != type(uint256).max) allowance[f][msg.sender] = al - a;
        balanceOf[f] -= a;
        balanceOf[to] += a;
        return true;
    }
}

/// @notice USDT style: transfer and transferFrom return nothing.
contract NoReturnToken {
    mapping(address => uint256) public balanceOf;
    mapping(address => mapping(address => uint256)) public allowance;

    function mint(address to, uint256 a) external {
        balanceOf[to] += a;
    }

    function approve(address s, uint256 a) external {
        allowance[msg.sender][s] = a;
    }

    function transfer(address to, uint256 a) external {
        balanceOf[msg.sender] -= a;
        balanceOf[to] += a;
    }

    function transferFrom(address f, address to, uint256 a) external {
        allowance[f][msg.sender] -= a;
        balanceOf[f] -= a;
        balanceOf[to] += a;
    }
}

contract MockSpot {
    uint256 public spotWeiPerEph;

    function set(uint256 p) external {
        spotWeiPerEph = p;
    }
}

contract MockStateView {
    uint160 public sqrtP;

    function set(uint160 s) external {
        sqrtP = s;
    }

    function getSlot0(bytes32) external view returns (uint160, int24, uint24, uint24) {
        return (sqrtP, 0, 0, 0);
    }
}
