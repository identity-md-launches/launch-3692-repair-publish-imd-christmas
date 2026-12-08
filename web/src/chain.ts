// Contract reads at a confirmed block, transactions reported from their receipts, and the
// switch-or-add-chain flow. Everything takes the Runtime loaded from imd-deployment.json.
import {
  createPublicClient, decodeFunctionResult, encodeFunctionData, fallback, http, parseEventLogs,
  type Address, type Hash, type PublicClient, type TransactionReceipt, type WalletClient,
} from "viem";
import { CONFIRMATIONS, PAGE_SIZE, type Runtime } from "./config";
import { formatEth, ZERO } from "./lib";

export function makePublicClient(rt: Runtime): PublicClient {
  return createPublicClient({
    chain: rt.chain,
    transport: fallback(rt.rpcUrls.map((u) => http(u, { batch: true, retryCount: 2, timeout: 12_000 })), { retryCount: 1 }),
  }) as PublicClient;
}

export interface Ornament { owner: Address; kind: number; color: number; slot: number; wish: string }
export interface Wish { id: number; author: Address; wish: string }
export interface TreeState {
  blockNumber: bigint;
  blockHash: Hash;
  blockTime: bigint;
  owner: Address; pendingOwner: Address; feeBeneficiary: Address; judge: Address;
  launched: boolean; deadline: bigint; settlementWindow: bigint; settlementEnd: bigint;
  failureRule: number; failureRuleConfigured: boolean;
  judgingPolicySha256: Hash; judgingPolicyURI: string;
  slotDataVersion: number; slotDataSha256: Hash;
  outcome: number; refundsAvailable: boolean; treasury: bigint; totalClaimable: bigint;
  /** The contract's ETH balance at the same block as treasury and totalClaimable. */
  balance: bigint;
  prices: readonly bigint[]; ornamentCount: bigint; wishCount: bigint; shares: number[];
  ornaments: Ornament[];
}
export interface AccountState { balance: bigint; claimable: bigint; contribution: bigint; hasWish: boolean; slots: number[] }

type Reader = <T>(fn: string, args?: readonly unknown[]) => Promise<T>;
const reader = (client: PublicClient, rt: Runtime, blockNumber: bigint): Reader =>
  (fn, args = []) => client.readContract({ address: rt.address, abi: rt.abi, functionName: fn, args, blockNumber } as never) as never;

/** The confirmed block every read in one refresh uses. */
export async function confirmedBlock(client: PublicClient) {
  const head = await client.getBlockNumber({ cacheTime: 0 });
  const block = await client.getBlock({ blockNumber: head > CONFIRMATIONS ? head - CONFIRMATIONS : head });
  return { number: block.number!, hash: block.hash!, timestamp: block.timestamp };
}

export async function pageAll<T>(read: Reader, fn: string, total: bigint): Promise<T[]> {
  const out: T[] = [];
  for (let start = 0n; start < total; start += PAGE_SIZE) {
    const page = await read<T[]>(fn, [start, PAGE_SIZE]);
    out.push(...page);
    if (page.length === 0) break;
  }
  return out;
}

