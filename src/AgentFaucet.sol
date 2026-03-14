// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/// @notice ERC-8004 IdentityRegistry — ERC-721 based, used to look up agentId.
interface IERC8004Identity {
    function balanceOf(address owner) external view returns (uint256);
    function tokenOfOwnerByIndex(address owner, uint256 index) external view returns (uint256);
}

/// @notice ERC-8004 ReputationRegistry — queryable reputation scores.
interface IERC8004Reputation {
    function getSummary(
        uint256 agentId,
        address[] calldata trustedClients,
        string calldata metric,
        string calldata period
    ) external view returns (uint64 count, int128 value, uint8 decimals);
}

/// @title AgentFaucet
/// @notice Testnet faucet designed for AI agents — no CAPTCHAs, just rate limits.
/// @dev Agents call drip() for base amount. Agents with ERC-8004 reputation above
///      the threshold get a bonus drip and shorter cooldown. Anyone can fund the faucet.
contract AgentFaucet {
    // ── State ──────────────────────────────────────────────────────────

    address public owner;
    uint256 public dripAmount;
    uint256 public cooldown;
    uint256 public bonusMultiplier;
    uint256 public bonusCooldownDivisor;
    IERC8004Identity public identityRegistry;
    IERC8004Reputation public reputationRegistry;
    string public reputationMetric;
    string public reputationPeriod;
    int128 public reputationThreshold;
    mapping(address => uint256) public lastDrip;

    // ── Events ─────────────────────────────────────────────────────────

    event Drip(address indexed recipient, uint256 amount, bool bonused);
    event Funded(address indexed funder, uint256 amount);
    event DripAmountUpdated(uint256 oldAmount, uint256 newAmount);
    event CooldownUpdated(uint256 oldCooldown, uint256 newCooldown);
    event BonusUpdated(uint256 multiplier, uint256 cooldownDivisor);
    event RegistriesUpdated(address indexed identity, address indexed reputation);
    event ReputationConfigUpdated(string metric, string period, int128 threshold);
    event OwnerUpdated(address indexed oldOwner, address indexed newOwner);
    event Withdrawn(address indexed to, uint256 amount);

    // ── Errors ─────────────────────────────────────────────────────────

    error CooldownNotElapsed(uint256 remainingSeconds);
    error InsufficientBalance(uint256 requested, uint256 available);
    error NotOwner();
    error ZeroDripAmount();
    error ZeroAddress();
    error ZeroMultiplier();
    error ZeroDivisor();
    error TransferFailed();

    // ── Constructor ────────────────────────────────────────────────────

    /// @param _dripAmount Wei to send per drip (base amount)
    /// @param _cooldown Seconds between drips per address (base cooldown)
    /// @param _identity ERC-8004 IdentityRegistry (address(0) to disable)
    /// @param _reputation ERC-8004 ReputationRegistry (address(0) to disable)
    constructor(
        uint256 _dripAmount,
        uint256 _cooldown,
        address _identity,
        address _reputation
    ) payable {
        if (_dripAmount == 0) revert ZeroDripAmount();
        owner = msg.sender;
        dripAmount = _dripAmount;
        cooldown = _cooldown;
        identityRegistry = IERC8004Identity(_identity);
        reputationRegistry = IERC8004Reputation(_reputation);
        bonusMultiplier = 2;
        bonusCooldownDivisor = 2;
        reputationMetric = "uptime";
        reputationPeriod = "30days";
        reputationThreshold = 0; // any positive reputation qualifies
    }

    // ── Core ───────────────────────────────────────────────────────────

    /// @notice Request testnet ETH. Rate-limited by cooldown per address.
    ///         Agents with ERC-8004 reputation above threshold get bonus.
    function drip(address recipient) external {
        if (recipient == address(0)) revert ZeroAddress();

        bool bonused = _hasReputation(recipient);
        uint256 cd = bonused ? cooldown / bonusCooldownDivisor : cooldown;
        uint256 amount = bonused ? dripAmount * bonusMultiplier : dripAmount;

        uint256 lastTime = lastDrip[recipient];
        if (lastTime != 0 && block.timestamp < lastTime + cd) {
            revert CooldownNotElapsed(lastTime + cd - block.timestamp);
        }

        if (address(this).balance < amount) {
            revert InsufficientBalance(amount, address(this).balance);
        }

        lastDrip[recipient] = block.timestamp;

        (bool ok, ) = recipient.call{value: amount}("");
        if (!ok) revert TransferFailed();

        emit Drip(recipient, amount, bonused);
    }

    /// @notice Fund the faucet with ETH.
    function fund() external payable {
        emit Funded(msg.sender, msg.value);
    }

    /// @notice Accept direct ETH transfers as funding.
    receive() external payable {
        emit Funded(msg.sender, msg.value);
    }

    // ── Views ──────────────────────────────────────────────────────────

    /// @notice Check if an address qualifies for bonus (has reputation above threshold).
    function hasReputation(address addr) external view returns (bool) {
        return _hasReputation(addr);
    }

    /// @notice Get the reputation score for an address. Returns (count, value, decimals).
    ///         Returns (0, 0, 0) if not registered or no reputation data.
    function getReputation(address addr) external view returns (uint64 count, int128 value, uint8 decimals) {
        uint256 agentId = _getAgentId(addr);
        if (agentId == type(uint256).max) return (0, 0, 0);
        return _queryReputation(agentId);
    }

    /// @notice Effective drip amount for an address (includes bonus if reputable).
    function effectiveDripAmount(address addr) external view returns (uint256) {
        return _hasReputation(addr) ? dripAmount * bonusMultiplier : dripAmount;
    }

    /// @notice Effective cooldown for an address (shorter if reputable).
    function effectiveCooldown(address addr) external view returns (uint256) {
        return _hasReputation(addr) ? cooldown / bonusCooldownDivisor : cooldown;
    }

    /// @notice Seconds until address can drip again. Returns 0 if ready.
    function cooldownRemaining(address addr) external view returns (uint256) {
        uint256 lastTime = lastDrip[addr];
        if (lastTime == 0) return 0;
        uint256 cd = _hasReputation(addr) ? cooldown / bonusCooldownDivisor : cooldown;
        uint256 elapsed = block.timestamp - lastTime;
        if (elapsed >= cd) return 0;
        return cd - elapsed;
    }

    /// @notice Faucet ETH balance.
    function balance() external view returns (uint256) {
        return address(this).balance;
    }

    // ── Owner ──────────────────────────────────────────────────────────

    function setDripAmount(uint256 _dripAmount) external {
        if (msg.sender != owner) revert NotOwner();
        if (_dripAmount == 0) revert ZeroDripAmount();
        emit DripAmountUpdated(dripAmount, _dripAmount);
        dripAmount = _dripAmount;
    }

    function setCooldown(uint256 _cooldown) external {
        if (msg.sender != owner) revert NotOwner();
        emit CooldownUpdated(cooldown, _cooldown);
        cooldown = _cooldown;
    }

    function setBonus(uint256 _multiplier, uint256 _cooldownDivisor) external {
        if (msg.sender != owner) revert NotOwner();
        if (_multiplier == 0) revert ZeroMultiplier();
        if (_cooldownDivisor == 0) revert ZeroDivisor();
        bonusMultiplier = _multiplier;
        bonusCooldownDivisor = _cooldownDivisor;
        emit BonusUpdated(_multiplier, _cooldownDivisor);
    }

    function setRegistries(address _identity, address _reputation) external {
        if (msg.sender != owner) revert NotOwner();
        identityRegistry = IERC8004Identity(_identity);
        reputationRegistry = IERC8004Reputation(_reputation);
        emit RegistriesUpdated(_identity, _reputation);
    }

    function setReputationConfig(string calldata _metric, string calldata _period, int128 _threshold) external {
        if (msg.sender != owner) revert NotOwner();
        reputationMetric = _metric;
        reputationPeriod = _period;
        reputationThreshold = _threshold;
        emit ReputationConfigUpdated(_metric, _period, _threshold);
    }

    function transferOwnership(address newOwner) external {
        if (msg.sender != owner) revert NotOwner();
        if (newOwner == address(0)) revert ZeroAddress();
        emit OwnerUpdated(owner, newOwner);
        owner = newOwner;
    }

    function withdraw(address to) external {
        if (msg.sender != owner) revert NotOwner();
        if (to == address(0)) revert ZeroAddress();
        uint256 bal = address(this).balance;
        (bool ok, ) = to.call{value: bal}("");
        if (!ok) revert TransferFailed();
        emit Withdrawn(to, bal);
    }

    // ── Internal ───────────────────────────────────────────────────────

    /// @dev Returns true if address has an ERC-8004 agent with reputation >= threshold.
    function _hasReputation(address addr) internal view returns (bool) {
        uint256 agentId = _getAgentId(addr);
        if (agentId == type(uint256).max) return false;

        (uint64 count, int128 value, ) = _queryReputation(agentId);
        return count > 0 && value >= reputationThreshold;
    }

    /// @dev Look up agentId for an address. Returns type(uint256).max if not registered.
    function _getAgentId(address addr) internal view returns (uint256) {
        if (address(identityRegistry) == address(0)) return type(uint256).max;
        try identityRegistry.balanceOf(addr) returns (uint256 bal) {
            if (bal == 0) return type(uint256).max;
        } catch {
            return type(uint256).max;
        }
        try identityRegistry.tokenOfOwnerByIndex(addr, 0) returns (uint256 tokenId) {
            return tokenId;
        } catch {
            return type(uint256).max;
        }
    }

    /// @dev Query reputation for an agentId. Returns (0, 0, 0) on failure.
    function _queryReputation(uint256 agentId) internal view returns (uint64 count, int128 value, uint8 decimals) {
        if (address(reputationRegistry) == address(0)) return (0, 0, 0);
        address[] memory trustedClients = new address[](0);
        try reputationRegistry.getSummary(agentId, trustedClients, reputationMetric, reputationPeriod)
            returns (uint64 c, int128 v, uint8 d)
        {
            return (c, v, d);
        } catch {
            return (0, 0, 0);
        }
    }
}
