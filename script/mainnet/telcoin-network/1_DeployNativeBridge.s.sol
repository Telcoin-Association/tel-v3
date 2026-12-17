// SPDX-License-Identifier: MIT
pragma solidity ^0.8.30;

import {console} from "forge-std/console.sol";
import {IAccessControl} from "@openzeppelin/contracts/access/IAccessControl.sol";
import {IOAppCore} from "@layerzerolabs/oapp-evm/contracts/oapp/interfaces/IOAppCore.sol";
import {IOAppOptionsType3, EnforcedOptionParam} from
    "@layerzerolabs/oapp-evm/contracts/oapp/interfaces/IOAppOptionsType3.sol";
import {ILayerZeroEndpointV2} from "@layerzerolabs/lz-evm-protocol-v2/contracts/interfaces/ILayerZeroEndpointV2.sol";
import {SetConfigParam} from "@layerzerolabs/lz-evm-protocol-v2/contracts/interfaces/IMessageLibManager.sol";
import {UlnConfig} from "@layerzerolabs/lz-evm-messagelib-v2/contracts/uln/UlnBase.sol";
import {ExecutorConfig} from "@layerzerolabs/lz-evm-messagelib-v2/contracts/SendLibBase.sol";
import {SaltMath} from "forge-deploy-utils/libraries/SaltMath.sol";
import {ICreateX} from "forge-deploy-utils/interfaces/ICreateX.sol";
import {SendParam} from "@layerzerolabs/oft-evm/contracts/interfaces/IOFT.sol";
import {MessagingFee} from "@layerzerolabs/oapp-evm/contracts/oapp/OApp.sol";
import {NativeBridge} from "../../../src/NativeBridge.sol";
import {SafeLocalBase} from "../../utils/SafeLocal.s.sol";
import "../utils/Constants.sol";
import "../utils/Roles.sol";
import "../utils/Salts.sol";
import "./SafeCreationCalldata.sol";

interface IEndpointDelegates {
    function delegates(address oapp) external view returns (address);
}

