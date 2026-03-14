// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "forge-std/Test.sol";
import "../src/AgentFaucet.sol";

/// @dev Mock ERC-8004 IdentityRegistry (ERC-721 with enumerable).
contract MockIdentity {
    mapping(address => uint256) private _balance;
    mapping(address => uint256) private _tokenId;

    function register(address addr, uint256 tokenId) external {
        _balance[addr] = 1;
        _tokenId[addr] = tokenId;
    }

    function balanceOf(address owner) external view returns (uint256) {
        return _balance[owner];
    }

    function tokenOfOwnerByIndex(address owner, uint256) external view returns (uint256) {
        require(_balance[owner] > 0, "not registered");
        return _tokenId[owner];
    }
}

/// @dev Mock ERC-8004 ReputationRegistry.
contract MockReputation {
    mapping(uint256 => int128) private _value;
    mapping(uint256 => uint64) private _count;

    function setReputation(uint256 agentId, uint64 count, int128 value) external {
        _count[agentId] = count;
        _value[agentId] = value;
    }

    function getSummary(
        uint256 agentId,
        address[] calldata,
        string calldata,
        string calldata
    ) external view returns (uint64 count, int128 value, uint8 decimals) {
        return (_count[agentId], _value[agentId], 18);
    }
}

contract AgentFaucetTest is Test {
    AgentFaucet faucet;
    MockIdentity identity;
    MockReputation reputation;
    address agent1 = address(0xA1);
    address agent2 = address(0xA2);

    uint256 constant DRIP = 0.1 ether;
    uint256 constant COOLDOWN = 1 hours;

    function setUp() public {
        identity = new MockIdentity();
        reputation = new MockReputation();
        faucet = new AgentFaucet{value: 10 ether}(DRIP, COOLDOWN, address(identity), address(reputation));
    }

    // ── Drip (no reputation) ───────────────────────────────────────────

    function test_drip() public {
        uint256 before = agent1.balance;
        faucet.drip(agent1);
        assertEq(agent1.balance, before + DRIP);
    }

    function test_drip_emitsEvent() public {
        vm.expectEmit(true, false, false, true);
        emit AgentFaucet.Drip(agent1, DRIP, false);
        faucet.drip(agent1);
    }

    function test_drip_anyoneCanCallForRecipient() public {
        vm.prank(agent2);
        faucet.drip(agent1);
        assertEq(agent1.balance, DRIP);
    }

    function test_drip_cooldownEnforced() public {
        faucet.drip(agent1);
        vm.expectRevert(abi.encodeWithSelector(AgentFaucet.CooldownNotElapsed.selector, COOLDOWN));
        faucet.drip(agent1);
    }

    function test_drip_afterCooldown() public {
        faucet.drip(agent1);
        vm.warp(block.timestamp + COOLDOWN);
        faucet.drip(agent1);
        assertEq(agent1.balance, 2 * DRIP);
    }

    function test_drip_insufficientBalance() public {
        AgentFaucet empty = new AgentFaucet(DRIP, COOLDOWN, address(0), address(0));
        vm.expectRevert(abi.encodeWithSelector(AgentFaucet.InsufficientBalance.selector, DRIP, 0));
        empty.drip(agent1);
    }

    function test_drip_zeroAddress() public {
        vm.expectRevert(AgentFaucet.ZeroAddress.selector);
        faucet.drip(address(0));
    }

    function test_drip_multipleAgents() public {
        faucet.drip(agent1);
        faucet.drip(agent2);
        assertEq(agent1.balance, DRIP);
        assertEq(agent2.balance, DRIP);
    }

    // ── Drip (with ERC-8004 reputation) ────────────────────────────────

    function test_drip_reputableGetsBonus() public {
        _registerWithReputation(agent1, 42, 5, 100);
        faucet.drip(agent1);
        assertEq(agent1.balance, DRIP * 2);
    }

    function test_drip_reputableEmitsEvent() public {
        _registerWithReputation(agent1, 42, 5, 100);
        vm.expectEmit(true, false, false, true);
        emit AgentFaucet.Drip(agent1, DRIP * 2, true);
        faucet.drip(agent1);
    }

    function test_drip_reputableShorterCooldown() public {
        _registerWithReputation(agent1, 42, 5, 100);
        faucet.drip(agent1);
        vm.warp(block.timestamp + COOLDOWN / 2);
        faucet.drip(agent1);
        assertEq(agent1.balance, DRIP * 4);
    }

    function test_drip_registeredButNoReputation() public {
        // registered identity but zero reputation count → no bonus
        identity.register(agent1, 42);
        reputation.setReputation(42, 0, 0);
        faucet.drip(agent1);
        assertEq(agent1.balance, DRIP); // base amount
    }

    function test_drip_registeredButBelowThreshold() public {
        // set threshold to 50, agent has reputation value of 10
        faucet.setReputationConfig("uptime", "30days", 50);
        _registerWithReputation(agent1, 42, 5, 10);
        faucet.drip(agent1);
        assertEq(agent1.balance, DRIP); // base amount, below threshold
    }

    function test_drip_registeredAboveThreshold() public {
        faucet.setReputationConfig("uptime", "30days", 50);
        _registerWithReputation(agent1, 42, 5, 100);
        faucet.drip(agent1);
        assertEq(agent1.balance, DRIP * 2); // bonus
    }

    function test_drip_noRegistriesTreatsAsBase() public {
        AgentFaucet noReg = new AgentFaucet{value: 1 ether}(DRIP, COOLDOWN, address(0), address(0));
        noReg.drip(agent1);
        assertEq(agent1.balance, DRIP);
    }

    function test_drip_mixedReputableAndNot() public {
        _registerWithReputation(agent1, 42, 5, 100);
        faucet.drip(agent1);
        faucet.drip(agent2);
        assertEq(agent1.balance, DRIP * 2);
        assertEq(agent2.balance, DRIP);
    }

    // ── Views (reputation) ─────────────────────────────────────────────

    function test_hasReputation() public {
        assertFalse(faucet.hasReputation(agent1));
        _registerWithReputation(agent1, 42, 5, 100);
        assertTrue(faucet.hasReputation(agent1));
    }

    function test_getReputation() public {
        _registerWithReputation(agent1, 42, 5, 100);
        (uint64 count, int128 value, uint8 decimals) = faucet.getReputation(agent1);
        assertEq(count, 5);
        assertEq(value, 100);
        assertEq(decimals, 18);
    }

    function test_getReputation_unregistered() public view {
        (uint64 count, int128 value, uint8 decimals) = faucet.getReputation(agent1);
        assertEq(count, 0);
        assertEq(value, 0);
        assertEq(decimals, 0);
    }

    function test_effectiveDripAmount() public {
        assertEq(faucet.effectiveDripAmount(agent1), DRIP);
        _registerWithReputation(agent1, 42, 5, 100);
        assertEq(faucet.effectiveDripAmount(agent1), DRIP * 2);
    }

    function test_effectiveCooldown() public {
        assertEq(faucet.effectiveCooldown(agent1), COOLDOWN);
        _registerWithReputation(agent1, 42, 5, 100);
        assertEq(faucet.effectiveCooldown(agent1), COOLDOWN / 2);
    }

    // ── Funding ────────────────────────────────────────────────────────

    function test_fund() public {
        uint256 before = faucet.balance();
        vm.deal(agent1, 1 ether);
        vm.prank(agent1);
        faucet.fund{value: 1 ether}();
        assertEq(faucet.balance(), before + 1 ether);
    }

    function test_fund_viaReceive() public {
        uint256 before = faucet.balance();
        vm.deal(agent1, 1 ether);
        vm.prank(agent1);
        (bool ok, ) = address(faucet).call{value: 1 ether}("");
        assertTrue(ok);
        assertEq(faucet.balance(), before + 1 ether);
    }

    // ── Cooldown views ─────────────────────────────────────────────────

    function test_cooldownRemaining_noPriorDrip() public view {
        assertEq(faucet.cooldownRemaining(agent1), 0);
    }

    function test_cooldownRemaining_duringCooldown() public {
        faucet.drip(agent1);
        vm.warp(block.timestamp + 10 minutes);
        assertEq(faucet.cooldownRemaining(agent1), COOLDOWN - 10 minutes);
    }

    function test_cooldownRemaining_afterCooldown() public {
        faucet.drip(agent1);
        vm.warp(block.timestamp + COOLDOWN);
        assertEq(faucet.cooldownRemaining(agent1), 0);
    }

    function test_cooldownRemaining_reputableAgent() public {
        _registerWithReputation(agent1, 42, 5, 100);
        faucet.drip(agent1);
        vm.warp(block.timestamp + 10 minutes);
        assertEq(faucet.cooldownRemaining(agent1), COOLDOWN / 2 - 10 minutes);
    }

    function test_balance() public view {
        assertEq(faucet.balance(), 10 ether);
    }

    // ── Owner functions ────────────────────────────────────────────────

    function test_setDripAmount() public {
        faucet.setDripAmount(0.5 ether);
        assertEq(faucet.dripAmount(), 0.5 ether);
    }

    function test_setDripAmount_notOwner() public {
        vm.prank(agent1);
        vm.expectRevert(AgentFaucet.NotOwner.selector);
        faucet.setDripAmount(0.5 ether);
    }

    function test_setDripAmount_zero() public {
        vm.expectRevert(AgentFaucet.ZeroDripAmount.selector);
        faucet.setDripAmount(0);
    }

    function test_setCooldown() public {
        faucet.setCooldown(2 hours);
        assertEq(faucet.cooldown(), 2 hours);
    }

    function test_setCooldown_notOwner() public {
        vm.prank(agent1);
        vm.expectRevert(AgentFaucet.NotOwner.selector);
        faucet.setCooldown(2 hours);
    }

    function test_setBonus() public {
        faucet.setBonus(3, 4);
        assertEq(faucet.bonusMultiplier(), 3);
        assertEq(faucet.bonusCooldownDivisor(), 4);
    }

    function test_setBonus_notOwner() public {
        vm.prank(agent1);
        vm.expectRevert(AgentFaucet.NotOwner.selector);
        faucet.setBonus(3, 4);
    }

    function test_setBonus_zeroMultiplier() public {
        vm.expectRevert(AgentFaucet.ZeroMultiplier.selector);
        faucet.setBonus(0, 2);
    }

    function test_setBonus_zeroDivisor() public {
        vm.expectRevert(AgentFaucet.ZeroDivisor.selector);
        faucet.setBonus(2, 0);
    }

    function test_setRegistries() public {
        address newId = address(0xBEEF);
        address newRep = address(0xCAFE);
        faucet.setRegistries(newId, newRep);
        assertEq(address(faucet.identityRegistry()), newId);
        assertEq(address(faucet.reputationRegistry()), newRep);
    }

    function test_setRegistries_notOwner() public {
        vm.prank(agent1);
        vm.expectRevert(AgentFaucet.NotOwner.selector);
        faucet.setRegistries(address(0xBEEF), address(0xCAFE));
    }

    function test_setReputationConfig() public {
        faucet.setReputationConfig("reliability", "7days", 50);
        assertEq(faucet.reputationMetric(), "reliability");
        assertEq(faucet.reputationPeriod(), "7days");
        assertEq(faucet.reputationThreshold(), 50);
    }

    function test_setReputationConfig_notOwner() public {
        vm.prank(agent1);
        vm.expectRevert(AgentFaucet.NotOwner.selector);
        faucet.setReputationConfig("reliability", "7days", 50);
    }

    function test_transferOwnership() public {
        faucet.transferOwnership(agent1);
        assertEq(faucet.owner(), agent1);
    }

    function test_transferOwnership_notOwner() public {
        vm.prank(agent1);
        vm.expectRevert(AgentFaucet.NotOwner.selector);
        faucet.transferOwnership(agent2);
    }

    function test_transferOwnership_zeroAddress() public {
        vm.expectRevert(AgentFaucet.ZeroAddress.selector);
        faucet.transferOwnership(address(0));
    }

    function test_withdraw() public {
        address payable receiver = payable(address(0xBEEF));
        faucet.withdraw(receiver);
        assertEq(receiver.balance, 10 ether);
        assertEq(faucet.balance(), 0);
    }

    function test_withdraw_notOwner() public {
        vm.prank(agent1);
        vm.expectRevert(AgentFaucet.NotOwner.selector);
        faucet.withdraw(agent1);
    }

    // ── Constructor ────────────────────────────────────────────────────

    function test_constructor_zeroDrip() public {
        vm.expectRevert(AgentFaucet.ZeroDripAmount.selector);
        new AgentFaucet(0, COOLDOWN, address(0), address(0));
    }

    function test_constructor_zeroCooldown() public {
        AgentFaucet f = new AgentFaucet{value: 1 ether}(DRIP, 0, address(0), address(0));
        assertEq(f.cooldown(), 0);
        f.drip(agent1);
        f.drip(agent1);
        assertEq(agent1.balance, 2 * DRIP);
    }

    function test_constructor_defaults() public view {
        assertEq(faucet.bonusMultiplier(), 2);
        assertEq(faucet.bonusCooldownDivisor(), 2);
        assertEq(faucet.reputationMetric(), "uptime");
        assertEq(faucet.reputationPeriod(), "30days");
        assertEq(faucet.reputationThreshold(), 0);
    }

    // ── Helpers ────────────────────────────────────────────────────────

    function _registerWithReputation(address addr, uint256 tokenId, uint64 count, int128 value) internal {
        identity.register(addr, tokenId);
        reputation.setReputation(tokenId, count, value);
    }
}
