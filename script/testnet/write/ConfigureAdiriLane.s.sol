// SPDX-License-Identifier: MIT
pragma solidity ^0.8.30;

import {console} from "forge-std/console.sol";
import {Safe} from "@safe-utils/Safe.sol";
import {IOAppCore} from "@layerzerolabs/oapp-evm/contracts/oapp/interfaces/IOAppCore.sol";
import {BaseConfigureDVNs} from "../../base/BaseConfigureDVNs.s.sol";
import "../utils/Constants.sol";

/// @title ConfigureAdiriLane (Ethereum Sepolia side)
/// @notice Wires the Ethereum Sepolia TelcoinBridge to the Adiri NativeBridge: setPeer, send +
///         receive library/ULN/executor config and enforced lzReceive gas for the Adiri lane.
///         One MultiSend proposed to the deployer Safe (0x6012...eB03) via the Safe Transaction
///         Service — the normal testnet flow.
///
/// @dev    Sepolia side ONLY. The Adiri side has no Safe Transaction Service and is handled by
///         script/utils/adiri/2_DeployNativeBridge.s.sol (local approve/execute flow). Adiri therefore
///         cannot be added to 2_ConfigureDVNs.s.sol, which proposes on every chain it lists.
///
///         Base Sepolia is intentionally absent: LayerZero has no Adiri <-> Base Sepolia pathway
///         (no default libraries, DVN does not service the lane).
///
///         Confirmations must mirror the Adiri-side batch: Adiri demands 2 Sepolia
///         confirmations on receive and attests its own sends after 1 block.
///
///         Safe to propose before the NativeBridge exists — nothing here reads Adiri state. The
///         lane only carries messages once the NativeBridge is deployed and peered back.
///
/// ## How to Run
///
/// Simulation:
/// ```
/// forge script script/testnet/write/ConfigureAdiriLane.s.sol --rpc-url $ETH_SEPOLIA_RPC_URL --ffi -vvvv
/// ```
///
/// Broadcast (proposes to Safe TX Service):
/// ```
/// forge script script/testnet/write/ConfigureAdiriLane.s.sol --rpc-url $ETH_SEPOLIA_RPC_URL --broadcast --ffi -vvvv
/// ```
contract ConfigureAdiriLane is BaseConfigureDVNs {
    using Safe for *;

    /// @dev Shared bridge address: NativeBridge on Adiri is deployed from the same Safe + salt as
    ///      the TelcoinBridges. See script/utils/adiri/2_DeployNativeBridge.s.sol.
    address constant ADIRI_NATIVE_BRIDGE = 0x6A7E6616653e84eee0c70257eC2E3d79A4476a7e;

    uint256 constant SEPOLIA = 0;
    uint256 constant ADIRI = 1;

    function setUp() public {
        _initializeSafeMultiSig();

        _maxMessageSize = 10000;

        ChainConfig memory sepolia;
        sepolia.chainName = "eth-sepolia";
        sepolia.rpcUrl = vm.envString("ETH_SEPOLIA_RPC_URL");
        sepolia.evmChainId = ETH_SEPOLIA_CHAIN_ID;
        sepolia.eid = ETH_SEPOLIA_LZ_CHAIN_ID_V2;
        sepolia.endpoint = ETH_SEPOLIA_LZ_ENDPOINT_V2;
        sepolia.requiredDVNs = _singleDVN(ETH_SEPOLIA_LZ_DVN);
        sepolia.sendLib = ETH_SEPOLIA_LZ_SEND_ULN_302;
        sepolia.receiveLib = ETH_SEPOLIA_LZ_RECEIVE_ULN_302;
        sepolia.executor = ETH_SEPOLIA_LZ_EXECUTOR;
        sepolia.confirmations = 2; // Adiri's default receive config demands 2 Sepolia blocks
        sepolia.minDstGas = 100_000;
        allChains.push(sepolia);

        // Only eid / confirmations / minDstGas are consumed (as the remote end of the lane).
        ChainConfig memory adiri;
        adiri.chainName = "adiri";
        adiri.evmChainId = ADIRI_CHAIN_ID;
        adiri.eid = ADIRI_LZ_CHAIN_ID_V2;
        adiri.endpoint = ADIRI_LZ_ENDPOINT_V2;
        adiri.requiredDVNs = _singleDVN(ADIRI_LZ_DVN);
        adiri.sendLib = ADIRI_LZ_SEND_ULN_302;
        adiri.receiveLib = ADIRI_LZ_RECEIVE_ULN_302;
        adiri.executor = ADIRI_LZ_EXECUTOR;
        adiri.mainChain = true;
        adiri.confirmations = 1; // Adiri's default send config attests after 1 block
        adiri.minDstGas = 100_000; // lzReceive gas enforced for deliveries ON Adiri
        allChains.push(adiri);
    }

    function run() public override {
        ChainConfig memory sepolia = allChains[SEPOLIA];
        ChainConfig memory adiri = allChains[ADIRI];

        vm.createSelectFork(sepolia.rpcUrl);
        require(block.chainid == sepolia.evmChainId, "Not connected to Ethereum Sepolia");
        currentNonce = safe.getNonce() + vm.envOr("SAFE_NONCE_OFFSET", uint256(0));

        address bridge = _loadDeploymentAddress(sepolia.chainName, "TelcoinBridge");
        require(bridge != address(0), "TelcoinBridge not deployed on eth-sepolia");

        console.log("=== Configure Adiri lane on eth-sepolia (bridge: %s) ===", bridge);

        bytes32 peer = bytes32(uint256(uint160(ADIRI_NATIVE_BRIDGE)));
        if (IOAppCore(bridge).peers(adiri.eid) != peer) {
            console.log("  setPeer(%d, %s)", adiri.eid, ADIRI_NATIVE_BRIDGE);
            _addToBatch(bridge, abi.encodeCall(IOAppCore.setPeer, (adiri.eid, peer)));
        }

        console.log("  Pathway: eth-sepolia -> adiri");
        _collectSendConfig(sepolia, adiri, bridge);

        console.log("  Pathway: adiri -> eth-sepolia (receive)");
        _collectReceiveConfig(adiri, sepolia, bridge);

        _collectEnforcedOptions(SEPOLIA, allChains.length, bridge);

        _flushBatch("Configure Adiri lane on eth-sepolia (peer + DVN + enforced options)");
    }

    function _singleDVN(address dvn) internal pure returns (address[] memory dvns) {
        dvns = new address[](1);
        dvns[0] = dvn;
    }
}
