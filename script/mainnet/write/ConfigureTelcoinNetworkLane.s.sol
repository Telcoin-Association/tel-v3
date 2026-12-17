// SPDX-License-Identifier: MIT
pragma solidity ^0.8.30;

import {console} from "forge-std/console.sol";
import {Safe} from "@safe-utils/Safe.sol";
import {IOAppCore} from "@layerzerolabs/oapp-evm/contracts/oapp/interfaces/IOAppCore.sol";
import {SendParam, IOFT} from "@layerzerolabs/oft-evm/contracts/interfaces/IOFT.sol";
import {MessagingFee} from "@layerzerolabs/oapp-evm/contracts/oapp/OApp.sol";
import {BaseConfigureDVNs} from "../../base/BaseConfigureDVNs.s.sol";
import "../utils/Constants.sol";

/// @title ConfigureTelcoinNetworkLane (satellite side)
/// @notice Wires the Ethereum, Base and Polygon TelcoinBridges to the Telcoin Network
///         NativeBridge: setPeer, send + receive library/ULN/executor config and enforced
///         lzReceive gas for the Telcoin Network lane. One MultiSend per satellite, proposed to
///         the deployer Safe (0x6012...eB03) via the Safe Transaction Service.
///
/// @dev    Satellite side ONLY. Telcoin Network has no Safe Transaction Service; its side is
///         script/mainnet/telcoin-network/1_DeployNativeBridge.s.sol (local approve/execute
///         flow), which is why Telcoin Network is not simply added to 2_ConfigureDVNs.s.sol.
///
///         ORDERING: executing these batches is what opens the lane - once a satellite peers the
///         NativeBridge, transfers INTO Telcoin Network become possible. Execute only after the
///         NativeBridge is deployed, verified and its native TEL reserve is funded.
///
///         The DVN providers and confirmations here MUST match 1_DeployNativeBridge.s.sol.
///         DVN SET - DIRECTIONAL (decided 2026-12-17):
///           satellite -> Telcoin Network: required {LayerZero Labs, Canary, Nethermind
///             (Twinstake), Horizen}, 4 of 4. Set here as the satellite SEND config.
///           Telcoin Network -> satellite: required {LayerZero Labs, Nethermind (Twinstake),
///             Horizen}, 3 of 3. Set here as the satellite RECEIVE config. Canary is excluded
///             in this direction only: it verifies messages arriving on Telcoin Network but was
///             not attesting messages that originate there (an RPC issue on its side). Interim -
///             restore Canary here and in telcoin-network/2_UpdateOutboundDVNs.s.sol once fixed.
///         Deutsche Telekom and FCAT do not service Telcoin Network. The satellite <-> satellite
///         lanes keep the production mesh set in 2_ConfigureDVNs.s.sol; only the Telcoin Network
///         lane is touched here.
///
/// ## How to Run
///
/// Simulation:
/// ```
/// forge script script/mainnet/write/ConfigureTelcoinNetworkLane.s.sol --rpc-url $ETHEREUM_RPC_URL --ffi -vvvv
/// ```
///
/// Broadcast (proposes to Safe TX Service):
/// ```
/// forge script script/mainnet/write/ConfigureTelcoinNetworkLane.s.sol --rpc-url $ETHEREUM_RPC_URL --broadcast --ffi -vvvv
/// ```
contract ConfigureTelcoinNetworkLane is BaseConfigureDVNs {
    using Safe for *;

    /// @dev Shared bridge address: NativeBridge on Telcoin Network is deployed from the same
    ///      Safe + salt as the TelcoinBridges.
    address constant TELCOIN_NETWORK_NATIVE_BRIDGE = 0x6A7E6616653e84eee0c70257eC2E3d79A4476a7e;

    uint256 constant SATELLITE_COUNT = 3;
    uint256 constant TELCOIN_NETWORK = 3;

    /// @dev Per satellite (same index as allChains): DVNs required on RECEIVE for messages that
    ///      originate on Telcoin Network. The ChainConfig.requiredDVNs arrays are the SEND set.
    address[][] internal _fromTelcoinNetworkDVNs;

    function setUp() public {
        _initializeSafeMultiSig();

        _maxMessageSize = 10000;

        // Satellites: DVN arrays are the SEND set for the Telcoin Network lane (this script
        // configures no other lane); the receive set is _fromTelcoinNetworkDVNs. Confirmations / minDstGas match 2_ConfigureDVNs.s.sol.
        allChains.push(
            _satellite(
                "ethereum",
                vm.envString("ETHEREUM_RPC_URL"),
                ETH_MAINNET_CHAIN_ID,
                ETH_MAINNET_LZ_CHAIN_ID_V2,
                ETH_MAINNET_LZ_ENDPOINT_V2,
                _sorted(
                    ETH_MAINNET_DVN_LAYERZERO_LABS, ETH_MAINNET_DVN_CANARY, ETH_MAINNET_DVN_NETHERMIND, ETH_MAINNET_DVN_HORIZEN
                ),
                ETH_MAINNET_LZ_SEND_ULN_302,
                ETH_MAINNET_LZ_RECEIVE_ULN_302,
                ETH_MAINNET_LZ_EXECUTOR,
                15
            )
        );
        allChains.push(
            _satellite(
                "base",
                vm.envString("BASE_RPC_URL"),
                BASE_MAINNET_CHAIN_ID,
                BASE_MAINNET_LZ_CHAIN_ID_V2,
                BASE_MAINNET_LZ_ENDPOINT_V2,
                _sorted(
                    BASE_MAINNET_DVN_LAYERZERO_LABS, BASE_MAINNET_DVN_CANARY, BASE_MAINNET_DVN_NETHERMIND, BASE_MAINNET_DVN_HORIZEN
                ),
                BASE_MAINNET_LZ_SEND_ULN_302,
                BASE_MAINNET_LZ_RECEIVE_ULN_302,
                BASE_MAINNET_LZ_EXECUTOR,
                10
            )
        );
        allChains.push(
            _satellite(
                "polygon",
                vm.envString("POLYGON_RPC_URL"),
                POLYGON_MAINNET_CHAIN_ID,
                POLYGON_MAINNET_LZ_CHAIN_ID_V2,
                POLYGON_MAINNET_LZ_ENDPOINT_V2,
                _sorted(
                    POLYGON_MAINNET_DVN_LAYERZERO_LABS, POLYGON_MAINNET_DVN_CANARY, POLYGON_MAINNET_DVN_NETHERMIND, POLYGON_MAINNET_DVN_HORIZEN
                ),
                POLYGON_MAINNET_LZ_SEND_ULN_302,
                POLYGON_MAINNET_LZ_RECEIVE_ULN_302,
                POLYGON_MAINNET_LZ_EXECUTOR,
                120
            )
        );

        _fromTelcoinNetworkDVNs.push(
            _sorted(ETH_MAINNET_DVN_LAYERZERO_LABS, ETH_MAINNET_DVN_NETHERMIND, ETH_MAINNET_DVN_HORIZEN)
        );
        _fromTelcoinNetworkDVNs.push(
            _sorted(BASE_MAINNET_DVN_LAYERZERO_LABS, BASE_MAINNET_DVN_NETHERMIND, BASE_MAINNET_DVN_HORIZEN)
        );
        _fromTelcoinNetworkDVNs.push(
            _sorted(POLYGON_MAINNET_DVN_LAYERZERO_LABS, POLYGON_MAINNET_DVN_NETHERMIND, POLYGON_MAINNET_DVN_HORIZEN)
        );

        // Telcoin Network: only eid / confirmations / minDstGas are consumed here (as the
        // remote end of each lane).
        ChainConfig memory tn;
        tn.chainName = "telcoin-network";
        tn.evmChainId = TELCOIN_NETWORK_CHAIN_ID;
        tn.eid = TELCOIN_NETWORK_LZ_CHAIN_ID_V2;
        tn.endpoint = TELCOIN_NETWORK_LZ_ENDPOINT_V2;
        tn.mainChain = true;
        tn.confirmations = 5; // TN_SEND_CONFIRMATIONS in 1_DeployNativeBridge.s.sol
        tn.minDstGas = 100_000; // lzReceive gas enforced for deliveries ON Telcoin Network
        allChains.push(tn);
    }

    function run() public override {
        ChainConfig memory tn = allChains[TELCOIN_NETWORK];
        bytes32 peer = bytes32(uint256(uint160(TELCOIN_NETWORK_NATIVE_BRIDGE)));

        for (uint256 i; i < SATELLITE_COUNT; ++i) {
            ChainConfig memory chain = allChains[i];

            vm.createSelectFork(chain.rpcUrl);
            require(block.chainid == chain.evmChainId, string.concat("Chain ID mismatch on ", chain.chainName));
            currentNonce = safe.getNonce() + vm.envOr("SAFE_NONCE_OFFSET", uint256(0));

            address bridge = _loadDeploymentAddress(chain.chainName, "TelcoinBridge");
            require(bridge != address(0), string.concat("TelcoinBridge not deployed on ", chain.chainName));

            console.log("=== Configure Telcoin Network lane on %s (bridge: %s) ===", chain.chainName, bridge);

            if (IOAppCore(bridge).peers(tn.eid) != peer) {
                console.log("  setPeer(%d, %s)", tn.eid, TELCOIN_NETWORK_NATIVE_BRIDGE);
                _addToBatch(bridge, abi.encodeCall(IOAppCore.setPeer, (tn.eid, peer)));
            }

            console.log("  Pathway: %s -> telcoin-network", chain.chainName);
            _collectSendConfig(chain, tn, bridge);

            console.log("  Pathway: telcoin-network -> %s (receive)", chain.chainName);
            ChainConfig memory receiving = allChains[i];
            receiving.requiredDVNs = _fromTelcoinNetworkDVNs[i];
            _collectReceiveConfig(tn, receiving, bridge);

            // Satellite <-> satellite enforced options are already set and are skipped.
            _collectEnforcedOptions(i, allChains.length, bridge);

            _flushBatch(string.concat("Configure Telcoin Network lane on ", chain.chainName));

            // Simulation only (the batch has been applied to the fork): quoteSend walks the send
            // library, every required DVN and the executor, and reverts if any of them does not
            // service the lane.
            if (_isSimulation) {
                MessagingFee memory fee = IOFT(bridge).quoteSend(
                    SendParam(tn.eid, peer, 1 ether, 1 ether, bytes(""), bytes(""), bytes("")), false
                );
                console.log("  quoteSend -> telcoin-network: %d wei native fee", fee.nativeFee);
            }
            console.log("");
        }
    }

    function _satellite(
        string memory chainName,
        string memory rpcUrl,
        uint256 evmChainId,
        uint32 eid,
        address endpoint,
        address[] memory requiredDVNs,
        address sendLib,
        address receiveLib,
        address executor,
        uint64 confirmations
    ) internal pure returns (ChainConfig memory c) {
        c.chainName = chainName;
        c.rpcUrl = rpcUrl;
        c.evmChainId = evmChainId;
        c.eid = eid;
        c.endpoint = endpoint;
        c.requiredDVNs = requiredDVNs;
        c.sendLib = sendLib;
        c.receiveLib = receiveLib;
        c.executor = executor;
        c.confirmations = confirmations;
        c.minDstGas = 100_000;
    }

    /// @dev ULN302 requires DVN arrays sorted ascending by address.
    function _sorted(address a, address b, address c, address d) internal pure returns (address[] memory dvns) {
        dvns = new address[](4);
        (dvns[0], dvns[1], dvns[2], dvns[3]) = (a, b, c, d);
        _sort(dvns);
    }

    function _sorted(address a, address b, address c) internal pure returns (address[] memory dvns) {
        dvns = new address[](3);
        (dvns[0], dvns[1], dvns[2]) = (a, b, c);
        _sort(dvns);
    }

    function _sort(address[] memory dvns) internal pure {
        for (uint256 i; i < dvns.length; ++i) {
            for (uint256 j = i + 1; j < dvns.length; ++j) {
                if (uint160(dvns[i]) > uint160(dvns[j])) (dvns[i], dvns[j]) = (dvns[j], dvns[i]);
            }
        }
    }
}
