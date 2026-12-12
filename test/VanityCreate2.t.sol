// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Test} from "forge-std/Test.sol";
import {StealthDelegate} from "../src/StealthDelegate.sol";
import {RelayerParams} from "../src/RelayerParams.sol";

/// Checks a salt mined by script/vanity/mine.sh against the real CREATE2 factory code (EIP-7997 runtime code of
/// 0x4e59b44847b379578588920cA78FbF26c0B4956C, etched locally), and documents why our deployer-gated contracts
/// cannot go through a public factory as they are.
contract VanityCreate2Test is Test {
    address constant FACTORY = 0x4e59b44847b379578588920cA78FbF26c0B4956C;
    bytes constant FACTORY_CODE =
        hex"7fffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffe03601600081602082378035828234f58015156039578182fd5b8082525050506014600cf3";
    address constant FWD_V2 = 0x73eae173b01a24A0666c2d184Ac6f2B50D539631;
    bytes32 constant SALT = 0x784b4668851042420a06543f1e106f8b872f2ba29f44e812d43b3b0fe1a48631;
    address constant EXPECTED = 0x000000005fb6C95F24405d439A3b7D74433E53fD;

    function setUp() public {
        vm.etch(FACTORY, FACTORY_CODE);
    }

    function _deploy(bytes32 salt, bytes memory initCode) internal returns (address a) {
        (bool ok, bytes memory ret) = FACTORY.call(abi.encodePacked(salt, initCode));
        require(ok && ret.length == 20, "factory");
        a = address(bytes20(ret));
    }

    function test_minedSaltLandsOnFourZeroBytes() public {
        bytes memory init = abi.encodePacked(type(StealthDelegate).creationCode, abi.encode(FWD_V2));
        assertEq(vm.computeCreate2Address(SALT, keccak256(init), FACTORY), EXPECTED);
        address a = _deploy(SALT, init);
        assertEq(a, EXPECTED);
        assertEq(uint160(a) >> 128, 0, "4 leading zero bytes");
        assertEq(StealthDelegate(payable(a)).forwarder(), FWD_V2);
    }

    /// Through a public factory, msg.sender in the constructor is the factory: RelayerParams records it as _deployer,
    /// so the deployer EOA can never call wire(). A v3 vanity deploy needs an explicit deployer argument or our own
    /// deploy-and-wire factory (docs/VANITY-CREATE2.md).
    function test_publicFactoryBecomesDeployer_wireIsLocked() public {
        address governor = makeAddr("governor");
        bytes memory init = abi.encodePacked(
            type(RelayerParams).creationCode, abi.encode(governor, makeAddr("pool"), uint256(2 days), uint256(30 days), true)
        );
        RelayerParams p = RelayerParams(_deploy(bytes32(0), init));
        vm.expectRevert(RelayerParams.AlreadyWired.selector);
        p.wire(makeAddr("registry")); // the deployer EOA (here: this test) is locked out
        vm.prank(FACTORY);
        p.wire(makeAddr("registry")); // only the factory address passes the _deployer check, and nobody can make it call wire()
        assertEq(p.registry(), makeAddr("registry"));
    }
}
