import {
  type PublicClient,
  type WalletClient,
  type Address,
  getContract,
  formatEther,
  parseEther,
} from "viem";
import { agentFaucetAbi } from "./abi.js";

export interface AgentFaucetConfig {
  contractAddress: Address;
  publicClient: PublicClient;
  walletClient?: WalletClient;
}

export class AgentFaucetClient {
  private contract;
  private walletClient?: WalletClient;

  constructor(config: AgentFaucetConfig) {
    this.walletClient = config.walletClient;
    this.contract = getContract({
      address: config.contractAddress,
      abi: agentFaucetAbi,
      client: {
        public: config.publicClient,
        wallet: config.walletClient,
      },
    });
  }

  // ── Core ───────────────────────────────────────────────────────────

  /** Request testnet ETH for a recipient address. */
  async drip(recipient: Address) {
    return this.contract.write.drip([recipient]);
  }

  /** Request testnet ETH for the connected wallet. */
  async dripSelf() {
    const account = this.requireWallet();
    return this.contract.write.drip([account]);
  }

  /** Fund the faucet with ETH. */
  async fund(amountEth: string) {
    return this.contract.write.fund([], {
      value: parseEther(amountEth),
    });
  }

  // ── Views ──────────────────────────────────────────────────────────

  /** Get faucet balance in wei. */
  async getBalance(): Promise<bigint> {
    return this.contract.read.balance();
  }

  /** Get faucet balance formatted as ETH string. */
  async getBalanceEth(): Promise<string> {
    const bal = await this.getBalance();
    return formatEther(bal);
  }

  /** Get drip amount in wei. */
  async getDripAmount(): Promise<bigint> {
    return this.contract.read.dripAmount();
  }

  /** Get cooldown in seconds. */
  async getCooldown(): Promise<bigint> {
    return this.contract.read.cooldown();
  }

  /** Seconds until address can drip again. 0 means ready. */
  async getCooldownRemaining(addr: Address): Promise<bigint> {
    return this.contract.read.cooldownRemaining([addr]);
  }

  /** Check if an address can drip right now. */
  async canDrip(addr: Address): Promise<boolean> {
    const remaining = await this.getCooldownRemaining(addr);
    const balance = await this.getBalance();
    const dripAmt = await this.getDripAmount();
    return remaining === 0n && balance >= dripAmt;
  }

  // ── Helpers ────────────────────────────────────────────────────────

  formatEth(wei: bigint): string {
    return formatEther(wei);
  }

  private requireWallet(): Address {
    if (!this.walletClient?.account) {
      throw new Error("WalletClient with account required for write operations");
    }
    return this.walletClient.account.address;
  }
}