export async function readTree(client: PublicClient, rt: Runtime): Promise<TreeState> {
  const blk = await confirmedBlock(client);
  const r = reader(client, rt, blk.number);
  const [owner, pendingOwner, feeBeneficiary, judge, launched, deadline, settlementWindow, settlementEnd,
    failureRule, failureRuleConfigured, judgingPolicySha256, judgingPolicyURI, slotData, outcome,
    refundsAvailable, treasury, totalClaimable, prices, ornamentCount, wishCount] = await Promise.all([
    r<Address>("owner"), r<Address>("pendingOwner"), r<Address>("feeBeneficiary"), r<Address>("judge"),
    r<boolean>("launched"), r<bigint>("deadline"), r<bigint>("settlementWindow"), r<bigint>("settlementEnd"),
    r<number>("failureRule"), r<boolean>("failureRuleConfigured"), r<Hash>("judgingPolicySha256"), r<string>("judgingPolicyURI"),
    r<readonly [number, Hash]>("slotData"), r<number>("outcome"), r<boolean>("refundsAvailable"),
    r<bigint>("treasury"), r<bigint>("totalClaimable"), r<readonly bigint[]>("prices"),
    r<bigint>("ornamentCount"), r<bigint>("wishCount"),
  ]);
  const balance = await client.getBalance({ address: rt.address, blockNumber: blk.number });
  const shares = await Promise.all(Array.from({ length: 10 }, (_, i) => r<number>("winnerSharesBps", [BigInt(i)]).then(Number)));
  const raw = await pageAll<Ornament>(r, "ornamentsPage", ornamentCount);
  const ornaments = raw.map((o) => ({ owner: o.owner, kind: Number(o.kind), color: Number(o.color), slot: Number(o.slot), wish: o.wish }));
  return {
    blockNumber: blk.number, blockHash: blk.hash, blockTime: blk.timestamp,
    owner, pendingOwner, feeBeneficiary, judge, launched, deadline, settlementWindow, settlementEnd,
    failureRule: Number(failureRule), failureRuleConfigured, judgingPolicySha256, judgingPolicyURI,
    slotDataVersion: Number(slotData[0]), slotDataSha256: slotData[1], outcome: Number(outcome),
    refundsAvailable, treasury, totalClaimable, balance, prices, ornamentCount, wishCount, shares, ornaments,
  };
}

export async function readAccount(client: PublicClient, rt: Runtime, account: Address, blockNumber: bigint): Promise<AccountState> {
  const r = reader(client, rt, blockNumber);
  const [balance, claimable, contribution, hasWish, slots] = await Promise.all([
    client.getBalance({ address: account, blockNumber }),
    r<bigint>("claimable", [account]), r<bigint>("treasuryContribution", [account]),
    r<boolean>("hasWish", [account]), r<readonly number[]>("slotsOf", [account]),
  ]);
  return { balance, claimable, contribution, hasWish, slots: slots.map(Number) };
}

/** The block a snapshot was read at is no longer the canonical block at its height. */
export class BlockChangedError extends Error {
  constructor() { super("The confirmed block changed. Refresh and download again."); this.name = "BlockChangedError"; }
}

/**
 * Reads pinned to one block by its hash (EIP-1898, requireCanonical), so a replacement block at the
 * same height can never answer: the node refuses a hash that is unknown or no longer canonical.
 */
const readerAtHash = (client: PublicClient, rt: Runtime, blockHash: Hash): Reader => async (fn, args = []) => {
  const data = encodeFunctionData({ abi: rt.abi, functionName: fn, args } as never);
  const res: unknown = await client.request({ method: "eth_call", params: [{ to: rt.address, data }, { blockHash, requireCanonical: true }] } as never);
  // some nodes answer an unknown hash with a null result instead of an error
  if (typeof res !== "string" || !res.startsWith("0x") || res === "0x") throw new Error(`No result for block ${blockHash}.`);
  return decodeFunctionResult({ abi: rt.abi, functionName: fn, data: res } as never) as never;
};

export interface WishSnapshot {
  blockNumber: bigint; blockHash: Hash; blockTime: bigint;
  deadline: bigint; judgingPolicySha256: Hash; judgingPolicyURI: string; wishes: Wish[];
}

/**
 * Every judged wish in exactly the block identified by `block.hash`, with IDs, for the manual Swarm
 * export, plus the deadline and policy the file states. The count, every page and those fields are
 * read at that hash; the hash is checked against the chain's block at that height again after the
 * last page. Throws BlockChangedError when it is not canonical.
 */
export async function readWishes(client: PublicClient, rt: Runtime, block: { number: bigint; hash: Hash }): Promise<WishSnapshot> {
  const r = readerAtHash(client, rt, block.hash);
  const canonicalBlock = async () => {
    const b = await client.getBlock({ blockNumber: block.number });
    return b.hash?.toLowerCase() === block.hash.toLowerCase() ? b : null;
  };
  let fields: [bigint, Hash, string], page: { author: Address; wish: string }[];
  try {
    fields = await Promise.all([r<bigint>("deadline"), r<Hash>("judgingPolicySha256"), r<string>("judgingPolicyURI")]);
    const count = await r<bigint>("wishCount");
    page = await pageAll<{ author: Address; wish: string }>(r, "wishesPage", count);
  } catch (e) {
    // a refused hash usually means a reorg replaced the block: say so rather than show the node's error
    const still = await canonicalBlock().catch(() => true);
    if (!still) throw new BlockChangedError();
    throw e;
  }
  const b = await canonicalBlock();
  if (!b) throw new BlockChangedError();
  return {
    blockNumber: block.number, blockHash: block.hash, blockTime: b.timestamp,
    deadline: fields[0], judgingPolicySha256: fields[1], judgingPolicyURI: fields[2],
    wishes: page.map((w, id) => ({ id, author: w.author, wish: w.wish })),
  };
}

