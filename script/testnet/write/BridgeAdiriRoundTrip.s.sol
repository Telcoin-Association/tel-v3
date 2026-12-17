// SPDX-License-Identifier: MIT
pragma solidity ^0.8.30;

import {Script, console} from "forge-std/Script.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SendParam} from "@layerzerolabs/oft-evm/contracts/interfaces/IOFT.sol";
import {MessagingFee} from "@layerzerolabs/oapp-evm/contracts/oapp/OApp.sol";
import {NativeBridge} from "../../../src/NativeBridge.sol";
import {TelcoinBridge} from "../../../src/TelcoinBridge.sol";
import "../utils/Constants.sol";

/// @title BridgeAdiriRoundTrip
/// @notice Round-trip test for the Adiri <-> Ethereum Sepolia lane, sent from a plain EOA
///         (the broadcaster), which is also the recipient on the other side.
///
///         Leg 1 - lock native TEL on Adiri, mint TEL v3 on Ethereum Sepolia:
///         ```
///         forge script script/testnet/write/BridgeAdiriRoundTrip.s.sol --sig "adiriToSepolia()" \
///           --rpc-url $ADIRI_RPC_URL --trezor --mnemonic-derivation-paths "m/44'/60'/0'/0/0" \
///           --sender <eoa> --broadcast
///         ```
///
///         Leg 2 - burn TEL v3 on Ethereum Sepolia, release native TEL on Adiri (run after leg 1
///         has been delivered; the sender needs Sepolia ETH for gas + the LayerZero fee):
///         ```
///         forge script script/testnet/write/BridgeAdiriRoundTrip.s.sol --sig "sepoliaToAdiri()" \
///           --rpc-url $ETH_SEPOLIA_RPC_URL --trezor --mnemonic-derivation-paths "m/44'/60'/0'/0/0" \
///           --sender <eoa> --broadcast
///         ```
///
/// @dev    Omit --broadcast (keep --sender) to simulate. Track delivery at
///         https://testnet.layerzeroscan.com/tx/<source tx hash>.
contract BridgeAdiriRoundTrip is Script {
    /// @dev Shared bridge address: NativeBridge on Adiri, TelcoinBridge on Ethereum Sepolia.
    address payable constant BRIDGE = payable(0x6A7E6616653e84eee0c70257eC2E3d79A4476a7e);
    address constant TELCOIN_V3 = 0x7E13B43065380aCdeC1c2d138c579cbBbafA0731;

    uint256 constant AMOUNT = 100 ether; // 100 TEL

    /// @dev Native TEL (Adiri) -> TEL v3 (Ethereum Sepolia). msg.value = amount + LayerZero fee.
    function adiriToSepolia() external {
        require(block.chainid == ADIRI_CHAIN_ID, "Not connected to Adiri");
        NativeBridge bridge = NativeBridge(BRIDGE);
        address sender = msg.sender;

        SendParam memory sendParam = _sendParam(ETH_SEPOLIA_LZ_CHAIN_ID_V2, sender);
        MessagingFee memory fee = bridge.quoteSend(sendParam, false);

        console.log("=== Adiri -> Ethereum Sepolia ===");
        console.log("Sender / recipient: %s", sender);
        console.log("Amount (wei):       %d", AMOUNT);
        console.log("LayerZero fee (wei): %d", fee.nativeFee);
        console.log("Sender TEL balance: %d", sender.balance);
        console.log("Bridge reserve before: %d", BRIDGE.balance);
        require(sender.balance > AMOUNT + fee.nativeFee, "Insufficient native TEL");

        vm.startBroadcast();
        bridge.send{value: AMOUNT + fee.nativeFee}(sendParam, fee, sender);
        vm.stopBroadcast();

        console.log("Bridge reserve after:  %d", BRIDGE.balance);
    }

    /// @dev TEL v3 (Ethereum Sepolia) -> native TEL (Adiri). Burn goes through the MintBurnWrapper.
    function sepoliaToAdiri() external {
        require(block.chainid == ETH_SEPOLIA_CHAIN_ID, "Not connected to Ethereum Sepolia");
        TelcoinBridge bridge = TelcoinBridge(BRIDGE);
        IERC20 token = IERC20(TELCOIN_V3);
        address sender = msg.sender;
        address wrapper = address(bridge.minterBurner());

        SendParam memory sendParam = _sendParam(ADIRI_LZ_CHAIN_ID_V2, sender);
        MessagingFee memory fee = bridge.quoteSend(sendParam, false);

        console.log("=== Ethereum Sepolia -> Adiri ===");
        console.log("Sender / recipient: %s", sender);
        console.log("Amount (wei):       %d", AMOUNT);
        console.log("LayerZero fee (wei): %d", fee.nativeFee);
        console.log("Sender TEL v3 balance: %d", token.balanceOf(sender));
        require(token.balanceOf(sender) >= AMOUNT, "Insufficient TEL v3");
        require(sender.balance > fee.nativeFee, "Insufficient Sepolia ETH for the LayerZero fee");

        vm.startBroadcast();
        if (token.allowance(sender, wrapper) < AMOUNT) token.approve(wrapper, AMOUNT);
        bridge.send{value: fee.nativeFee}(sendParam, fee, sender);
        vm.stopBroadcast();

        console.log("Sender TEL v3 balance after: %d", token.balanceOf(sender));
    }

    /// @dev No extra options: the bridges' enforced lzReceive gas applies.
    function _sendParam(uint32 dstEid, address recipient) internal pure returns (SendParam memory) {
        return SendParam({
            dstEid: dstEid,
            to: bytes32(uint256(uint160(recipient))),
            amountLD: AMOUNT,
            minAmountLD: AMOUNT,
            extraOptions: bytes(""),
            composeMsg: bytes(""),
            oftCmd: bytes("")
        });
    }
}
