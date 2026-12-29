// SPDX-License-Identifier: MIT
pragma solidity ^0.8.30;

import {console} from "forge-std/console.sol";
import {NativeBridge} from "../../../src/NativeBridge.sol";
import {SafeLocalBase} from "../../utils/SafeLocal.s.sol";
import "../utils/Constants.sol";
import "../utils/Roles.sol";

/// @title PauseNativeBridge (Telcoin Network mainnet) - EMERGENCY
/// @notice Pauses the NativeBridge on Telcoin Network from the pauser Safe 0xC4D0...B086.
///         Pausing halts BOTH outbound sends and inbound deliveries on this chain. Inbound
///         messages that arrive while paused are not lost: they can be delivered after unpause.
///
/// @dev    There is no automated pauser on Telcoin Network (Blockaid does not cover the chain),
///         so this is the manual stop. The pauser Safe is 1 of 7, so ANY ONE owner can pause in
///         a single transaction - no second signer, no approve step.
///
///         FASTEST PATH (one command, one hardware-wallet confirmation; the owner needs a little
///         TEL on Telcoin Network for gas):
///         ```
///         forge script script/mainnet/telcoin-network/PauseNativeBridge.s.sol --sig "execute()" \
///           --rpc-url $TELCOIN_NETWORK_RPC_URL --trezor --mnemonic-derivation-paths "m/44'/60'/0'/0/2" \
///           --sender <your owner address> --broadcast
///         ```
///         `--sender` MUST be the owner address the hardware wallet derives: the Safe accepts the
///         executing owner as the one required approval.
///
///         NO-REPO FALLBACK (same effect, plain cast; replace <OWNER> twice - the 40 hex chars
///         without 0x inside the signature - and use --ledger / --private-key as appropriate):
///         ```
///         cast send 0xC4D09Da0825dBf89A2B755E20b35f39fF455B086 \
///           "execTransaction(address,uint256,bytes,uint8,uint256,uint256,uint256,address,address,bytes)" \
///           0x6A7E6616653e84eee0c70257eC2E3d79A4476a7e 0 0x8456cb59 0 0 0 0 \
///           0x0000000000000000000000000000000000000000 0x0000000000000000000000000000000000000000 \
///           0x000000000000000000000000<OWNER>000000000000000000000000000000000000000000000000000000000000000001 \
///           --from 0x<OWNER> --rpc-url https://vxyyv5.telcoin.network/ --trezor
///         ```
///         That signature is "approved by the sender" (r = owner, s = 0, v = 1); it does not
///         depend on the Safe nonce, so the command never goes stale.
///
///         Dry run on a fork at any time: `--sig "simulate()"`. Status: `--sig "show()"`.
///
///         UNPAUSE is deliberately harder: UNPAUSER_ROLE is held by the 2-of-7 Safe
///         0xf070...4f07.
contract PauseNativeBridge is SafeLocalBase {
    address payable constant BRIDGE = payable(0x6A7E6616653e84eee0c70257eC2E3d79A4476a7e);
    bytes32 constant PAUSER_ROLE = keccak256("PAUSER_ROLE");

    function _safe() internal pure override returns (address) {
        return PAUSER;
    }

    function _txn() internal view override returns (address, uint256, bytes memory, uint8, string memory) {
        require(block.chainid == TELCOIN_NETWORK_CHAIN_ID, "Not connected to Telcoin Network");
        NativeBridge bridge = NativeBridge(BRIDGE);
        require(BRIDGE.code.length > 0, "NativeBridge not deployed");
        require(bridge.hasRole(PAUSER_ROLE, PAUSER), "Pauser Safe does not hold PAUSER_ROLE");
        require(!bridge.paused(), "NativeBridge is ALREADY paused - nothing to do");

        return (BRIDGE, 0, abi.encodeCall(NativeBridge.pause, ()), OP_CALL, "EMERGENCY: pause NativeBridge on Telcoin Network");
    }

    function _verify() internal view override {
        require(NativeBridge(BRIDGE).paused(), "NativeBridge is NOT paused after execution");
        console.log("  NativeBridge %s is PAUSED (sends and deliveries halted on Telcoin Network)", BRIDGE);
    }
}
