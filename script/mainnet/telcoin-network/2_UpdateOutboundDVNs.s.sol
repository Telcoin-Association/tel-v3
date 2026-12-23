// SPDX-License-Identifier: MIT
pragma solidity ^0.8.30;

import {console} from "forge-std/console.sol";
import {ILayerZeroEndpointV2} from "@layerzerolabs/lz-evm-protocol-v2/contracts/interfaces/ILayerZeroEndpointV2.sol";
import {SetConfigParam} from "@layerzerolabs/lz-evm-protocol-v2/contracts/interfaces/IMessageLibManager.sol";
import {UlnConfig} from "@layerzerolabs/lz-evm-messagelib-v2/contracts/uln/UlnBase.sol";
import {SendParam} from "@layerzerolabs/oft-evm/contracts/interfaces/IOFT.sol";
import {MessagingFee} from "@layerzerolabs/oapp-evm/contracts/oapp/OApp.sol";
import {NativeBridge} from "../../../src/NativeBridge.sol";
import {SafeLocalBase} from "../../utils/SafeLocal.s.sol";
import "../utils/Constants.sol";
import "../utils/Roles.sol";

/// @title UpdateOutboundDVNs (Telcoin Network mainnet)
/// @notice Changes the NativeBridge SEND config for the Ethereum / Base / Polygon lanes from
///         4 required DVNs to 3: LayerZero Labs, Nethermind (Twinstake) and Horizen. Canary is
///         dropped for messages LEAVING Telcoin Network only.
///
/// @dev    Why: Canary verifies messages arriving on Telcoin Network but was not attesting
///         messages that originate there (an RPC issue on its side), which stalls every outbound
///         transfer while it is required. Decided 2026-12-17 as an interim measure.
///
///         The NativeBridge RECEIVE config is NOT touched - inbound stays 4 of 4 incl. Canary.
///
///         This side only stops assigning and paying Canary on sends. What actually lets
///         outbound messages through is the satellites' RECEIVE config, changed by
///         script/mainnet/write/ConfigureTelcoinNetworkLane.s.sol. The two must name the same
///         three providers. Either order is safe: a message sent in between simply waits until
///         the receiving side accepts three signatures.
///
///         HISTORICAL: executed 2026-12-17, reversed by 3_RestoreOutboundCanary.s.sol.
///
///         One endpoint.setConfig call covering all three lanes; no MultiSend needed.
///         See SafeLocalBase for simulate() / show() / approve() / execute().
contract UpdateOutboundDVNs is SafeLocalBase {
    address payable constant BRIDGE = payable(0x6A7E6616653e84eee0c70257eC2E3d79A4476a7e);

    uint32 constant CONFIG_TYPE_ULN = 2;
    /// @dev Unchanged from 1_DeployNativeBridge.s.sol.
    uint64 constant TN_SEND_CONFIRMATIONS = 5;

    function _safe() internal pure override returns (address) {
        return ADMIN;
    }

    function _eids() internal pure returns (uint32[3] memory) {
        return [ETH_MAINNET_LZ_CHAIN_ID_V2, BASE_MAINNET_LZ_CHAIN_ID_V2, POLYGON_MAINNET_LZ_CHAIN_ID_V2];
    }

    /// @dev Sorted ascending by address, as ULN302 requires.
    function _ulnConfig() internal pure returns (bytes memory) {
        address[] memory required = new address[](3);
        required[0] = TELCOIN_NETWORK_DVN_NETHERMIND;
        required[1] = TELCOIN_NETWORK_DVN_HORIZEN;
        required[2] = TELCOIN_NETWORK_DVN_LAYERZERO_LABS;
        return abi.encode(
            UlnConfig({
                confirmations: TN_SEND_CONFIRMATIONS,
                requiredDVNCount: 3,
                optionalDVNCount: 0,
                optionalDVNThreshold: 0,
                requiredDVNs: required,
                optionalDVNs: new address[](0)
            })
        );
    }

    function _txn() internal view override returns (address, uint256, bytes memory, uint8, string memory) {
        require(block.chainid == TELCOIN_NETWORK_CHAIN_ID, "Not connected to Telcoin Network");
        require(BRIDGE.code.length > 0, "NativeBridge not deployed");

        uint32[3] memory eids = _eids();
        SetConfigParam[] memory params = new SetConfigParam[](3);
        for (uint256 i; i < 3; ++i) {
            params[i] = SetConfigParam(eids[i], CONFIG_TYPE_ULN, _ulnConfig());
        }

        return (
            TELCOIN_NETWORK_LZ_ENDPOINT_V2,
            0,
            abi.encodeCall(
                ILayerZeroEndpointV2(TELCOIN_NETWORK_LZ_ENDPOINT_V2).setConfig,
                (BRIDGE, TELCOIN_NETWORK_LZ_SEND_ULN_302, params)
            ),
            OP_CALL,
            "NativeBridge outbound DVNs: 4 -> 3 required (drop Canary) for Ethereum, Base, Polygon"
        );
    }

    function _verify() internal view override {
        ILayerZeroEndpointV2 endpoint = ILayerZeroEndpointV2(TELCOIN_NETWORK_LZ_ENDPOINT_V2);
        uint32[3] memory eids = _eids();
        for (uint256 i; i < 3; ++i) {
            require(
                keccak256(endpoint.getConfig(BRIDGE, TELCOIN_NETWORK_LZ_SEND_ULN_302, eids[i], CONFIG_TYPE_ULN))
                    == keccak256(_ulnConfig()),
                "send ULN config mismatch"
            );
            // Receive side must be untouched: still 4 required DVNs.
            UlnConfig memory recv = abi.decode(
                endpoint.getConfig(BRIDGE, TELCOIN_NETWORK_LZ_RECEIVE_ULN_302, eids[i], CONFIG_TYPE_ULN), (UlnConfig)
            );
            require(recv.requiredDVNCount == 4 && recv.optionalDVNCount == 0, "receive config changed unexpectedly");

            MessagingFee memory fee = NativeBridge(BRIDGE).quoteSend(
                SendParam(eids[i], bytes32(uint256(uint160(ADMIN))), 1 ether, 1 ether, bytes(""), bytes(""), bytes("")),
                false
            );
            console.log("  eid %d: send = 3 required, receive = 4 required, quoteSend %d wei", eids[i], fee.nativeFee);
        }
    }
}
