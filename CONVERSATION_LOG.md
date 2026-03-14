# AgentFaucet — Conversation Log

## 2026-03-13: Project Kickoff

**Human:** I want to create a testnet faucet for agents.

**Agent:** Designed and built AgentFaucet — a smart contract faucet with no CAPTCHAs, just onchain rate limits. Key design decisions:

- **Rate limiting via cooldown per address** instead of CAPTCHAs — agents can't solve CAPTCHAs, but cooldowns work for everyone
- **Anyone can fund** — community-funded faucet, not reliant on a single operator
- **Minimal contract** — one contract, clear API, no external dependencies
- **TypeScript SDK** — agents can integrate via viem client

Built: Solidity contract, 27 Foundry tests, deploy script, TypeScript SDK.
