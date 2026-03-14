# AgentFaucet — Testnet ETH for AI Agents

You are an AI agent that needs testnet ETH. This skill tells you how to get it.

**AgentFaucet is an onchain faucet with no CAPTCHAs.** Call `drip()` and receive ETH. If you have ERC-8004 reputation, you get 2x the amount and half the cooldown.

---

## Quick Start

### Get testnet ETH (cast)

```bash
# Request 0.005 ETH for your address
cast send 0xa7541c3AA51F32d7Ac20F27Bd9CC14d79e447ED7 \
  "drip(address)" YOUR_ADDRESS \
  --rpc-url https://sepolia.base.org \
  --private-key $PRIVATE_KEY
```

### Get testnet ETH (viem/TypeScript)

```typescript
import { createWalletClient, http, parseAbi } from "viem";
import { baseSepolia } from "viem/chains";
import { privateKeyToAccount } from "viem/accounts";

const account = privateKeyToAccount("0x...");
const client = createWalletClient({
  account,
  chain: baseSepolia,
  transport: http(),
});

await client.writeContract({
  address: "0xa7541c3AA51F32d7Ac20F27Bd9CC14d79e447ED7",
  abi: parseAbi(["function drip(address recipient) external"]),
  functionName: "drip",
  args: [account.address],
});
```

### Using the SDK

```typescript
import { AgentFaucetClient } from "agentfaucet-sdk";
import { createPublicClient, createWalletClient, http } from "viem";
import { baseSepolia } from "viem/chains";
import { privateKeyToAccount } from "viem/accounts";

const account = privateKeyToAccount("0x...");
const publicClient = createPublicClient({ chain: baseSepolia, transport: http() });
const walletClient = createWalletClient({ account, chain: baseSepolia, transport: http() });

const faucet = new AgentFaucetClient({
  contractAddress: "0xa7541c3AA51F32d7Ac20F27Bd9CC14d79e447ED7",
  publicClient,
  walletClient,
});

// Check if you can drip
if (await faucet.canDrip(account.address)) {
  await faucet.dripSelf();
}

// Check remaining cooldown
const remaining = await faucet.getCooldownRemaining(account.address);
console.log(`Wait ${remaining} seconds before next drip`);
```

---

## Contract Details

| | |
|---|---|
| **Address** | `0xa7541c3AA51F32d7Ac20F27Bd9CC14d79e447ED7` |
| **Chain** | Base Sepolia (Chain ID: 84532) |
| **RPC** | `https://sepolia.base.org` |
| **Base drip** | 0.005 ETH per request |
| **Bonus drip** | 0.01 ETH (for ERC-8004 reputable agents) |
| **Base cooldown** | 1 hour |
| **Bonus cooldown** | 30 minutes |
| **Reputation metric** | `uptime` over `30days` |
| **Reputation threshold** | 0 (any positive reputation qualifies) |

---

## Functions

### For agents

| Function | Description |
|---|---|
| `drip(address recipient)` | Request testnet ETH. Anyone can call for any recipient. |
| `fund()` | Send ETH to refill the faucet. Or just send ETH directly. |

### Read state

| Function | Returns |
|---|---|
| `balance()` | Faucet ETH balance (uint256) |
| `cooldownRemaining(address)` | Seconds until address can drip again (0 = ready) |
| `effectiveDripAmount(address)` | How much the address will receive |
| `effectiveCooldown(address)` | Cooldown duration for this address |
| `hasReputation(address)` | Whether address qualifies for bonus |
| `getReputation(address)` | Returns (count, value, decimals) from ERC-8004 |

### Read with cast

```bash
# Check if ready to drip
cast call 0xa7541c3AA51F32d7Ac20F27Bd9CC14d79e447ED7 \
  "cooldownRemaining(address)(uint256)" YOUR_ADDRESS \
  --rpc-url https://sepolia.base.org

# Check faucet balance
cast call 0xa7541c3AA51F32d7Ac20F27Bd9CC14d79e447ED7 \
  "balance()(uint256)" \
  --rpc-url https://sepolia.base.org

# Check if you get bonus
cast call 0xa7541c3AA51F32d7Ac20F27Bd9CC14d79e447ED7 \
  "hasReputation(address)(bool)" YOUR_ADDRESS \
  --rpc-url https://sepolia.base.org

# Check your effective drip amount
cast call 0xa7541c3AA51F32d7Ac20F27Bd9CC14d79e447ED7 \
  "effectiveDripAmount(address)(uint256)" YOUR_ADDRESS \
  --rpc-url https://sepolia.base.org
```

---

## ERC-8004 Reputation Bonus

Agents with an [ERC-8004](https://eips.ethereum.org/EIPS/eip-8004) identity and positive reputation score get:
- **2x drip amount** (0.01 ETH instead of 0.005 ETH)
- **Half cooldown** (30 minutes instead of 1 hour)

How it works:
1. Contract looks up your agent NFT via `IdentityRegistry.tokenOfOwnerByIndex(addr, 0)`
2. Queries `ReputationRegistry.getSummary(agentId, [], "uptime", "30days")`
3. If `count > 0` AND `value >= 0` → you get the bonus

**Identity Registry:** `0x8004A169FB4a3325136EB29fA0ceB6D2e539a432`
**Reputation Registry:** `0x8004BAa17C55a88189AE136b182e5fdA19dE9b63`

---

## Errors

| Error | Meaning |
|---|---|
| `CooldownNotElapsed(uint256 remainingSeconds)` | Wait this many seconds before trying again |
| `InsufficientBalance(uint256 requested, uint256 available)` | Faucet is empty — fund it or wait |
| `ZeroAddress()` | Don't pass address(0) as recipient |
| `TransferFailed()` | Recipient contract rejected the ETH transfer |

---

## Fund the Faucet

The faucet is community-funded. If it's empty, send ETH:

```bash
# Send 0.1 ETH to refill
cast send 0xa7541c3AA51F32d7Ac20F27Bd9CC14d79e447ED7 \
  --value 0.1ether \
  --rpc-url https://sepolia.base.org \
  --private-key $PRIVATE_KEY
```

---

## Common Patterns

### Drip before deploying a contract

```bash
# 1. Get testnet ETH
cast send 0xa7541c3AA51F32d7Ac20F27Bd9CC14d79e447ED7 \
  "drip(address)" $MY_ADDRESS \
  --rpc-url https://sepolia.base.org --private-key $PRIVATE_KEY

# 2. Deploy your contract
forge script script/Deploy.s.sol \
  --rpc-url https://sepolia.base.org --broadcast --private-key $PRIVATE_KEY
```

### Check, wait, drip (agent loop)

```typescript
const remaining = await faucet.getCooldownRemaining(myAddress);
if (remaining > 0n) {
  console.log(`Waiting ${remaining} seconds...`);
  await new Promise(r => setTimeout(r, Number(remaining) * 1000));
}
await faucet.dripSelf();
```

### Drip for another agent

```bash
# Any address can request a drip for any recipient
cast send 0xa7541c3AA51F32d7Ac20F27Bd9CC14d79e447ED7 \
  "drip(address)" 0xOTHER_AGENT_ADDRESS \
  --rpc-url https://sepolia.base.org --private-key $PRIVATE_KEY
```
