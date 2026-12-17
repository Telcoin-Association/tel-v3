// SPDX-License-Identifier: MIT
pragma solidity ^0.8.30;

import {console} from "forge-std/console.sol";
import {NativeBridge} from "../../../src/NativeBridge.sol";
import {SafeLocalBase} from "../../utils/SafeLocal.s.sol";
import "../utils/Constants.sol";
import "../utils/Roles.sol";

/// @title UnpauseNativeBridge (Telcoin Network mainnet)
/// @notice Unpauses the NativeBridge on Telcoin Network from the unpauser Safe 0xf070...4f07.
///         Unpausing resumes outbound sends and lets queued inbound messages be delivered.
///
/// @dev    Resuming during an active incident reopens the risk, so this is deliberately slower
///         than pausing: the unpauser Safe is 2 of 7. Only unpause once the cause of the pause is
///         understood and resolved.
///
///         Telcoin Network has no Safe Transaction Service, so the two owners act on-chain. Two
///         transactions in total (each owner needs a little TEL on Telcoin Network for gas):
///
///         1. First owner approves the hash:
///         ```
///         forge script script/mainnet/telcoin-network/UnpauseNativeBridge.s.sol --sig "approve()" \
///           --rpc-url $TELCOIN_NETWORK_RPC_URL --trezor --mnemonic-derivation-paths "m/44'/60'/0'/0/2" \
///           --sender <first owner address> --broadcast
///         ```
///            Without the repo: run `--sig "show()"` on another machine to get the safeTxHash, then
///            `cast send 0xf0700ccbf77F05CB1bDB6b9EdbEc6B0d33214f07 "approveHash(bytes32)" <hash> ...`.
///
///         2. Second owner executes (the executing owner counts as the second approval):
///         ```
///         forge script script/mainnet/telcoin-network/UnpauseNativeBridge.s.sol --sig "execute()" \
///           --rpc-url $TELCOIN_NETWORK_RPC_URL --trezor --mnemonic-derivation-paths "m/44'/60'/0'/0/2" \
///           --sender <second owner address> --broadcast
///         ```
///            `--sender` MUST be the owner address the hardware wallet derives. A non-owner can
///            execute instead, but only after TWO owners have run approve().
///
///         Status at any time: `--sig "show()"`. Fork dry run: `--sig "simulate()"` (pauses the
///         bridge on the fork first if it is not paused, so it can be rehearsed at any time).
///
///         The safeTxHash depends on the unpauser Safe's nonce, so it changes after every
///         transaction that Safe executes - always take it from show(), never from an old note.
contract UnpauseNativeBridge is SafeLocalBase {
    address payable constant BRIDGE = payable(0x6A7E6616653e84eee0c70257eC2E3d79A4476a7e);
    bytes32 constant UNPAUSER_ROLE = keccak256("UNPAUSER_ROLE");

    function _safe() internal pure override returns (address) {
        return UNPAUSER;
    }

    function _txn() internal view override returns (address, uint256, bytes memory, uint8, string memory) {
        require(block.chainid == TELCOIN_NETWORK_CHAIN_ID, "Not connected to Telcoin Network");
        NativeBridge bridge = NativeBridge(BRIDGE);
        require(BRIDGE.code.length > 0, "NativeBridge not deployed");
        require(bridge.hasRole(UNPAUSER_ROLE, UNPAUSER), "Unpauser Safe does not hold UNPAUSER_ROLE");
        require(bridge.paused(), "NativeBridge is NOT paused - nothing to unpause");

        return (BRIDGE, 0, abi.encodeCall(NativeBridge.unpause, ()), OP_CALL, "Unpause NativeBridge on Telcoin Network");
    }

    function _verify() internal view override {
        require(!NativeBridge(BRIDGE).paused(), "NativeBridge is STILL paused after execution");
        console.log("  NativeBridge %s is UNPAUSED (sends and deliveries resumed on Telcoin Network)", BRIDGE);
    }

    /// @dev Fork dry run. Pauses the bridge on the fork first (as the pauser Safe) when it is not
    ///      paused, so the unpause can be rehearsed while the live bridge is running.
    function simulate() public override {
        if (!NativeBridge(BRIDGE).paused()) {
            vm.prank(PAUSER);
            NativeBridge(BRIDGE).pause();
            console.log("  [fork only] paused the bridge to rehearse the unpause");
        }
        super.simulate();
    }
}
