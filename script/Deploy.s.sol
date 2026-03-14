// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "forge-std/Script.sol";
import "../src/AgentFaucet.sol";

contract DeployAgentFaucet is Script {
    function run() external {
        uint256 dripAmount = vm.envOr("DRIP_AMOUNT", uint256(0.01 ether));
        uint256 cooldown = vm.envOr("COOLDOWN", uint256(1 hours));
        uint256 fundAmount = vm.envOr("FUND_AMOUNT", uint256(0.05 ether));
        // ERC-8004 registries — same addresses on all chains
        address identity = vm.envOr("IDENTITY_REGISTRY", address(0x8004A169FB4a3325136EB29fA0ceB6D2e539a432));
        address reputation = vm.envOr("REPUTATION_REGISTRY", address(0x8004BAa17C55a88189AE136b182e5fdA19dE9b63));

        vm.startBroadcast();
        AgentFaucet faucet = new AgentFaucet{value: fundAmount}(dripAmount, cooldown, identity, reputation);
        vm.stopBroadcast();

        console.log("AgentFaucet deployed at:", address(faucet));
        console.log("  Drip amount:", dripAmount);
        console.log("  Cooldown:", cooldown);
        console.log("  Identity Registry:", identity);
        console.log("  Reputation Registry:", reputation);
        console.log("  Funded with:", fundAmount);
    }
}
