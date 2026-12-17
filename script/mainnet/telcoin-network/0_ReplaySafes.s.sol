// SPDX-License-Identifier: MIT
pragma solidity ^0.8.30;

import {Script, console} from "forge-std/Script.sol";
import "../utils/Constants.sol";
import "../utils/Roles.sol";
import "./SafeCreationCalldata.sol";

interface ISafeView {
    function getOwners() external view returns (address[] memory);
    function getThreshold() external view returns (uint256);
}

/// @title ReplaySafes (Telcoin Network)
/// @notice Recreates the three Telcoin Safes on Telcoin Network at their Ethereum addresses by
///         replaying the original SafeProxyFactory.createProxyWithNonce calldata:
///         deployer/admin 0x6012...eB03, pauser 0xC4D0...B086, unpauser 0xf070...4f07.
///
/// @dev    Permissionless: broadcast from any funded EOA - the resulting addresses, owners and
///         thresholds are fixed by the calldata, not by the sender. Idempotent (skips Safes that
///         already exist) and asserts each Safe lands at the expected address.
///
///         NOTE: a replay recreates the Safe's ORIGINAL owner set and threshold. run() prints
///         them so they can be compared against the live Ethereum Safes.
///
/// ```
/// forge script script/mainnet/telcoin-network/0_ReplaySafes.s.sol --rpc-url $TELCOIN_NETWORK_RPC_URL \
///   --trezor --mnemonic-derivation-paths "m/44'/60'/0'/0/0" --sender <eoa> --broadcast
/// ```
contract ReplaySafes is Script {
    function run() public {
        require(block.chainid == TELCOIN_NETWORK_CHAIN_ID, "Not connected to Telcoin Network");
        require(SAFE_PROXY_FACTORY.code.length > 0, "SafeProxyFactory missing");

        _replay("deployer/admin", ADMIN, DEPLOYER_SAFE_CREATION);
        _replay("pauser", PAUSER, PAUSER_SAFE_CREATION);
        _replay("unpauser", UNPAUSER, UNPAUSER_SAFE_CREATION);
    }

    function _replay(string memory label, address expected, bytes memory creationCalldata) internal {
        if (expected.code.length > 0) {
            console.log("%s Safe already exists at %s", label, expected);
        } else {
            vm.broadcast();
            (bool ok, bytes memory ret) = SAFE_PROXY_FACTORY.call(creationCalldata);
            require(ok, string.concat("createProxyWithNonce reverted for ", label));
            address created = abi.decode(ret, (address));
            require(created == expected, string.concat("Unexpected Safe address for ", label));
            console.log("%s Safe created at %s", label, created);
        }

        address[] memory owners = ISafeView(expected).getOwners();
        console.log("  threshold %d of %d", ISafeView(expected).getThreshold(), owners.length);
        for (uint256 i; i < owners.length; ++i) {
            console.log("    owner %s", owners[i]);
        }
    }
}
