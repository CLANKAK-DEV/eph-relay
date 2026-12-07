// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {EIP712} from "./lib/EIP712.sol";
import {ECDSA} from "./lib/ECDSA.sol";
import {SafeERC20} from "./lib/SafeERC20.sol";
import {RelayerParams} from "./RelayerParams.sol";
import {StealthForwarder} from "./StealthForwarder.sol";

/// @title RelayerRegistry
/// @notice Relayers bond $EPH to be listed. The bond backs two kinds of promise:
///         1. a signed Receipt ("I will execute withdrawal X by time T"), and
///         2. a standing on-chain Policy ("I relay any valid withdrawal of token K paying at least F bps,
///            within W seconds of it being posted on-chain").
///         Breaking either is proven the same way, by execution: someone else executes the withdrawal late
///         through the forwarder, which records when and by whom. A withdrawal that can never execute can never
///         be used to slash. Slashed EPH is burned, minus a capped reward to whoever proved the fault.
contract RelayerRegistry is EIP712 {
    using SafeERC20 for address;

    struct Relayer {
        uint128 bond;
        uint64 exitAt; // 0 while active; set by requestExit
        bool registered;
        bool ejected;
        address signer; // key that signs Receipts; fixed for the life of the registration
        bytes32 metaHash; // hash of the endpoint and policy document published off-chain
    }

    struct Policy {
        uint16 minFeeBps; // 0 = not offered for this token
        uint32 window; // seconds to execute after an on-chain challenge
    }

    struct Receipt {
        address relayer;
        bytes32 withdrawal;
        uint64 relayBy;
    }

    bytes32 public constant RECEIPT_TYPEHASH =
        keccak256("Receipt(address relayer,bytes32 withdrawal,uint64 relayBy)");
    address public constant BURN = 0x000000000000000000000000000000000000dEaD;

    address public immutable eph;
    RelayerParams public immutable params;
    StealthForwarder public immutable forwarder;

    mapping(address => Relayer) public relayers;
    mapping(address => mapping(address => Policy)) public policies;
    /// @notice challengedAt[withdrawal][relayer]: when a withdrawal was posted on-chain against a relayer's policy.
    mapping(bytes32 => mapping(address => uint64)) public challengedAt;
    /// @notice Each (withdrawal, relayer) fault can be slashed once.
    mapping(bytes32 => mapping(address => bool)) public slashed;

    event Registered(address indexed relayer, address signer, uint256 bond, bytes32 metaHash);
    event BondAdded(address indexed relayer, uint256 amount);
    event PolicySet(address indexed relayer, address indexed token, uint16 minFeeBps, uint32 window);
    event ExitRequested(address indexed relayer, uint64 exitAt);
    event BondWithdrawn(address indexed relayer, uint256 amount);
    event Challenged(
        bytes32 indexed withdrawal,
        address indexed relayer,
        StealthForwarder.Withdrawal w,
        bytes stealthSig,
        StealthForwarder.Pull pull
    );
    event Slashed(address indexed relayer, bytes32 indexed reason, uint256 amount, address claimant, uint256 reward);
    event Ejected(address indexed relayer, uint256 bps, bytes32 evidenceHash);

    error NotAdmitted();
    error BondTooLow();
    error AlreadyRegistered();
    error NotRegistered();
    error Exiting();
    error NotExiting();
    error TooEarly();
    error BadReceipt();
    error NotLate();
    error ClaimWindowClosed();
    error AlreadySlashed();
    error PolicyNotMet();
    error AlreadyChallenged();
    error OnlyParams();
    error WindowTooLong();

    constructor(address eph_, RelayerParams params_, StealthForwarder forwarder_)
        EIP712("ephemeral RelayerRegistry", "1")
    {
        eph = eph_;
        params = params_;
        forwarder = forwarder_;
    }

    // ------------------------------------------------------------------ lifecycle

    function register(uint256 bond, address signer, bytes32 metaHash) external {
        Relayer storage r = relayers[msg.sender];
        if (r.registered) revert AlreadyRegistered();
        if (params.get(RelayerParams.Param.ADMISSION_OPEN) == 0 && !params.admitted(msg.sender)) revert NotAdmitted();
        if (bond < params.get(RelayerParams.Param.MIN_BOND)) revert BondTooLow();
        eph.safeTransferFrom(msg.sender, address(this), bond);
        relayers[msg.sender] = Relayer(uint128(bond), 0, true, false, signer, metaHash);
        emit Registered(msg.sender, signer, bond, metaHash);
    }

    function addBond(uint256 amount) external {
        Relayer storage r = relayers[msg.sender];
        if (!r.registered) revert NotRegistered();
        eph.safeTransferFrom(msg.sender, address(this), amount);
        r.bond += uint128(amount);
        emit BondAdded(msg.sender, amount);
    }

    function setPolicy(address token, uint16 minFeeBps, uint32 window) external {
        if (!relayers[msg.sender].registered) revert NotRegistered();
        if (window > params.get(RelayerParams.Param.CHALLENGE_WINDOW_MAX)) revert WindowTooLong();
        policies[msg.sender][token] = Policy(minFeeBps, window);
        emit PolicySet(msg.sender, token, minFeeBps, window);
    }

    /// @notice Stop taking work. The bond stays slashable for UNBOND_DELAY.
    function requestExit() external {
        Relayer storage r = relayers[msg.sender];
        if (!r.registered) revert NotRegistered();
        if (r.exitAt != 0) revert Exiting();
        r.exitAt = uint64(block.timestamp + params.get(RelayerParams.Param.UNBOND_DELAY));
        emit ExitRequested(msg.sender, r.exitAt);
    }

    function withdrawBond() external {
        Relayer memory r = relayers[msg.sender];
        if (r.exitAt == 0) revert NotExiting();
        if (block.timestamp < r.exitAt) revert TooEarly();
        delete relayers[msg.sender];
        if (r.bond != 0) eph.safeTransfer(msg.sender, r.bond);
        emit BondWithdrawn(msg.sender, r.bond);
    }

    function isActive(address relayer) public view returns (bool) {
        Relayer memory r = relayers[relayer];
        return r.registered && !r.ejected && r.exitAt == 0 && r.bond >= params.get(RelayerParams.Param.MIN_BOND);
    }

    // ------------------------------------------------------------------ fault 1: broken receipt

    function hashReceipt(Receipt calldata rc) public view returns (bytes32) {
        return _hashTyped(keccak256(abi.encode(RECEIPT_TYPEHASH, rc.relayer, rc.withdrawal, rc.relayBy)));
    }

    /// @notice Prove a relayer broke its Receipt: the withdrawal ran later than relayBy + LATE_GRACE, or ran only
    ///         because someone else executed it after relayBy. The caller usually executed it themselves first.
    function slashLate(Receipt calldata rc, bytes calldata relayerSig) external {
        Relayer storage r = relayers[rc.relayer];
        if (!r.registered) revert NotRegistered();
        if (ECDSA.recover(hashReceipt(rc), relayerSig) != r.signer) revert BadReceipt();
        _checkLate(rc.withdrawal, rc.relayer, rc.relayBy);
        _slashLiveness(rc.relayer, rc.withdrawal);
    }

    // ------------------------------------------------------------------ fault 2: censorship against a policy

    /// @notice Post a withdrawal on-chain against a relayer's standing policy. Everything the relayer needs to
    ///         execute is in the event. Post from an address that is not linked to the stealth owner.
    function challenge(
        address relayer,
        StealthForwarder.Withdrawal calldata w,
        bytes calldata stealthSig,
        StealthForwarder.Pull calldata pull
    ) external returns (bytes32 digest) {
        if (!isActive(relayer)) revert NotRegistered();
        Policy memory pol = policies[relayer][w.token];
        if (pol.minFeeBps == 0 || w.maxFee * 10_000 < w.amount * pol.minFeeBps) revert PolicyNotMet();
        // The relayer must have the full window available, inside the user's own deadline.
        if (w.deadline < block.timestamp + pol.window || w.notBefore > block.timestamp) revert PolicyNotMet();
        if (w.exclusiveRelayer != address(0) && w.exclusiveRelayer != relayer && w.exclusiveUntil > block.timestamp) {
            revert PolicyNotMet();
        }
        digest = forwarder.hashWithdrawal(w);
        if (forwarder.executedAt(digest) != 0) revert PolicyNotMet();
        if (challengedAt[digest][relayer] != 0) revert AlreadyChallenged();
        challengedAt[digest][relayer] = uint64(block.timestamp);
        _challengeWindow[digest][relayer] = pol.window;
        emit Challenged(digest, relayer, w, stealthSig, pull);
    }

    function slashCensored(bytes32 digest, address relayer) external {
        uint64 at = challengedAt[digest][relayer];
        if (at == 0) revert PolicyNotMet();
        // The window published at challenge time is what the relayer promised; later edits do not change it.
        _checkLate(digest, relayer, at + _challengeWindow[digest][relayer]);
        _slashLiveness(relayer, digest);
    }

    /// @dev Delivery window promised by the policy at the moment of the challenge.
    mapping(bytes32 => mapping(address => uint32)) private _challengeWindow;

    // ------------------------------------------------------------------ fault 3: governance ejection

    /// @notice Only RelayerParams, after a timelocked EJECT proposal (evidence of off-chain linking or a censorship
    ///         pattern that has no on-chain proof). The relayer is ejected and loses up to EVIDENCE_SLASH_MAX_BPS.
    function governanceSlash(address relayer, uint256 bps, bytes32 evidenceHash) external {
        if (msg.sender != address(params)) revert OnlyParams();
        Relayer storage r = relayers[relayer];
        if (!r.registered) revert NotRegistered();
        r.ejected = true;
        uint256 amount = (uint256(r.bond) * bps) / 10_000;
        r.bond -= uint128(amount);
        if (r.exitAt == 0) r.exitAt = uint64(block.timestamp + params.get(RelayerParams.Param.UNBOND_DELAY));
        if (amount != 0) eph.safeTransfer(BURN, amount);
        emit Ejected(relayer, bps, evidenceHash);
        emit Slashed(relayer, evidenceHash, amount, address(0), 0);
    }

    // ------------------------------------------------------------------ internals

    function _checkLate(bytes32 digest, address relayer, uint64 relayBy) private view {
        (uint64 at,) = forwarder.executions(digest);
        uint256 grace = params.get(RelayerParams.Param.LATE_GRACE);
        // Not executed yet: nothing is proven. Executed on time by anyone: no fault.
        if (at == 0 || at <= relayBy + grace) revert NotLate();
        // The relayer itself executing late is still late; it is not exempt.
        if (block.timestamp > uint256(relayBy) + params.get(RelayerParams.Param.CLAIM_WINDOW)) {
            revert ClaimWindowClosed();
        }
        if (slashed[digest][relayer]) revert AlreadySlashed();
    }

    function _slashLiveness(address relayer, bytes32 digest) private {
        slashed[digest][relayer] = true;
        Relayer storage r = relayers[relayer];
        uint256 amount = (params.get(RelayerParams.Param.MIN_BOND) * params.get(RelayerParams.Param.LIVENESS_SLASH_BPS))
            / 10_000;
        if (amount > r.bond) amount = r.bond;
        r.bond -= uint128(amount);
        uint256 reward = (amount * params.get(RelayerParams.Param.CLAIMANT_REWARD_BPS)) / 10_000;
        if (reward != 0) eph.safeTransfer(msg.sender, reward);
        if (amount - reward != 0) eph.safeTransfer(BURN, amount - reward);
        emit Slashed(relayer, digest, amount, msg.sender, reward);
    }
}
