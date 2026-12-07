// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Base} from "./Base.t.sol";
import {SampledTwapOracle} from "../src/oracle/SampledTwapOracle.sol";
import {V4SpotSource, IStateView} from "../src/oracle/V4SpotSource.sol";
import {MockStateView} from "./mocks/Mocks.sol";

contract OracleTest is Base {
    function test_needsHistory() public {
        vm.expectRevert(SampledTwapOracle.NotEnoughHistory.selector);
        oracle.twapWeiPerEph();
        oracle.poke();
        vm.expectRevert(SampledTwapOracle.NotEnoughHistory.selector);
        oracle.twapWeiPerEph();
    }

    function test_tooSoon() public {
        oracle.poke();
        _skip(59);
        vm.expectRevert(SampledTwapOracle.TooSoon.selector);
        oracle.poke();
    }

    function test_flatPrice() public {
        _seedOracle();
        assertEq(oracle.twapWeiPerEph(), PRICE);
    }

    function test_oneBlockSpikeIsClampedAndDiluted() public {
        _seedOracle();
        spot.set(PRICE * 100); // attacker pushes spot 100x for one sample
        _skip(60);
        oracle.poke();
        spot.set(PRICE);
        _skip(60);
        oracle.poke();
        uint256 twap = oracle.twapWeiPerEph();
        // Clamp limits the sample to +10%, and it is weighted 60s out of a 30 minute window.
        assertLt(twap, PRICE * 1005 / 1000);
        assertGe(twap, PRICE);
    }

    function test_stale() public {
        _seedOracle();
        _skip(2 hours + 1);
        vm.expectRevert(SampledTwapOracle.Stale.selector);
        oracle.twapWeiPerEph();
    }

    function test_zeroSpotRejected() public {
        spot.set(0);
        vm.expectRevert(SampledTwapOracle.ZeroPrice.selector);
        oracle.poke();
    }

    function test_trendFollowsWithLag() public {
        _seedOracle();
        spot.set(PRICE * 2);
        for (uint256 i = 0; i < 60; i++) {
            _skip(60);
            oracle.poke();
        }
        uint256 twap = oracle.twapWeiPerEph();
        assertGt(twap, PRICE * 15 / 10);
        assertLe(twap, PRICE * 2);
    }

    function test_v4SpotSource_math() public {
        MockStateView sv = new MockStateView();
        V4SpotSource src = new V4SpotSource(IStateView(address(sv)), bytes32(uint256(1)));
        // 50,000,000 EPH per ETH -> 2e10 wei per EPH. sqrtP = sqrt(5e7) * 2^96
        uint256 sqrtP = 7071067811865475244 * (uint256(1) << 96) / 1e15; // sqrt(5e7) ~= 7071.0678
        sv.set(uint160(sqrtP));
        uint256 p = src.spotWeiPerEph();
        assertApproxEqRel(p, 2e10, 1e12); // within 1e-6
    }
}
