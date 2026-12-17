// SPDX-License-Identifier: MIT
pragma solidity ^0.8.30;

import {console} from "forge-std/console.sol";
import {MultiSendCallOnly} from "safe-smart-account/libraries/MultiSendCallOnly.sol";
import {SaltMath} from "forge-deploy-utils/libraries/SaltMath.sol";
import {ICreateX} from "forge-deploy-utils/interfaces/ICreateX.sol";
import {SafeLocalBase} from "../SafeLocal.s.sol";

/// @title DeployMultiSendCallOnly (Adiri)
/// @notice Deploys MultiSendCallOnly on Adiri via CreateX from the genesis governance Safe
///         (0x…07a0). Adiri's genesis lacks the canonical MultiSendCallOnly, and every batched
///         Safe operation in the deployment pipeline needs one. This is a single call, so it
///         needs no MultiSend itself — the bootstrap transaction for the local-Safe flow.
///
/// @dev    HISTORICAL: executed 2026-08-28 at gov Safe nonce 1 (-> 0xbcA5...997d), before Adiri
///         gained the canonical Safe v1.4.1 set. Kept as the record of that transaction; new
///         batches use the canonical MultiSendCallOnly and the 0x6012 deployer Safe.
///
///         See SafeLocalBase for the show() / approve() / execute() flow.
///         The deployed address derives from the governance Safe + salt via CREATE3; it will NOT
///         be the canonical 0x40A2aCC… address. Downstream tooling on chain 2017 must reference
///         the address printed by show()/execute().
contract DeployMultiSendCallOnly is SafeLocalBase {
    address constant GOV_SAFE = 0x00000000000000000000000000000000000007A0;

    function _safe() internal pure override returns (address) {
        return GOV_SAFE;
    }

    bytes32 constant RAW_SALT = keccak256("ADIRI_MULTISEND_CALL_ONLY_V0");

    function _guardedSalt() internal pure returns (bytes32) {
        return SaltMath.guardSalt(GOV_SAFE, RAW_SALT);
    }

    function expectedAddress() public view returns (address) {
        bytes32 transformedSalt = SaltMath.getCreateXGuardedSalt(_guardedSalt(), GOV_SAFE);
        return ICreateX(CREATEX).computeCreate3Address(transformedSalt, CREATEX);
    }

    function _txn() internal view override returns (address, uint256, bytes memory, uint8, string memory) {
        bytes memory data =
            abi.encodeCall(ICreateX.deployCreate3, (_guardedSalt(), type(MultiSendCallOnly).creationCode));
        return (CREATEX, 0, data, OP_CALL, "Deploy MultiSendCallOnly on Adiri (gov Safe -> CreateX CREATE3)");
    }

    function _verify() internal view override {
        address expected = expectedAddress();
        require(expected.code.length > 0, "No code at expected MultiSendCallOnly address after execution");
        console.log("  MultiSendCallOnly deployed at: %s", expected);
    }

    function show() public view override {
        super.show();
        console.log("");
        console.log("Expected MultiSendCallOnly address: %s", expectedAddress());
        console.log("Already deployed: %s", expectedAddress().code.length > 0 ? "YES" : "no");
    }
}
