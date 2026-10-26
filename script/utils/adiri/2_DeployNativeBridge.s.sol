// SPDX-License-Identifier: MIT
pragma solidity ^0.8.30;

import {console} from "forge-std/console.sol";
import {IAccessControl} from "@openzeppelin/contracts/access/IAccessControl.sol";
import {IOAppCore} from "@layerzerolabs/oapp-evm/contracts/oapp/interfaces/IOAppCore.sol";
import {SaltMath} from "forge-deploy-utils/libraries/SaltMath.sol";
import {ICreateX} from "forge-deploy-utils/interfaces/ICreateX.sol";
import {NativeBridge} from "../../../src/NativeBridge.sol";
import {GovSafeLocalBase} from "./GovSafeLocal.s.sol";
import "../../testnet/utils/Constants.sol";
import "../Salts.sol";

/// @title DeployNativeBridge (Adiri)
/// @notice Deploys NativeBridge (LayerZero NativeOFTAdapter — TEL is Adiri's native gas token)
///         from the genesis governance Safe via CreateX CREATE3, grants pause roles, and peers
///         it with the Sepolia TelcoinBridges. Single MultiSend batch, one gov Safe nonce.
///
/// @dev    ADDRESS DIVERGENCE (accepted 2026-08-27): the CREATE3 address derives from the gov
///         Safe (0x…07A0), NOT the canonical deployer Safe 0x6012…eB03 (unreplayable on Adiri
///         until the genesis hard-fork lands byte-exact canonical Safe contracts). The bridge
///         therefore does NOT land at the shared 0x6A7E…6a7e vanity address. Once the hard-fork
///         ships and 0x6012… is replayed, redeploying at the canonical address is this same
///         batch executed from that Safe.
///
///         Owner/delegate = the gov Safe. Pauser/unpauser = the same dedicated addresses as
///         the Sepolia deployments, for parity.
///
///         See GovSafeLocalBase for the show() / approve() / execute() flow.
contract DeployNativeBridge is GovSafeLocalBase {
    address constant PAUSER = 0xC4D09Da0825dBf89A2B755E20b35f39fF455B086;
    address constant UNPAUSER = 0xf0700ccbf77F05CB1bDB6b9EdbEc6B0d33214f07;
    address constant SEPOLIA_BRIDGE = 0x6A7E6616653e84eee0c70257eC2E3d79A4476a7e;

    bytes32 constant PAUSER_ROLE = keccak256("PAUSER_ROLE");
    bytes32 constant UNPAUSER_ROLE = keccak256("UNPAUSER_ROLE");

    function _guardedSalt() internal pure returns (bytes32) {
        return SaltMath.guardSalt(GOV_SAFE, NATIVE_BRIDGE_SALT);
    }

    function expectedAddress() public view returns (address) {
        bytes32 transformedSalt = SaltMath.getCreateXGuardedSalt(_guardedSalt(), GOV_SAFE);
        return ICreateX(CREATEX).computeCreate3Address(transformedSalt, CREATEX);
    }

    function _txn() internal view override returns (address, uint256, bytes memory, uint8, string memory) {
        address bridge = expectedAddress();
        bytes32 peer = bytes32(uint256(uint160(SEPOLIA_BRIDGE)));

        address[] memory targets = new address[](5);
        bytes[] memory datas = new bytes[](5);

        // 1. Deploy NativeBridge (owner/delegate = gov Safe)
        targets[0] = CREATEX;
        datas[0] = abi.encodeCall(
            ICreateX.deployCreate3,
            (_guardedSalt(), bytes.concat(type(NativeBridge).creationCode, abi.encode(ADIRI_LZ_ENDPOINT_V2, GOV_SAFE)))
        );

        // 2-3. Pause roles (same dedicated pauser/unpauser as the Sepolia deployments)
        targets[1] = bridge;
        datas[1] = abi.encodeCall(IAccessControl.grantRole, (PAUSER_ROLE, PAUSER));
        targets[2] = bridge;
        datas[2] = abi.encodeCall(IAccessControl.grantRole, (UNPAUSER_ROLE, UNPAUSER));

        // 4-5. Peer both Sepolia TelcoinBridges (shared vanity address, per-chain EIDs)
        targets[3] = bridge;
        datas[3] = abi.encodeCall(IOAppCore.setPeer, (ETH_SEPOLIA_LZ_CHAIN_ID_V2, peer));
        targets[4] = bridge;
        datas[4] = abi.encodeCall(IOAppCore.setPeer, (BASE_SEPOLIA_LZ_CHAIN_ID_V2, peer));

        return (
            MULTISEND_CALL_ONLY,
            0,
            _packMultiSend(targets, datas),
            OP_DELEGATECALL,
            "Deploy NativeBridge on Adiri + pause roles + Sepolia peers (gov Safe MultiSend)"
        );
    }

    function _verify() internal view override {
        address bridge = expectedAddress();
        require(bridge.code.length > 0, "No code at expected NativeBridge address after execution");
        console.log("  NativeBridge deployed at: %s", bridge);
    }

    function show() public view override {
        super.show();
        console.log("");
        console.log("Expected NativeBridge address: %s", expectedAddress());
        console.log("  (diverges from canonical 0x6A7E...6a7e - deployed from gov Safe, see natspec)");
        console.log("Already deployed: %s", expectedAddress().code.length > 0 ? "YES" : "no");
        console.log("Batch: deploy -> grant PAUSER (0xC4D0..B086) -> grant UNPAUSER (0xf070..4f07)");
        console.log("       -> setPeer(eth-sepolia %d) -> setPeer(base-sepolia %d)", ETH_SEPOLIA_LZ_CHAIN_ID_V2, BASE_SEPOLIA_LZ_CHAIN_ID_V2);
    }
}