// ---------------------------------------------------------------- transactions

export type TxPhase =
  | { phase: "simulating"; label: string }
  | { phase: "signing"; label: string }
  | { phase: "pending"; label: string; hash: Hash }
  | { phase: "replaced"; label: string; hash: Hash; reason: string }
  | { phase: "done"; label: string; hash: Hash; block: bigint; summary: string[] }
  | { phase: "reverted"; label: string; hash: Hash; block: bigint }
  /** The wallet replaced the transaction with a cancellation (or a different call) that was mined: the action did not happen. */
  | { phase: "cancelled"; label: string; hash: Hash; block: bigint; message: string }
  | { phase: "error"; label: string; message: string };

export interface TxRequest { label: string; functionName: string; args?: readonly unknown[]; value?: bigint }

/**
 * Simulate (to show a revert reason before signing), ask the wallet to sign, wait for the receipt,
 * and describe the outcome from the contract's events in that receipt. The simulation's return
 * value is never reported as the outcome.
 */
export async function sendTx(
  client: PublicClient, wallet: WalletClient, rt: Runtime, req: TxRequest, onPhase: (p: TxPhase) => void,
): Promise<TransactionReceipt | null> {
  const account = wallet.account!;
  onPhase({ phase: "simulating", label: req.label });
  const { request } = await client.simulateContract({
    address: rt.address, abi: rt.abi, functionName: req.functionName, args: req.args ?? [], value: req.value, account, chain: rt.chain,
  } as never);
  onPhase({ phase: "signing", label: req.label });
  const hash = await wallet.writeContract(request as never);
  onPhase({ phase: "pending", label: req.label, hash });
  return watchTx(client, rt, { hash, label: req.label, functionName: req.functionName }, onPhase);
}

export interface WatchedTx { hash: Hash; label: string; functionName: string }

/** What a mined cancellation or different replacement means for this action, in plain words. */
export function cancelledMessage(functionName: string, reason: string) {
  const what = reason === "cancelled" ? "cancelled in your wallet" : "replaced in your wallet by a different transaction";
  switch (functionName) {
    case "buy": return `Purchase ${what}. No ornament was bought.`;
    case "submitWish": return `Wish ${what}. No wish was entered.`;
    case "claim": return `Claim ${what}. Nothing was sent.`;
    case "refund": return `Refund ${what}. Nothing was credited.`;
    default: return `Transaction ${what}. This action was not done.`;
  }
}

/**
 * Wait for a sent transaction's receipt and report it. A speed-up (viem reason "repriced": same call,
 * new fee) still completes the action; a mined cancellation ("cancelled") or a different call in the
 * same nonce ("replaced") ends as "cancelled" with the replacement's receipt, never as done. Used for
 * new transactions and for one resumed after a reload.
 */
export async function watchTx(
  client: PublicClient, rt: Runtime, tx: WatchedTx, onPhase: (p: TxPhase) => void,
): Promise<TransactionReceipt> {
  let replacedBy: { hash: Hash; reason: string } | null = null;
  const receipt = await client.waitForTransactionReceipt({
    hash: tx.hash, confirmations: 1, timeout: 15 * 60_000,
    onReplaced: (rep) => {
      replacedBy = { hash: rep.transaction.hash, reason: rep.reason };
      onPhase({ phase: "replaced", label: tx.label, hash: rep.transaction.hash, reason: rep.reason });
    },
  });
  const rep = replacedBy as { hash: Hash; reason: string } | null;
  const finalHash = receipt.transactionHash ?? rep?.hash ?? tx.hash;
  if (rep && rep.reason !== "repriced") {
    onPhase({ phase: "cancelled", label: tx.label, hash: finalHash, block: receipt.blockNumber, message: cancelledMessage(tx.functionName, rep.reason) });
    return receipt;
  }
  if (receipt.status !== "success") {
    onPhase({ phase: "reverted", label: tx.label, hash: finalHash, block: receipt.blockNumber });
    return receipt;
  }
  onPhase({ phase: "done", label: tx.label, hash: finalHash, block: receipt.blockNumber, summary: summarizeReceipt(rt, receipt) });
  return receipt;
}

