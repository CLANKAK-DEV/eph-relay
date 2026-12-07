// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {FullMath} from "../lib/FullMath.sol";
import {ISpotSource} from "./SampledTwapOracle.sol";

interface IStateView {
    function getSlot0(bytes32 poolId)
        external
        view
        returns (uint160 sqrtPriceX96, int24 tick, uint24 protocolFee, uint24 lpFee);
}

/// @title V4SpotSource
/// @notice Spot price of EPH in wei from a Uniswap v4 native ETH / EPH pool, read through the v4 StateView lens.
///         With native ETH as currency0, sqrtPriceX96 encodes EPH per ETH, so wei per EPH = 2^192 * 1e18 / sqrtP^2.
contract V4SpotSource is ISpotSource {
    IStateView public immutable stateView;
    bytes32 public immutable poolId;

    constructor(IStateView stateView_, bytes32 poolId_) {
        stateView = stateView_;
        poolId = poolId_;
    }

    function spotWeiPerEph() external view returns (uint256) {
        (uint160 sqrtP,,,) = stateView.getSlot0(poolId);
        // EPH per ETH, as a 1e18 fixed point: sqrtP^2 / 2^192 * 1e18
        uint256 ephPerEth = FullMath.mulDiv(FullMath.mulDiv(sqrtP, sqrtP, 1 << 96), 1e18, 1 << 96);
        if (ephPerEth == 0) return 0;
        return FullMath.mulDiv(1e18, 1e18, ephPerEth);
    }
}
