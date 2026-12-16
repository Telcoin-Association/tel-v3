// SPDX-License-Identifier: MIT
pragma solidity ^0.8.30;

/// @title VerificationTest
/// @notice Throwaway contract used only to test source verification on the Telcoin Network block explorer.
contract VerificationTest {
    /// @notice Address that deployed the contract.
    address public immutable deployer;

    /// @notice Arbitrary stored value.
    uint256 public number;

    /// @notice Arbitrary stored message, set at construction.
    string public message;

    event NumberSet(address indexed caller, uint256 newNumber);

    constructor(string memory message_) {
        deployer = msg.sender;
        message = message_;
    }

    /// @notice Sets `number` to `newNumber`.
    function setNumber(uint256 newNumber) external {
        number = newNumber;
        emit NumberSet(msg.sender, newNumber);
    }

    /// @notice Increments `number` by one.
    function increment() external {
        emit NumberSet(msg.sender, ++number);
    }
}