const KIND_NAMES = ["", "bauble", "snowflake", "bell", "gift", "Pepe", "light string", "star"];

/** Human sentences for this contract's events in a receipt. */
export function summarizeReceipt(rt: Runtime, receipt: Pick<TransactionReceipt, "logs">): string[] {
  const logs = parseEventLogs({ abi: rt.abi, logs: receipt.logs.filter((l) => l.address.toLowerCase() === rt.address.toLowerCase()) });
  const out: string[] = [];
  for (const l of logs as unknown as { eventName: string; args: Record<string, unknown> }[]) {
    const a = l.args;
    switch (l.eventName) {
      case "OrnamentBought":
        out.push(`Slot ${a.slot} now holds your ${KIND_NAMES[Number(a.kind)] ?? "ornament"}.${a.referrer && a.referrer !== ZERO ? ` Referrer ${String(a.referrer).slice(0, 10)}… was credited.` : " No referrer was credited."}`);
        break;
      case "WishSubmitted": out.push(`Your wish was entered for judging as wish #${a.wishId}.`); break;
      case "Claimed": out.push(`${formatEth(a.amount as bigint)} was sent to your wallet.`); break;
      case "RefundCredited": out.push(`${formatEth(a.amount as bigint)} was credited back. Claim it to withdraw.`); break;
      case "RefundingStarted": out.push("Refunds are now open."); break;
      case "ShortfallDeclared": out.push("The judge declared a shortfall."); break;
      case "Settled": out.push(`The gift pool of ${formatEth(a.amount as bigint)} was credited to ten winners.`); break;
      case "Launched": out.push("The tree launched. Sales and wishes are open."); break;
      case "DeadlineSet": out.push("Deadline saved."); break;
      case "JudgeSet": out.push("Judge saved."); break;
      case "WinnerSharesSet": out.push("Payout shares saved."); break;
      case "SettlementWindowSet": out.push("Settlement window saved."); break;
      case "FailureRuleSet": out.push("Refund rule saved."); break;
      case "JudgingPolicySet": out.push("Judging policy digest saved."); break;
      case "SlotDataSet": out.push(`Slot data v${a.version} saved.`); break;
      case "OwnershipTransferStarted": out.push(`Ownership offered to ${String(a.pendingOwner)}.`); break;
      case "OwnershipTransferred": out.push(`Ownership moved to ${String(a.newOwner)}.`); break;
      default: out.push(`${l.eventName} emitted.`);
    }
  }
  if (out.length === 0) out.push("The transaction succeeded but the contract emitted no event. The state below was read again.");
  return out;
}

// ---------------------------------------------------------------- network switching

export interface Eip1193 { request(args: { method: string; params?: unknown[] }): Promise<unknown> }

/** wallet_switchEthereumChain; on 4902 or an unknown-chain error, wallet_addEthereumChain then switch again. */
export async function switchToChain(provider: Eip1193, rt: Runtime) {
  const chainId = `0x${rt.chain.id.toString(16)}`;
  try {
    await provider.request({ method: "wallet_switchEthereumChain", params: [{ chainId }] });
  } catch (e) {
    const err = e as { code?: number; data?: { originalError?: { code?: number } }; message?: string };
    const code = err.code ?? err.data?.originalError?.code;
    const unknown = code === 4902 || /unrecognized|unknown chain|not been added|4902/i.test(err.message ?? "");
    if (!unknown || !rt.walletAddChain) throw e;
    await provider.request({ method: "wallet_addEthereumChain", params: [rt.walletAddChain] });
    await provider.request({ method: "wallet_switchEthereumChain", params: [{ chainId }] });
  }
}
