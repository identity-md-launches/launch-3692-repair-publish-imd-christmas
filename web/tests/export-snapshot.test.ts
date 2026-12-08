// The Swarm export reads exactly the confirmed block named by its hash (EIP-1898, requireCanonical)
// and refuses a block that was replaced at the same height.
import { describe, expect, it } from "vitest";
import { readFileSync } from "node:fs";
import { decodeFunctionData, encodeFunctionResult, type Abi, type Hash, type PublicClient } from "viem";
import { BlockChangedError, readWishes } from "../src/chain";
import type { Runtime } from "../src/config";

const abi = JSON.parse(readFileSync("public/abi/ImdChristmasTree.json", "utf8")) as Abi;
const rt = { address: "0xfb0c33907d902e7cc49fad5ce36b2ebc95072d6f", abi } as unknown as Runtime;
const AA = `0x${"aa".repeat(32)}` as Hash, BB = `0x${"bb".repeat(32)}` as Hash;
const AUTHOR = "0x1111111111111111111111111111111111111111";

/** A node whose canonical block at the height is `canonical()`; it refuses other hashes unless `honor` is false. */
function fakeClient(opts: { canonical: () => Hash; honor: boolean; text: () => string; onPage?: () => void; nullForUnknown?: boolean }) {
  const tags: unknown[] = [];
  const client = {
    async request({ method, params }: { method: string; params: [{ data: `0x${string}` }, { blockHash: Hash; requireCanonical: boolean }] }) {
      expect(method).toBe("eth_call");
      const [tx, tag] = params;
      tags.push(tag);
      const { functionName } = decodeFunctionData({ abi, data: tx.data });
      if (functionName === "wishesPage") opts.onPage?.();
      if (opts.honor && tag.blockHash !== opts.canonical()) {
        if (opts.nullForUnknown) return null;
        throw Object.assign(new Error(`block not found: canonical hash ${tag.blockHash}`), { code: -32001 });
      }
      const result: Record<string, unknown> = {
        deadline: 100n, judgingPolicySha256: `0x${"cd".repeat(32)}`, judgingPolicyURI: "", wishCount: 1n,
        wishesPage: [{ author: AUTHOR, wish: opts.text() }],
      };
      return encodeFunctionResult({ abi, functionName, result: result[functionName] } as never);
    },
    async getBlock() { return { hash: opts.canonical(), timestamp: 200n }; },
  };
  return { client: client as unknown as PublicClient, tags };
}

describe("wish export snapshot", () => {
  it("reads the count, every page and the policy at {blockHash, requireCanonical: true}", async () => {
    const { client, tags } = fakeClient({ canonical: () => AA, honor: true, text: () => "Warm coats for everyone" });
    const s = await readWishes(client, rt, { number: 12288771n, hash: AA });
    expect(s.blockHash).toBe(AA);
    expect(s.wishes).toEqual([{ id: 0, author: AUTHOR, wish: "Warm coats for everyone" }]);
    expect([s.deadline, s.blockTime]).toEqual([100n, 200n]); // the timestamp comes from the same canonical block
    expect(tags.length).toBe(5);
    for (const t of tags) expect(t).toEqual({ blockHash: AA, requireCanonical: true });
  });

  for (const v of [
    { name: "a node that refuses the stale hash", honor: true },
    { name: "a node that answers null for an unknown hash", honor: true, nullForUnknown: true },
    { name: "a node that ignores the hash and serves the replacement", honor: false },
  ]) {
    it(`aborts with BlockChangedError when the block is replaced mid-export: ${v.name}`, async () => {
      let canon = AA;
      const { client } = fakeClient({ canonical: () => canon, honor: v.honor, nullForUnknown: v.nullForUnknown, text: () => (canon === BB ? "Fork B: Warm coats for everyone" : "Warm coats for everyone"), onPage: () => { canon = BB; } });
      const p = readWishes(client, rt, { number: 12288771n, hash: AA });
      await expect(p).rejects.toBeInstanceOf(BlockChangedError);
      await expect(p).rejects.toThrow("The confirmed block changed. Refresh and download again.");
    });
  }
});
