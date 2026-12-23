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

/// @title RestoreOutboundCanary (Telcoin Network mainnet)
/// @notice Changes the NativeBridge SEND config for the Ethereum / Base / Polygon lanes from
///         3 required DVNs back to 4: LayerZero Labs, Canary, Nethermind (Twinstake) and Horizen.
///         Reverses 2_UpdateOutboundDVNs.s.sol now that Canary attests messages that originate
///         on Telcoin Network (its node was fixed, 2026-12-18).
///
/// @dev    The NativeBridge RECEIVE config is NOT touched - inbound has been 4 of 4 throughout.
///
///         ORDERING MATTERS (unlike the removal). This side starts assigning and paying Canary
///         on sends; the satellites' RECEIVE config (script/mainnet/write/
///         ConfigureTelcoinNetworkLane.s.sol) is what makes its signature REQUIRED.
///           1. Execute this first. In between, messages carry 4 signatures and the satellites
///              accept 3 - nothing stalls.
///           2. Confirm Canary really attests an outbound message, and let every message sent
///              before step 1 be delivered.
///           3. Only then execute the satellite batches. A message sent before step 1 was never
///              assigned to Canary, so it would stall if the satellites already required Canary.
///
///         One endpoint.setConfig call covering all three lanes; no MultiSend needed.
///         See SafeLocalBase for simulate() / show() / approve() / execute().
contract RestoreOutboundCanary is SafeLocalBase {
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
        address[] memory required = new address[](4);
        required[0] = TELCOIN_NETWORK_DVN_NETHERMIND;
        required[1] = TELCOIN_NETWORK_DVN_HORIZEN;
        required[2] = TELCOIN_NETWORK_DVN_CANARY;
        required[3] = TELCOIN_NETWORK_DVN_LAYERZERO_LABS;
        return abi.encode(
            UlnConfig({
                confirmations: TN_SEND_CONFIRMATIONS,
                requiredDVNCount: 4,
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
            "NativeBridge outbound DVNs: 3 -> 4 required (restore Canary) for Ethereum, Base, Polygon"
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
            console.log("  eid %d: send = 4 required, receive = 4 required, quoteSend %d wei", eids[i], fee.nativeFee);
        }
    }
}
