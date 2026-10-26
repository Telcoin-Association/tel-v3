// SPDX-License-Identifier: MIT
pragma solidity ^0.8.30;

import {Script} from "forge-std/Script.sol";
import {console} from "forge-std/console.sol";

/// @dev Minimal Safe v1.4.1 surface for contract-level (no Transaction Service) operation.
interface IGovSafe {
    function getTransactionHash(
        address to,
        uint256 value,
        bytes calldata data,
        uint8 operation,
        uint256 safeTxGas,
        uint256 baseGas,
        uint256 gasPrice,
        address gasToken,
        address refundReceiver,
        uint256 _nonce
    ) external view returns (bytes32);
    function approveHash(bytes32 hashToApprove) external;
    function approvedHashes(address owner, bytes32 hash) external view returns (uint256);
    function execTransaction(
        address to,
        uint256 value,
        bytes calldata data,
        uint8 operation,
        uint256 safeTxGas,
        uint256 baseGas,
        uint256 gasPrice,
        address gasToken,
        address payable refundReceiver,
        bytes memory signatures
    ) external payable returns (bool success);
    function getOwners() external view returns (address[] memory);
    function getThreshold() external view returns (uint256);
    function nonce() external view returns (uint256);
}

/// @title GovSafeLocalBase
/// @notice Contract-level Safe flow for chains with no Safe Transaction Service (Adiri / Telcoin
///         Network). Signers approve the safeTxHash on-chain via approveHash — a tiny transaction
///         any hardware wallet signs without payload-size issues — and once the threshold is met,
///         anyone executes with synthetic approved-hash signatures (r=owner, s=0, v=1).
///
/// @dev    Child contracts define the transaction via _txn(). Three entrypoints, selected with
///         `--sig`:
///
///         1. Inspect — compute the hash, show what it commits to, list current approvals:
///            forge script <child> --sig "show()" --rpc-url $ADIRI_RPC_URL
///
///         2. Approve (each signer; hardware wallet signs a 36-byte-calldata txn):
///            forge script <child> --sig "approve()" --rpc-url $ADIRI_RPC_URL \
///              --trezor --mnemonic-derivation-paths "m/44'/60'/0'/0/0" --broadcast
///            Signers WITHOUT this repo can equivalently run:
///              cast send <safe> "approveHash(bytes32)" <hash> --trezor --rpc-url <rpc>
///
///         3. Execute (anyone with gas, once approvals >= threshold):
///            forge script <child> --sig "execute()" --rpc-url $ADIRI_RPC_URL \
///              --trezor --mnemonic-derivation-paths "m/44'/60'/0'/0/0" --broadcast
///
///         The hash is always recomputed locally from the batch this script builds — a signer
///         never approves a hash they received from someone else without reproducing it here.
abstract contract GovSafeLocalBase is Script {
    address constant GOV_SAFE = 0x00000000000000000000000000000000000007A0;
    address constant CREATEX = 0xba5Ed099633D3B313e4D5F7bdc1305d3c28ba5Ed;
    /// @dev Deployed by the gov Safe at nonce 1 via 1_DeployMultiSendCallOnly (CREATE3, not the
    ///      canonical 0x40A2… address — Adiri genesis lacks the canonical deployment).
    address constant MULTISEND_CALL_ONLY = 0xbcA57D0181Fe869dde1Ac170ca4090459861997d;

    IGovSafe constant SAFE = IGovSafe(GOV_SAFE);
    uint8 constant OP_CALL = 0;
    uint8 constant OP_DELEGATECALL = 1;

    /// @dev Child defines the Safe transaction: target, value, calldata, operation, description.
    ///      For batches, use _packMultiSend and return (MULTISEND_CALL_ONLY, 0, data, OP_DELEGATECALL, desc).
    function _txn()
        internal
        view
        virtual
        returns (address to, uint256 value, bytes memory data, uint8 operation, string memory desc);

    /// @dev Optional post-execution assertion (e.g. deployed code exists). Default: no-op.
    function _verify() internal view virtual {}

    /// @dev Packs value-0 CALL sub-transactions into multiSend(bytes) calldata
    ///      (MultiSendCallOnly encoding: operation(1) target(20) value(32) dataLength(32) data).
    function _packMultiSend(address[] memory targets, bytes[] memory datas) internal pure returns (bytes memory) {
        require(targets.length == datas.length, "targets/datas length mismatch");
        bytes memory packed;
        for (uint256 i; i < targets.length; ++i) {
            packed = abi.encodePacked(packed, uint8(0), targets[i], uint256(0), datas[i].length, datas[i]);
        }
        return abi.encodeWithSignature("multiSend(bytes)", packed);
    }

    function _hash()
        internal
        view
        returns (bytes32 h, address to, uint256 value, bytes memory data, uint8 operation)
    {
        string memory desc;
        (to, value, data, operation, desc) = _txn();
        h = SAFE.getTransactionHash(to, value, data, operation, 0, 0, 0, address(0), address(0), SAFE.nonce());
    }

    function _printStatus(bytes32 h) internal view returns (uint256 count) {
        address[] memory owners = SAFE.getOwners();
        for (uint256 i; i < owners.length; ++i) {
            if (SAFE.approvedHashes(owners[i], h) == 1) {
                console.log("  approved by: %s", owners[i]);
                ++count;
            }
        }
        console.log("  approvals: %d / %d required", count, SAFE.getThreshold());
    }

    function show() public view virtual {
        (bytes32 h, address to, uint256 value, bytes memory data, uint8 operation) = _hash();
        (,,,, string memory desc) = _txn();
        console.log("=== %s ===", desc);
        console.log("  safe:       %s (nonce %d)", GOV_SAFE, SAFE.nonce());
        console.log("  to:         %s", to);
        console.log("  value:      %d | operation: %s", value, operation == OP_DELEGATECALL ? "DelegateCall (MultiSend)" : "Call");
        console.log("  data:       %d bytes, selector %s", data.length, vm.toString(abi.encodePacked(bytes4(data))));
        console.log("  safeTxHash: %s", vm.toString(h));
        _printStatus(h);
        console.log("");
        console.log("Signers without this repo can approve with:");
        console.log("  cast send %s \"approveHash(bytes32)\" %s --trezor --rpc-url <adiri-rpc>", GOV_SAFE, vm.toString(h));
    }

    /// @dev Emits the full SafeTx fields (machine-readable) for registering the proposal in the
    ///      team's Safe console (safe.telcoin.network) via POST /api/proposals.
    function printTxn() public view {
        (bytes32 h, address to, uint256 value, bytes memory data, uint8 operation) = _hash();
        console.log("TO=%s", to);
        console.log("VALUE=%d", value);
        console.log("OPERATION=%d", operation);
        console.log("NONCE=%d", SAFE.nonce());
        console.log("HASH=%s", vm.toString(h));
        console.log("DATA=%s", vm.toString(data));
    }

    function approve() public {
        (bytes32 h,,,,) = _hash();
        (,,,, string memory desc) = _txn();
        console.log("Approving %s", desc);
        console.log("  safeTxHash: %s", vm.toString(h));
        vm.startBroadcast();
        SAFE.approveHash(h);
        vm.stopBroadcast();
        console.log("  approveHash sent");
    }

    function execute() public {
        (bytes32 h, address to, uint256 value, bytes memory data, uint8 operation) = _hash();
        (,,,, string memory desc) = _txn();
        console.log("Executing %s", desc);
        console.log("  safeTxHash: %s", vm.toString(h));

        // Collect approvals; owners from getOwners are not address-sorted, and Safe's
        // checkNSignatures requires strictly ascending signer order.
        address[] memory owners = _sort(SAFE.getOwners());
        uint256 threshold = SAFE.getThreshold();
        bytes memory sigs;
        uint256 count;
        for (uint256 i; i < owners.length && count < threshold; ++i) {
            if (SAFE.approvedHashes(owners[i], h) == 1) {
                // Approved-hash signature: r = owner (padded), s = 0, v = 1
                sigs = abi.encodePacked(sigs, bytes32(uint256(uint160(owners[i]))), bytes32(0), uint8(1));
                ++count;
            }
        }
        require(count >= threshold, "Not enough approvals yet - run show() for status");

        vm.startBroadcast();
        bool ok = SAFE.execTransaction(to, value, data, operation, 0, 0, 0, address(0), payable(0), sigs);
        vm.stopBroadcast();
        require(ok, "execTransaction returned false");
        _verify();
        console.log("  executed");
    }

    function _sort(address[] memory arr) internal pure returns (address[] memory) {
        for (uint256 i; i < arr.length; ++i) {
            for (uint256 j = i + 1; j < arr.length; ++j) {
                if (uint160(arr[i]) > uint160(arr[j])) (arr[i], arr[j]) = (arr[j], arr[i]);
            }
        }
        return arr;
    }
}
