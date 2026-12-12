// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Test} from "forge-std/Test.sol";
import {ISignatureTransfer} from "../src/interfaces/IExternal.sol";
import {StealthDelegate} from "../src/StealthDelegate.sol";
import {RelayerParams} from "../src/RelayerParams.sol";
import {StealthForwarder, IRegistryView, IGasTank} from "../src/StealthForwarder.sol";

/// Checks a salt mined by script/vanity/mine.sh against the real CREATE2 factory code (EIP-7997 runtime code of
/// 0x4e59b44847b379578588920cA78FbF26c0B4956C, etched locally), and that the deployer-gated contracts work through a
/// public factory now that the deployer is an explicit constructor argument (v3), not msg.sender.
contract VanityCreate2Test is Test {
    address constant FACTORY = 0x4e59b44847b379578588920cA78FbF26c0B4956C;
    bytes constant FACTORY_CODE =
        hex"7fffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffe03601600081602082378035828234f58015156039578182fd5b8082525050506014600cf3";
    address constant FWD_V2 = 0x73eae173b01a24A0666c2d184Ac6f2B50D539631;
    bytes32 constant SALT = 0x784b4668851042420a06543f1e106f8b872f2ba29f44e812d43b3b0fe1a48631;
    address constant EXPECTED = 0x000000005fb6C95F24405d439A3b7D74433E53fD;

    address deployer = makeAddr("deployer");
    address governor = makeAddr("governor");
    address pool = makeAddr("pool");

    function setUp() public {
        vm.etch(FACTORY, FACTORY_CODE);
    }

    function _deploy(bytes32 salt, bytes memory initCode) internal returns (address a) {
        (bool ok, bytes memory ret) = FACTORY.call(abi.encodePacked(salt, initCode));
        require(ok && ret.length == 20, "factory");
        a = address(bytes20(ret));
    }

    function _paramsInit(address deployer_) internal view returns (bytes memory) {
        return abi.encodePacked(
            type(RelayerParams).creationCode,
            abi.encode(governor, pool, uint256(2 days), uint256(30 days), true, deployer_)
        );
    }

    function test_minedSaltLandsOnFourZeroBytes() public {
        bytes memory init = abi.encodePacked(type(StealthDelegate).creationCode, abi.encode(FWD_V2));
        assertEq(vm.computeCreate2Address(SALT, keccak256(init), FACTORY), EXPECTED);
        address a = _deploy(SALT, init);
        assertEq(a, EXPECTED);
        assertEq(uint160(a) >> 128, 0, "4 leading zero bytes");
        assertEq(StealthDelegate(payable(a)).forwarder(), FWD_V2);
    }

    /// Through a public factory the named deployer, not the factory, can admitInitial, wire and wireTank, once each.
    function test_publicFactory_explicitDeployerCanWire_factoryCannot() public {
        RelayerParams p = RelayerParams(_deploy(bytes32(0), _paramsInit(deployer)));
        address[] memory first = new address[](1);
        first[0] = makeAddr("relayer");

        vm.prank(FACTORY);
        vm.expectRevert(RelayerParams.AlreadyWired.selector);
        p.wire(makeAddr("registry"));
        vm.expectRevert(RelayerParams.AlreadyWired.selector);
        p.wire(makeAddr("registry")); // this test contract sent the factory call; it is not the deployer either

        vm.startPrank(deployer);
        p.admitInitial(first);
        p.wire(makeAddr("registry"));
        p.wireTank(makeAddr("tank"));
        vm.expectRevert(RelayerParams.AlreadyWired.selector);
        p.wire(makeAddr("other"));
        vm.stopPrank();
        assertEq(p.registry(), makeAddr("registry"));
        assertEq(p.tank(), makeAddr("tank"));
        assertTrue(p.admitted(first[0]));
    }

    /// Anyone can replay our factory call (same salt, same init code). They get the same address with the same deployer
    /// baked in, so a front-run deploy is harmless. A different deployer means different init code, so a different address.
    function test_frontRunDeployIsHarmless_deployerIsInTheAddress() public {
        address predicted = vm.computeCreate2Address(bytes32(uint256(7)), keccak256(_paramsInit(deployer)), FACTORY);
        vm.prank(makeAddr("attacker"));
        RelayerParams p = RelayerParams(_deploy(bytes32(uint256(7)), _paramsInit(deployer)));
        assertEq(address(p), predicted);

        vm.prank(makeAddr("attacker"));
        vm.expectRevert(RelayerParams.AlreadyWired.selector);
        p.wire(makeAddr("evil"));
        vm.prank(deployer);
        p.wire(makeAddr("registry"));
        assertEq(p.registry(), makeAddr("registry"));

        address other =
            vm.computeCreate2Address(bytes32(uint256(7)), keccak256(_paramsInit(makeAddr("attacker"))), FACTORY);
        assertTrue(other != predicted, "deployer changes the address");
    }

    function test_forwarderThroughFactory_explicitDeployerWires() public {
        RelayerParams p = RelayerParams(_deploy(bytes32(0), _paramsInit(deployer)));
        bytes memory init = abi.encodePacked(
            type(StealthForwarder).creationCode, abi.encode(p, ISignatureTransfer(makeAddr("permit2")), deployer)
        );
        StealthForwarder f = StealthForwarder(_deploy(bytes32(uint256(1)), init));
        vm.prank(FACTORY);
        vm.expectRevert(StealthForwarder.AlreadyWired.selector);
        f.wire(IRegistryView(makeAddr("registry")), IGasTank(makeAddr("tank")));
        vm.prank(deployer);
        f.wire(IRegistryView(makeAddr("registry")), IGasTank(makeAddr("tank")));
        assertEq(address(f.registry()), makeAddr("registry"));
    }

    function test_zeroDeployerRefused() public {
        vm.expectRevert(RelayerParams.BadTarget.selector);
        new RelayerParams(governor, pool, 2 days, 30 days, true, address(0));
        RelayerParams p = new RelayerParams(governor, pool, 2 days, 30 days, true, deployer);
        vm.expectRevert(StealthForwarder.ZeroDeployer.selector);
        new StealthForwarder(p, ISignatureTransfer(makeAddr("permit2")), address(0));
    }
}
