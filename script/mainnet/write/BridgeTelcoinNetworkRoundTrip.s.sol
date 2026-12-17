// SPDX-License-Identifier: MIT
pragma solidity ^0.8.30;

import {Script, console} from "forge-std/Script.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SendParam} from "@layerzerolabs/oft-evm/contracts/interfaces/IOFT.sol";
import {MessagingFee} from "@layerzerolabs/oapp-evm/contracts/oapp/OApp.sol";
import {NativeBridge} from "../../../src/NativeBridge.sol";
import {TelcoinBridge} from "../../../src/TelcoinBridge.sol";
import "../utils/Constants.sol";

/// @title BridgeTelcoinNetworkRoundTrip
/// @notice Small round-trip test of a Telcoin Network <-> satellite lane, sent from a plain EOA
///         (the broadcaster), which is also the recipient on the other side.
///
///         Leg 1 - lock native TEL on Telcoin Network, mint TEL v3 on the satellite
///         (dstEid: 30101 Ethereum, 30184 Base, 30109 Polygon):
///         ```
///         forge script script/mainnet/write/BridgeTelcoinNetworkRoundTrip.s.sol \
///           --sig "fromTelcoinNetwork(uint32)" 30109 --rpc-url $TELCOIN_NETWORK_RPC_URL \
///           --trezor --mnemonic-derivation-paths "m/44'/60'/0'/0/0" --sender <eoa> --broadcast
///         ```
///
///         Leg 2 - burn TEL v3 on the satellite, release native TEL on Telcoin Network. Run it
///         against the satellite's RPC once leg 1 has been delivered; the sender needs that
///         chain's gas token for gas + the LayerZero fee:
///         ```
///         forge script script/mainnet/write/BridgeTelcoinNetworkRoundTrip.s.sol \
///           --sig "toTelcoinNetwork()" --rpc-url $POLYGON_RPC_URL \
///           --trezor --mnemonic-derivation-paths "m/44'/60'/0'/0/0" --sender <eoa> --broadcast
///         ```
///
/// @dev    Omit --broadcast (keep --sender) to simulate. Override the amount with
///         BRIDGE_AMOUNT (wei). Track delivery at https://layerzeroscan.com/tx/<source tx hash>.
///         Leg 1 needs no pre-funded reserve (it adds to it); leg 2 is paid out of the reserve.
contract BridgeTelcoinNetworkRoundTrip is Script {
    /// @dev Shared bridge address: NativeBridge on Telcoin Network, TelcoinBridge on satellites.
    address payable constant BRIDGE = payable(0x6A7E6616653e84eee0c70257eC2E3d79A4476a7e);
    address constant TELCOIN_V3 = 0x7E13B43065380aCdeC1c2d138c579cbBbafA0731;

    uint256 constant DEFAULT_AMOUNT = 10 ether; // 10 TEL

    /// @dev Native TEL (Telcoin Network) -> TEL v3 (satellite). msg.value = amount + LayerZero fee.
    function fromTelcoinNetwork(uint32 dstEid) external {
        require(block.chainid == TELCOIN_NETWORK_CHAIN_ID, "Not connected to Telcoin Network");
        require(
            dstEid == ETH_MAINNET_LZ_CHAIN_ID_V2 || dstEid == BASE_MAINNET_LZ_CHAIN_ID_V2
                || dstEid == POLYGON_MAINNET_LZ_CHAIN_ID_V2,
            "dstEid is not a satellite"
        );
        NativeBridge bridge = NativeBridge(BRIDGE);
        address sender = msg.sender;
        uint256 amount = vm.envOr("BRIDGE_AMOUNT", DEFAULT_AMOUNT);

        SendParam memory sendParam = _sendParam(dstEid, sender, amount);
        MessagingFee memory fee = bridge.quoteSend(sendParam, false);

        console.log("=== Telcoin Network -> eid %d ===", dstEid);
        console.log("Sender / recipient:  %s", sender);
        console.log("Amount (wei):        %d", amount);
        console.log("LayerZero fee (wei): %d", fee.nativeFee);
        console.log("Sender TEL balance:  %d", sender.balance);
        console.log("Bridge reserve before: %d", BRIDGE.balance);
        require(sender.balance > amount + fee.nativeFee, "Insufficient native TEL for amount + fee + gas");

        vm.startBroadcast();
        bridge.send{value: amount + fee.nativeFee}(sendParam, fee, sender);
        vm.stopBroadcast();

        console.log("Bridge reserve after:  %d", BRIDGE.balance);
    }

    /// @dev TEL v3 (satellite) -> native TEL (Telcoin Network). Burn goes through the MintBurnWrapper.
    function toTelcoinNetwork() external {
        require(
            block.chainid == ETH_MAINNET_CHAIN_ID || block.chainid == BASE_MAINNET_CHAIN_ID
                || block.chainid == POLYGON_MAINNET_CHAIN_ID,
            "Not connected to a satellite chain"
        );
        TelcoinBridge bridge = TelcoinBridge(BRIDGE);
        IERC20 token = IERC20(TELCOIN_V3);
        address sender = msg.sender;
        address wrapper = address(bridge.minterBurner());
        uint256 amount = vm.envOr("BRIDGE_AMOUNT", DEFAULT_AMOUNT);

        SendParam memory sendParam = _sendParam(TELCOIN_NETWORK_LZ_CHAIN_ID_V2, sender, amount);
        MessagingFee memory fee = bridge.quoteSend(sendParam, false);

        console.log("=== chain %d -> Telcoin Network ===", block.chainid);
        console.log("Sender / recipient:    %s", sender);
        console.log("Amount (wei):          %d", amount);
        console.log("LayerZero fee (wei):   %d", fee.nativeFee);
        console.log("Sender TEL v3 balance: %d", token.balanceOf(sender));
        console.log("Sender gas-token balance: %d", sender.balance);
        require(token.balanceOf(sender) >= amount, "Insufficient TEL v3");
        require(sender.balance > fee.nativeFee, "Insufficient gas token for the LayerZero fee");

        vm.startBroadcast();
        if (token.allowance(sender, wrapper) < amount) token.approve(wrapper, amount);
        bridge.send{value: fee.nativeFee}(sendParam, fee, sender);
        vm.stopBroadcast();

        console.log("Sender TEL v3 balance after: %d", token.balanceOf(sender));
    }

    /// @dev No extra options: the bridges' enforced lzReceive gas applies.
    function _sendParam(uint32 dstEid, address recipient, uint256 amount) internal pure returns (SendParam memory) {
        return SendParam({
            dstEid: dstEid,
            to: bytes32(uint256(uint160(recipient))),
            amountLD: amount,
            minAmountLD: amount,
            extraOptions: bytes(""),
            composeMsg: bytes(""),
            oftCmd: bytes("")
        });
    }
}