/// @title DeployNativeBridge (Telcoin Network mainnet)
/// @notice Deploys NativeBridge (LayerZero NativeOFTAdapter - TEL is the native gas token) from
///         the deployer Safe 0x6012...eB03 via CreateX CREATE3 at the shared 0x6A7E...6a7e
///         address, grants pause roles, peers the Ethereum / Base / Polygon TelcoinBridges and
///         pins the LayerZero config for each lane. Single MultiSend batch, one Safe nonce.
///
/// @dev    Telcoin Network has no Safe Transaction Service, hence SafeLocalBase (simulate / show /
///         approve / execute). Prerequisite: 0_ReplaySafes.s.sol (simulate() replays the Safes on
///         the fork itself if they are not there yet).
///
///         The satellite side of each lane is script/mainnet/write/ConfigureTelcoinNetworkLane.s.sol
///         and MUST use the same DVN providers and confirmations as this script.
///
///         ORDERING: this batch makes the bridge able to SEND and to verify inbound messages, but
///         nothing can arrive until the satellites peer it back. Fund the reserve with native TEL
///         before the satellite-side batches execute - inbound deliveries revert while the
///         reserve cannot cover them.
///
///         EXECUTED 2026-12-16 (Safe nonce 0). The outbound (send) DVN set below was later
///         changed to 3 of 3 without Canary by 2_UpdateOutboundDVNs.s.sol; the receive set is
///         still the 4 of 4 configured here.
///
///         DVN SET (decided 2026-12-16): all four providers that service Telcoin Network are
///         REQUIRED - LayerZero Labs, Canary, Nethermind (Twinstake) and Horizen - with no
///         optional set, so every message needs 4 of 4 signatures. This differs from the
///         satellite <-> satellite mesh (required {LayerZero Labs, Canary, Deutsche Telekom} +
///         optional 1-of-2 {Nethermind, FCAT}) because Deutsche Telekom and FCAT do not service
///         Telcoin Network. Trade-off: any single DVN outage halts the lane (transfers wait, they
///         are not lost) until it recovers or the config is changed through the Safe.
///         Change _requiredDVNs()/_optionalDVNs() here and the matching arrays in
///         ConfigureTelcoinNetworkLane.s.sol together.
contract DeployNativeBridge is SafeLocalBase {
    address constant EXPECTED_BRIDGE = 0x6A7E6616653e84eee0c70257eC2E3d79A4476a7e;

    bytes32 constant PAUSER_ROLE = keccak256("PAUSER_ROLE");
    bytes32 constant UNPAUSER_ROLE = keccak256("UNPAUSER_ROLE");

    uint32 constant CONFIG_TYPE_EXECUTOR = 1;
    uint32 constant CONFIG_TYPE_ULN = 2;
    uint16 constant MSG_TYPE_SEND = 1;
    uint32 constant MAX_MESSAGE_SIZE = 10000;

    /// @dev Telcoin Network blocks DVNs wait before attesting a send (LayerZero's default here).
    uint64 constant TN_SEND_CONFIRMATIONS = 5;

    /// @dev A satellite lane as seen from Telcoin Network.
    struct Peer {
        string name;
        uint32 eid;
        /// @dev Source-chain confirmations demanded on receive - must equal the satellite's send
        ///      confirmations (2_ConfigureDVNs.s.sol / ConfigureTelcoinNetworkLane.s.sol).
        uint64 confirmations;
        /// @dev lzReceive gas enforced for deliveries ON the satellite.
        uint128 lzReceiveGas;
    }

    // ------
    // Config
    // ------

    function _safe() internal pure override returns (address) {
        return ADMIN;
    }

    function _peers() internal pure returns (Peer[] memory peers) {
        peers = new Peer[](3);
        peers[0] = Peer("ethereum", ETH_MAINNET_LZ_CHAIN_ID_V2, 15, 100_000);
        peers[1] = Peer("base", BASE_MAINNET_LZ_CHAIN_ID_V2, 10, 100_000);
        peers[2] = Peer("polygon", POLYGON_MAINNET_LZ_CHAIN_ID_V2, 120, 100_000);
    }

    /// @dev ULN302 requires DVN arrays sorted ascending by address.
    function _requiredDVNs() internal pure returns (address[] memory dvns) {
        dvns = new address[](4);
        dvns[0] = TELCOIN_NETWORK_DVN_NETHERMIND;
        dvns[1] = TELCOIN_NETWORK_DVN_HORIZEN;
        dvns[2] = TELCOIN_NETWORK_DVN_CANARY;
        dvns[3] = TELCOIN_NETWORK_DVN_LAYERZERO_LABS;
    }

    function _optionalDVNs() internal pure returns (address[] memory dvns) {
        dvns = new address[](0);
    }

    uint8 constant OPTIONAL_DVN_THRESHOLD = 0;

    // -----
    // Batch
    // -----

    function _guardedSalt() internal pure returns (bytes32) {
        return SaltMath.guardSalt(ADMIN, NATIVE_BRIDGE_SALT);
    }

    function expectedAddress() public view returns (address) {
        bytes32 transformedSalt = SaltMath.getCreateXGuardedSalt(_guardedSalt(), ADMIN);
        return ICreateX(CREATEX).computeCreate3Address(transformedSalt, CREATEX);
    }

    function _txn() internal view override returns (address, uint256, bytes memory, uint8, string memory) {
        require(block.chainid == TELCOIN_NETWORK_CHAIN_ID, "Not connected to Telcoin Network");
        address bridge = expectedAddress();
        require(bridge == EXPECTED_BRIDGE, "CREATE3 address is not the shared bridge address");
        require(bridge.code.length == 0, "NativeBridge already deployed");
        require(PAUSER.code.length > 0 && UNPAUSER.code.length > 0, "Pauser/unpauser Safes not replayed yet");

        Peer[] memory peers = _peers();
        ILayerZeroEndpointV2 endpoint = ILayerZeroEndpointV2(TELCOIN_NETWORK_LZ_ENDPOINT_V2);

        // deploy + 2 role grants + 5 calls per peer + 1 enforced-options call
        uint256 n = 3 + peers.length * 5 + 1;
        address[] memory targets = new address[](n);
        bytes[] memory datas = new bytes[](n);
        uint256 k;

        targets[k] = CREATEX;
        datas[k++] = abi.encodeCall(
            ICreateX.deployCreate3,
            (
                _guardedSalt(),
                bytes.concat(type(NativeBridge).creationCode, abi.encode(TELCOIN_NETWORK_LZ_ENDPOINT_V2, ADMIN))
            )
        );

        targets[k] = bridge;
        datas[k++] = abi.encodeCall(IAccessControl.grantRole, (PAUSER_ROLE, PAUSER));
        targets[k] = bridge;
        datas[k++] = abi.encodeCall(IAccessControl.grantRole, (UNPAUSER_ROLE, UNPAUSER));

        EnforcedOptionParam[] memory options = new EnforcedOptionParam[](peers.length);

        for (uint256 i; i < peers.length; ++i) {
            Peer memory peer = peers[i];

            // Every TelcoinBridge lives at the same shared address.
            targets[k] = bridge;
            datas[k++] = abi.encodeCall(IOAppCore.setPeer, (peer.eid, bytes32(uint256(uint160(EXPECTED_BRIDGE)))));

            targets[k] = TELCOIN_NETWORK_LZ_ENDPOINT_V2;
            datas[k++] = abi.encodeCall(endpoint.setSendLibrary, (bridge, peer.eid, TELCOIN_NETWORK_LZ_SEND_ULN_302));

            SetConfigParam[] memory sendParams = new SetConfigParam[](2);
            sendParams[0] = SetConfigParam(peer.eid, CONFIG_TYPE_ULN, _ulnConfig(TN_SEND_CONFIRMATIONS));
            sendParams[1] = SetConfigParam(peer.eid, CONFIG_TYPE_EXECUTOR, _executorConfig());
            targets[k] = TELCOIN_NETWORK_LZ_ENDPOINT_V2;
            datas[k++] = abi.encodeCall(endpoint.setConfig, (bridge, TELCOIN_NETWORK_LZ_SEND_ULN_302, sendParams));

            targets[k] = TELCOIN_NETWORK_LZ_ENDPOINT_V2;
            datas[k++] =
                abi.encodeCall(endpoint.setReceiveLibrary, (bridge, peer.eid, TELCOIN_NETWORK_LZ_RECEIVE_ULN_302, 0));

            SetConfigParam[] memory recvParams = new SetConfigParam[](1);
            recvParams[0] = SetConfigParam(peer.eid, CONFIG_TYPE_ULN, _ulnConfig(peer.confirmations));
            targets[k] = TELCOIN_NETWORK_LZ_ENDPOINT_V2;
            datas[k++] = abi.encodeCall(endpoint.setConfig, (bridge, TELCOIN_NETWORK_LZ_RECEIVE_ULN_302, recvParams));

            options[i] = EnforcedOptionParam(peer.eid, MSG_TYPE_SEND, _lzReceiveOption(peer.lzReceiveGas));
        }

        targets[k] = bridge;
        datas[k++] = abi.encodeCall(IOAppOptionsType3.setEnforcedOptions, (options));

        return (
            _multiSendCallOnly(),
            0,
            _packMultiSend(targets, datas),
            OP_DELEGATECALL,
            "Deploy NativeBridge on Telcoin Network + pause roles + satellite peers + LayerZero config (0x6012 Safe MultiSend)"
        );
    }

    function _ulnConfig(uint64 confirmations) internal pure returns (bytes memory) {
        address[] memory required = _requiredDVNs();
        address[] memory optional = _optionalDVNs();
        return abi.encode(
            UlnConfig({
                confirmations: confirmations,
                requiredDVNCount: uint8(required.length),
                optionalDVNCount: uint8(optional.length),
                optionalDVNThreshold: OPTIONAL_DVN_THRESHOLD,
                requiredDVNs: required,
                optionalDVNs: optional
            })
        );
    }

    function _executorConfig() internal pure returns (bytes memory) {
        return abi.encode(ExecutorConfig({maxMessageSize: MAX_MESSAGE_SIZE, executor: TELCOIN_NETWORK_LZ_EXECUTOR}));
    }

    /// @dev TYPE_3 options: executor lzReceive gas (same encoding as BaseConfigureDVNs).
    function _lzReceiveOption(uint128 gas) internal pure returns (bytes memory) {
        return abi.encodePacked(uint16(3), uint8(1), uint16(17), uint8(1), gas);
    }

    // ------
    // Verify
    // ------

    function _verify() internal view override {
        NativeBridge bridge = NativeBridge(payable(EXPECTED_BRIDGE));
        ILayerZeroEndpointV2 endpoint = ILayerZeroEndpointV2(TELCOIN_NETWORK_LZ_ENDPOINT_V2);

        require(address(bridge).code.length > 0, "No code at NativeBridge address");
        require(bridge.owner() == ADMIN, "owner != deployer Safe");
        require(
            IEndpointDelegates(TELCOIN_NETWORK_LZ_ENDPOINT_V2).delegates(address(bridge)) == ADMIN,
            "LZ delegate != deployer Safe"
        );
        require(address(bridge.endpoint()) == TELCOIN_NETWORK_LZ_ENDPOINT_V2, "wrong endpoint");
        require(bridge.hasRole(PAUSER_ROLE, PAUSER), "pauser role missing");
        require(bridge.hasRole(UNPAUSER_ROLE, UNPAUSER), "unpauser role missing");
        require(!bridge.paused(), "bridge is paused");

        Peer[] memory peers = _peers();
        for (uint256 i; i < peers.length; ++i) {
            Peer memory peer = peers[i];
            string memory name = peer.name;
            require(
                bridge.peers(peer.eid) == bytes32(uint256(uint160(EXPECTED_BRIDGE))),
                string.concat("peer not set: ", name)
            );
            require(
                !endpoint.isDefaultSendLibrary(address(bridge), peer.eid)
                    && endpoint.getSendLibrary(address(bridge), peer.eid) == TELCOIN_NETWORK_LZ_SEND_ULN_302,
                string.concat("send library not pinned: ", name)
            );
            (address recvLib, bool isDefault) = endpoint.getReceiveLibrary(address(bridge), peer.eid);
            require(
                !isDefault && recvLib == TELCOIN_NETWORK_LZ_RECEIVE_ULN_302,
                string.concat("receive library not pinned: ", name)
            );
            require(
                keccak256(
                    endpoint.getConfig(address(bridge), TELCOIN_NETWORK_LZ_SEND_ULN_302, peer.eid, CONFIG_TYPE_ULN)
                ) == keccak256(_ulnConfig(TN_SEND_CONFIRMATIONS)),
                string.concat("send ULN config mismatch: ", name)
            );
            require(
                keccak256(
                    endpoint.getConfig(address(bridge), TELCOIN_NETWORK_LZ_SEND_ULN_302, peer.eid, CONFIG_TYPE_EXECUTOR)
                ) == keccak256(_executorConfig()),
                string.concat("executor config mismatch: ", name)
            );
            require(
                keccak256(
                    endpoint.getConfig(address(bridge), TELCOIN_NETWORK_LZ_RECEIVE_ULN_302, peer.eid, CONFIG_TYPE_ULN)
                ) == keccak256(_ulnConfig(peer.confirmations)),
                string.concat("receive ULN config mismatch: ", name)
            );
            require(
                keccak256(bridge.combineOptions(peer.eid, MSG_TYPE_SEND, bytes("")))
                    == keccak256(_lzReceiveOption(peer.lzReceiveGas)),
                string.concat("enforced options mismatch: ", name)
            );

            // End-to-end pricing check: quoteSend walks the pinned send library, every required
            // DVN and the executor, and reverts if any of them does not service the lane.
            MessagingFee memory fee = bridge.quoteSend(
                SendParam(peer.eid, bytes32(uint256(uint160(ADMIN))), 1 ether, 1 ether, bytes(""), bytes(""), bytes("")),
                false
            );
            console.log("  quoteSend -> %s: %d wei native fee", name, fee.nativeFee);
        }
        console.log("  NativeBridge verified at %s (owner, roles, %d peers, LayerZero config)", address(bridge), peers.length);
    }

    // -----------
    // Entrypoints
    // -----------

    /// @dev Fork dry run. Replays the three Safes on the fork first when they do not exist yet,
    ///      so the batch can be rehearsed before 0_ReplaySafes has been broadcast.
    function simulate() public override {
        _replayIfMissing(ADMIN, DEPLOYER_SAFE_CREATION);
        _replayIfMissing(PAUSER, PAUSER_SAFE_CREATION);
        _replayIfMissing(UNPAUSER, UNPAUSER_SAFE_CREATION);
        super.simulate();
    }

    function _replayIfMissing(address expected, bytes memory creationCalldata) internal {
        if (expected.code.length > 0) return;
        (bool ok, bytes memory ret) = SAFE_PROXY_FACTORY.call(creationCalldata);
        require(ok && abi.decode(ret, (address)) == expected, "Safe replay failed on fork");
        console.log("  [fork only] replayed Safe %s", expected);
    }

    function show() public view override {
        super.show();
        console.log("");
        console.log("NativeBridge address: %s (shared 0x6A7E...6a7e)", expectedAddress());
        console.log("Batch: deploy -> grant PAUSER -> grant UNPAUSER");
        console.log("       -> per satellite (ethereum, base, polygon): setPeer, pin send lib + ULN/executor,");
        console.log("          pin receive lib + ULN -> enforced options");
    }
}
