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
import {NativeBridge} from "../../../src/NativeBridge.sol";
import {SafeLocalBase} from "../SafeLocal.s.sol";
import "../../testnet/utils/Constants.sol";
import "../../testnet/utils/Roles.sol";
import "../Salts.sol";

interface IEndpointDelegates {
    function delegates(address oapp) external view returns (address);
}

/// @title DeployNativeBridge (Adiri)
/// @notice Deploys NativeBridge (LayerZero NativeOFTAdapter - TEL is Adiri's native gas token)
///         from the deployer Safe 0x6012...eB03 via CreateX CREATE3, grants pause roles, peers it
///         with the Ethereum Sepolia TelcoinBridge and pins the LayerZero config for that lane.
///         Single MultiSend batch, one Safe nonce.
///
/// @dev    Same Safe + same salt as every other chain, so the bridge lands at the shared
///         0x6A7E...6a7e address (asserted below). This is the rehearsal for Telcoin Network
///         mainnet: identical deployer, signing flow and address.
///
///         Adiri has no Safe Transaction Service, hence SafeLocalBase (simulate / show / approve /
///         execute) instead of the propose flow used on the Sepolias.
///
///         Only the Ethereum Sepolia lane is wired: LayerZero has no Adiri <-> Base Sepolia
///         pathway. The Sepolia side is script/testnet/write/ConfigureAdiriLane.s.sol.
///
///         Confirmations must mirror that script: Adiri attests its own sends after 1 block and
///         demands 2 Sepolia confirmations on receive.
contract DeployNativeBridge is SafeLocalBase {
    address constant EXPECTED_BRIDGE = 0x6A7E6616653e84eee0c70257eC2E3d79A4476a7e;
    /// @dev TelcoinBridge on Ethereum Sepolia - the same shared address.
    address constant SEPOLIA_BRIDGE = EXPECTED_BRIDGE;

    bytes32 constant PAUSER_ROLE = keccak256("PAUSER_ROLE");
    bytes32 constant UNPAUSER_ROLE = keccak256("UNPAUSER_ROLE");

    uint32 constant CONFIG_TYPE_EXECUTOR = 1;
    uint32 constant CONFIG_TYPE_ULN = 2;
    uint16 constant MSG_TYPE_SEND = 1;

    uint64 constant ADIRI_SEND_CONFIRMATIONS = 1;
    uint64 constant SEPOLIA_SEND_CONFIRMATIONS = 2;
    uint32 constant MAX_MESSAGE_SIZE = 10000;
    /// @dev lzReceive gas enforced for deliveries ON Ethereum Sepolia (matches 2_ConfigureDVNs).
    uint128 constant SEPOLIA_LZ_RECEIVE_GAS = 100_000;

    function _safe() internal pure override returns (address) {
        return ADMIN;
    }

    function _guardedSalt() internal pure returns (bytes32) {
        return SaltMath.guardSalt(ADMIN, NATIVE_BRIDGE_SALT);
    }

    function expectedAddress() public view returns (address) {
        bytes32 transformedSalt = SaltMath.getCreateXGuardedSalt(_guardedSalt(), ADMIN);
        return ICreateX(CREATEX).computeCreate3Address(transformedSalt, CREATEX);
    }

    function _txn() internal view override returns (address, uint256, bytes memory, uint8, string memory) {
        require(block.chainid == ADIRI_CHAIN_ID, "Not connected to Adiri");
        address bridge = expectedAddress();
        require(bridge == EXPECTED_BRIDGE, "CREATE3 address is not the shared bridge address");
        require(bridge.code.length == 0, "NativeBridge already deployed");

        uint32 sepoliaEid = ETH_SEPOLIA_LZ_CHAIN_ID_V2;
        ILayerZeroEndpointV2 endpoint = ILayerZeroEndpointV2(ADIRI_LZ_ENDPOINT_V2);

        address[] memory targets = new address[](9);
        bytes[] memory datas = new bytes[](9);

        // 1. Deploy NativeBridge (owner/delegate = deployer Safe)
        targets[0] = CREATEX;
        datas[0] = abi.encodeCall(
            ICreateX.deployCreate3,
            (_guardedSalt(), bytes.concat(type(NativeBridge).creationCode, abi.encode(ADIRI_LZ_ENDPOINT_V2, ADMIN)))
        );

        // 2-3. Pause roles (same pauser/unpauser Safes as every other chain)
        targets[1] = bridge;
        datas[1] = abi.encodeCall(IAccessControl.grantRole, (PAUSER_ROLE, PAUSER));
        targets[2] = bridge;
        datas[2] = abi.encodeCall(IAccessControl.grantRole, (UNPAUSER_ROLE, UNPAUSER));

        // 4. Peer the Ethereum Sepolia TelcoinBridge
        targets[3] = bridge;
        datas[3] = abi.encodeCall(IOAppCore.setPeer, (sepoliaEid, bytes32(uint256(uint160(SEPOLIA_BRIDGE)))));

        // 5-6. Pin send library + send config (ULN + executor) for Adiri -> Sepolia
        targets[4] = ADIRI_LZ_ENDPOINT_V2;
        datas[4] = abi.encodeCall(endpoint.setSendLibrary, (bridge, sepoliaEid, ADIRI_LZ_SEND_ULN_302));

        SetConfigParam[] memory sendParams = new SetConfigParam[](2);
        sendParams[0] = SetConfigParam({
            eid: sepoliaEid,
            configType: CONFIG_TYPE_ULN,
            config: _ulnConfig(ADIRI_SEND_CONFIRMATIONS)
        });
        sendParams[1] = SetConfigParam({
            eid: sepoliaEid,
            configType: CONFIG_TYPE_EXECUTOR,
            config: abi.encode(ExecutorConfig({maxMessageSize: MAX_MESSAGE_SIZE, executor: ADIRI_LZ_EXECUTOR}))
        });
        targets[5] = ADIRI_LZ_ENDPOINT_V2;
        datas[5] = abi.encodeCall(endpoint.setConfig, (bridge, ADIRI_LZ_SEND_ULN_302, sendParams));

        // 7-8. Pin receive library + receive ULN for Sepolia -> Adiri
        targets[6] = ADIRI_LZ_ENDPOINT_V2;
        datas[6] = abi.encodeCall(endpoint.setReceiveLibrary, (bridge, sepoliaEid, ADIRI_LZ_RECEIVE_ULN_302, 0));

        SetConfigParam[] memory recvParams = new SetConfigParam[](1);
        recvParams[0] = SetConfigParam({
            eid: sepoliaEid,
            configType: CONFIG_TYPE_ULN,
            config: _ulnConfig(SEPOLIA_SEND_CONFIRMATIONS)
        });
        targets[7] = ADIRI_LZ_ENDPOINT_V2;
        datas[7] = abi.encodeCall(endpoint.setConfig, (bridge, ADIRI_LZ_RECEIVE_ULN_302, recvParams));

        // 9. Enforce lzReceive gas for sends to Sepolia
        EnforcedOptionParam[] memory options = new EnforcedOptionParam[](1);
        options[0] = EnforcedOptionParam({eid: sepoliaEid, msgType: MSG_TYPE_SEND, options: _lzReceiveOption()});
        targets[8] = bridge;
        datas[8] = abi.encodeCall(IOAppOptionsType3.setEnforcedOptions, (options));

        return (
            _multiSendCallOnly(),
            0,
            _packMultiSend(targets, datas),
            OP_DELEGATECALL,
            "Deploy NativeBridge on Adiri + pause roles + Sepolia peer + LayerZero config (0x6012 Safe MultiSend)"
        );
    }

    /// @dev Required = [LayerZero Labs] - the only live DVN on Adiri.
    function _ulnConfig(uint64 confirmations) internal pure returns (bytes memory) {
        address[] memory required = new address[](1);
        required[0] = ADIRI_LZ_DVN;
        return abi.encode(
            UlnConfig({
                confirmations: confirmations,
                requiredDVNCount: 1,
                optionalDVNCount: 0,
                optionalDVNThreshold: 0,
                requiredDVNs: required,
                optionalDVNs: new address[](0)
            })
        );
    }

    /// @dev TYPE_3 options: executor lzReceive with SEPOLIA_LZ_RECEIVE_GAS (same encoding as BaseConfigureDVNs).
    function _lzReceiveOption() internal pure returns (bytes memory) {
        return abi.encodePacked(uint16(3), uint8(1), uint16(17), uint8(1), SEPOLIA_LZ_RECEIVE_GAS);
    }

    function _verify() internal view override {
        NativeBridge bridge = NativeBridge(payable(EXPECTED_BRIDGE));
        uint32 sepoliaEid = ETH_SEPOLIA_LZ_CHAIN_ID_V2;
        ILayerZeroEndpointV2 endpoint = ILayerZeroEndpointV2(ADIRI_LZ_ENDPOINT_V2);

        require(address(bridge).code.length > 0, "No code at NativeBridge address");
        require(bridge.owner() == ADMIN, "owner != deployer Safe");
        require(IEndpointDelegates(ADIRI_LZ_ENDPOINT_V2).delegates(address(bridge)) == ADMIN, "LZ delegate != deployer Safe");
        require(address(bridge.endpoint()) == ADIRI_LZ_ENDPOINT_V2, "wrong endpoint");
        require(bridge.hasRole(PAUSER_ROLE, PAUSER), "pauser role missing");
        require(bridge.hasRole(UNPAUSER_ROLE, UNPAUSER), "unpauser role missing");
        require(bridge.peers(sepoliaEid) == bytes32(uint256(uint160(SEPOLIA_BRIDGE))), "Sepolia peer not set");
        require(!endpoint.isDefaultSendLibrary(address(bridge), sepoliaEid), "send library not pinned");
        require(endpoint.getSendLibrary(address(bridge), sepoliaEid) == ADIRI_LZ_SEND_ULN_302, "wrong send library");
        (address recvLib, bool isDefault) = endpoint.getReceiveLibrary(address(bridge), sepoliaEid);
        require(!isDefault && recvLib == ADIRI_LZ_RECEIVE_ULN_302, "receive library not pinned");
        require(
            keccak256(endpoint.getConfig(address(bridge), ADIRI_LZ_SEND_ULN_302, sepoliaEid, CONFIG_TYPE_ULN))
                == keccak256(_ulnConfig(ADIRI_SEND_CONFIRMATIONS)),
            "send ULN config mismatch"
        );
        require(
            keccak256(endpoint.getConfig(address(bridge), ADIRI_LZ_RECEIVE_ULN_302, sepoliaEid, CONFIG_TYPE_ULN))
                == keccak256(_ulnConfig(SEPOLIA_SEND_CONFIRMATIONS)),
            "receive ULN config mismatch"
        );
        require(
            keccak256(bridge.combineOptions(sepoliaEid, MSG_TYPE_SEND, bytes(""))) == keccak256(_lzReceiveOption()),
            "enforced options mismatch"
        );
        console.log("  NativeBridge verified at %s (owner, roles, peer, LayerZero config)", address(bridge));
    }

    function show() public view override {
        super.show();
        console.log("");
        console.log("NativeBridge address: %s (shared 0x6A7E...6a7e)", expectedAddress());
        console.log("Batch: deploy -> grant PAUSER -> grant UNPAUSER -> setPeer(eth-sepolia %d)", ETH_SEPOLIA_LZ_CHAIN_ID_V2);
        console.log("       -> pin send lib + ULN/executor -> pin receive lib + ULN -> enforced options");
    }
}
