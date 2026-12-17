// SPDX-License-Identifier: MIT
pragma solidity ^0.8.30;

import {Script} from "forge-std/Script.sol";
import {console} from "forge-std/console.sol";

/// @dev Minimal Safe v1.4.1 surface for contract-level (no Transaction Service) operation.
interface ISafeLocal {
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

/// @title SafeLocalBase
/// @notice Contract-level Safe flow for chains with no Safe Transaction Service (Adiri / Telcoin
///         Network). Signers approve the safeTxHash on-chain via approveHash - a tiny transaction
///         any hardware wallet signs without payload-size issues - and once the threshold is met,
///         anyone executes with synthetic approved-hash signatures (r=owner, s=0, v=1).
///
/// @dev    Child contracts name the Safe via _safe() and define the transaction via _txn().
///         Entrypoints, selected with `--sig`:
///
///         0. Dry run - prank the first `threshold` owners, execute on a fork, run _verify():
///            forge script <child> --sig "simulate()" --rpc-url <rpc>
///
///         1. Inspect - compute the hash, show what it commits to, list current approvals:
///            forge script <child> --sig "show()" --rpc-url <rpc>
///
///         2. Approve (each signer; hardware wallet signs a 36-byte-calldata txn, needs gas):
///            forge script <child> --sig "approve()" --rpc-url <rpc> \
///              --trezor --mnemonic-derivation-paths "m/44'/60'/0'/0/2" --broadcast
///            Signers WITHOUT this repo can equivalently run:
///              cast send <safe> "approveHash(bytes32)" <hash> --trezor --rpc-url <rpc>
///
///         3. Execute (anyone with gas, once approvals >= threshold; if the sender is itself an
///            owner it counts as one approval, so a threshold-1 Safe needs no approve() step):
///            forge script <child> --sig "execute()" --rpc-url <rpc> \
///              --trezor --mnemonic-derivation-paths "m/44'/60'/0'/0/0" --broadcast
///
///         The hash is always recomputed locally from the batch this script builds - a signer
///         never approves a hash they received from someone else without reproducing it here.
abstract contract SafeLocalBase is Script {
    address constant CREATEX = 0xba5Ed099633D3B313e4D5F7bdc1305d3c28ba5Ed;
    /// @dev Canonical Safe v1.4.1 MultiSendCallOnly (present on Adiri and Telcoin Network).
    address constant MULTISEND_CALL_ONLY_V141 = 0x9641d764fc13c8B624c04430C7356C1C7C8102e2;

    uint8 constant OP_CALL = 0;
    uint8 constant OP_DELEGATECALL = 1;

    /// @dev The Safe this script operates.
    function _safe() internal view virtual returns (address);

    /// @dev MultiSendCallOnly used for batches. Override on chains without the canonical one.
    function _multiSendCallOnly() internal view virtual returns (address) {
        return MULTISEND_CALL_ONLY_V141;
    }

    /// @dev Child defines the Safe transaction: target, value, calldata, operation, description.
    ///      For batches, use _packMultiSend and return (_multiSendCallOnly(), 0, data, OP_DELEGATECALL, desc).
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
        h = ISafeLocal(_safe()).getTransactionHash(to, value, data, operation, 0, 0, 0, address(0), address(0), ISafeLocal(_safe()).nonce());
    }

    function _printStatus(bytes32 h) internal view returns (uint256 count) {
        address[] memory owners = ISafeLocal(_safe()).getOwners();
        for (uint256 i; i < owners.length; ++i) {
            if (ISafeLocal(_safe()).approvedHashes(owners[i], h) == 1) {
                console.log("  approved by: %s", owners[i]);
                ++count;
            }
        }
        console.log("  approvals: %d / %d required", count, ISafeLocal(_safe()).getThreshold());
    }

    function show() public view virtual {
        (bytes32 h, address to, uint256 value, bytes memory data, uint8 operation) = _hash();
        (,,,, string memory desc) = _txn();
        console.log("=== %s ===", desc);
        console.log("  safe:       %s (nonce %d)", _safe(), ISafeLocal(_safe()).nonce());
        console.log("  to:         %s", to);
        console.log("  value:      %d | operation: %s", value, operation == OP_DELEGATECALL ? "DelegateCall (MultiSend)" : "Call");
        console.log("  data:       %d bytes, selector %s", data.length, vm.toString(abi.encodePacked(bytes4(data))));
        console.log("  safeTxHash: %s", vm.toString(h));
        _printStatus(h);
        console.log("");
        console.log("Signers without this repo can approve with:");
        console.log("  cast send %s \"approveHash(bytes32)\" %s --trezor --rpc-url <rpc>", _safe(), vm.toString(h));
    }

    /// @dev Emits the full SafeTx fields (machine-readable) for registering the proposal in the
    ///      team's Safe console (safe.telcoin.network) via POST /api/proposals.
    function printTxn() public view {
        (bytes32 h, address to, uint256 value, bytes memory data, uint8 operation) = _hash();
        console.log("TO=%s", to);
        console.log("VALUE=%d", value);
        console.log("OPERATION=%d", operation);
        console.log("NONCE=%d", ISafeLocal(_safe()).nonce());
        console.log("HASH=%s", vm.toString(h));
        console.log("DATA=%s", vm.toString(data));
    }

    /// @dev Fork-only dry run: pranks the first `threshold` owners' approvals, executes, verifies.
    function simulate() public virtual {
        (bytes32 h, address to, uint256 value, bytes memory data, uint8 operation) = _hash();
        ISafeLocal safe_ = ISafeLocal(_safe());
        address[] memory owners = _sort(safe_.getOwners());
        uint256 threshold = safe_.getThreshold();
        bytes memory sigs;
        for (uint256 i; i < threshold; ++i) {
            vm.prank(owners[i]);
            safe_.approveHash(h);
            sigs = abi.encodePacked(sigs, bytes32(uint256(uint160(owners[i]))), bytes32(0), uint8(1));
        }
        uint256 gasBefore = gasleft();
        bool ok = safe_.execTransaction(to, value, data, operation, 0, 0, 0, address(0), payable(0), sigs);
        require(ok, "execTransaction returned false");
        console.log("  simulated execTransaction OK (~%d gas), safeTxHash %s", gasBefore - gasleft(), vm.toString(h));
        _verify();
    }

    function approve() public {
        (bytes32 h,,,,) = _hash();
        (,,,, string memory desc) = _txn();
        console.log("Approving %s", desc);
        console.log("  safeTxHash: %s", vm.toString(h));
        vm.startBroadcast();
        ISafeLocal(_safe()).approveHash(h);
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
        address[] memory owners = _sort(ISafeLocal(_safe()).getOwners());
        uint256 threshold = ISafeLocal(_safe()).getThreshold();
        bytes memory sigs;
        uint256 count;
        for (uint256 i; i < owners.length && count < threshold; ++i) {
            // Safe accepts an approved-hash signature from the owner that sends execTransaction
            // without a prior approveHash, so the executing owner counts as one approval. For a
            // threshold-1 Safe this makes execute() a single transaction.
            if (ISafeLocal(_safe()).approvedHashes(owners[i], h) == 1 || owners[i] == msg.sender) {
                // Approved-hash signature: r = owner (padded), s = 0, v = 1
                sigs = abi.encodePacked(sigs, bytes32(uint256(uint160(owners[i]))), bytes32(0), uint8(1));
                ++count;
            }
        }
        require(count >= threshold, "Not enough approvals yet - run show() for status");

        vm.startBroadcast();
        bool ok = ISafeLocal(_safe()).execTransaction(to, value, data, operation, 0, 0, 0, address(0), payable(0), sigs);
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
