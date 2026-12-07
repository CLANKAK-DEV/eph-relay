// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

/// @notice Reads an instantaneous EPH price in wei per 1e18 EPH (for example from the Uniswap v4 pool).
interface ISpotSource {
    function spotWeiPerEph() external view returns (uint256);
}

/// @title SampledTwapOracle
/// @notice The official EPH pool is a Uniswap v4 pool with no oracle hook, so there is no built-in TWAP.
///         This contract builds one from permissionless samples: anyone may poke() at most once per
///         MIN_INTERVAL. Each sample may move at most MAX_STEP_BPS from the previous one (clamp), and the price
///         used is the time-weighted mean over WINDOW. Reads revert when samples are stale or too few.
///         It is only used when an integrator buys gas credits with EPH, never to settle a withdrawal.
contract SampledTwapOracle {
    struct Obs {
        uint64 ts;
        uint192 cumulative; // sum of price * seconds
    }

    ISpotSource public immutable source;
    uint256 public immutable minInterval;
    uint256 public immutable window;
    uint256 public immutable maxStale;
    uint256 public immutable maxStepBps;

    uint256 public constant SIZE = 64;
    Obs[SIZE] public obs;
    uint256 public head; // index of the newest observation
    uint256 public count;
    uint256 public lastPrice;

    event Poked(uint256 spot, uint256 recorded, uint64 ts);

    error TooSoon();
    error NotEnoughHistory();
    error Stale();
    error ZeroPrice();

    constructor(ISpotSource source_, uint256 minInterval_, uint256 window_, uint256 maxStale_, uint256 maxStepBps_) {
        source = source_;
        minInterval = minInterval_;
        window = window_;
        maxStale = maxStale_;
        maxStepBps = maxStepBps_;
    }

    function poke() external {
        uint256 spot = source.spotWeiPerEph();
        if (spot == 0) revert ZeroPrice();
        uint256 recorded = spot;
        if (count == 0) {
            obs[0] = Obs(uint64(block.timestamp), 0);
            count = 1;
            lastPrice = spot;
            emit Poked(spot, spot, uint64(block.timestamp));
            return;
        }
        Obs memory last = obs[head];
        if (block.timestamp < last.ts + minInterval) revert TooSoon();
        // Clamp the step so one manipulated block can move the series only a bounded amount.
        uint256 hi = lastPrice * (10_000 + maxStepBps) / 10_000;
        uint256 lo = lastPrice * (10_000 - maxStepBps) / 10_000;
        if (recorded > hi) recorded = hi;
        if (recorded < lo) recorded = lo;
        uint192 cum = last.cumulative + uint192(lastPrice * (block.timestamp - last.ts));
        head = (head + 1) % SIZE;
        obs[head] = Obs(uint64(block.timestamp), cum);
        if (count < SIZE) count++;
        lastPrice = recorded;
        emit Poked(spot, recorded, uint64(block.timestamp));
    }

    /// @notice Time-weighted mean price over at least WINDOW seconds, in wei per 1e18 EPH.
    function twapWeiPerEph() external view returns (uint256) {
        if (count < 2) revert NotEnoughHistory();
        Obs memory newest = obs[head];
        if (block.timestamp > newest.ts + maxStale) revert Stale();
        uint256 nowCum = newest.cumulative + lastPrice * (block.timestamp - newest.ts);
        // Walk back to the newest observation that is at least WINDOW old.
        uint256 i = head;
        for (uint256 k = 0; k < count; k++) {
            Obs memory o = obs[i];
            if (block.timestamp - o.ts >= window) {
                return (nowCum - o.cumulative) / (block.timestamp - o.ts);
            }
            i = (i + SIZE - 1) % SIZE;
        }
        revert NotEnoughHistory();
    }
}
