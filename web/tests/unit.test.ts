import { describe, expect, it, vi } from "vitest";
import { readFileSync } from "node:fs";
import { createHash } from "node:crypto";
import { encodeEventTopics, encodeAbiParameters, type Abi } from "viem";
import { utf8Bytes, explainError, formatEth, colorToHex, hexToColor } from "../src/lib";
import { summarizeReceipt, switchToChain } from "../src/chain";
import { chainFromNetwork, loadRuntime, type Runtime } from "../src/config";
// @ts-expect-error plain ESM build script
import { canonicalAbiHash } from "../scripts/deployment.mjs";

const abi = JSON.parse(readFileSync("public/abi/ImdChristmasTree.json", "utf8")) as Abi;
const handoff = JSON.parse(readFileSync("../deployments/handoff.json", "utf8"));
const network = JSON.parse(readFileSync("../deployments/network.json", "utf8"));
const rt: Runtime = { manifest: {} as never, chain: chainFromNetwork(network.network), address: handoff.contracts[0].address, abi, explorer: network.network.explorer, rpcUrls: network.network.rpcUrls, walletAddChain: network.walletAddChain };

describe("helpers", () => {
  it("measures wishes in UTF-8 bytes, not characters", () => {
    expect(utf8Bytes("abc")).toBe(3);
    expect(utf8Bytes("é")).toBe(2);
    expect(utf8Bytes("🎄")).toBe(4);
  });
  it("round-trips RGB colors", () => { expect(colorToHex(hexToColor("#c8102e"))).toBe("#c8102e"); expect(colorToHex(0x0000ff)).toBe("#0000ff"); });
  it("formats wei as ETH", () => { expect(formatEth(1_000_000_000_000_000n)).toBe("0.001 ETH"); expect(formatEth(0n)).toBe("0 ETH"); });
  it("explains wallet rejection and contract errors", () => {
    expect(explainError({ code: 4001, message: "User rejected" })).toMatch(/rejected/);
    expect(explainError({ name: "X", cause: { name: "ContractFunctionRevertedError", data: { errorName: "SlotTaken" } } })).toMatch(/took this slot/);
  });
});

describe("deployment binding", () => {
  it("ABI matches the handoff's canonical hash", () => { expect(canonicalAbiHash(abi)).toBe(handoff.contracts[0].abiHash); });
  it("exported manifest matches the handoff and lists every asset hash", () => {
    const m = JSON.parse(readFileSync("../dist/imd-deployment.json", "utf8"));
    expect(Object.keys(m).sort()).toEqual(["assets", "attestationHash", "chainId", "contracts", "launchId", "network", "sourceCommit", "version", "walletAddChain"].sort());
    expect([m.launchId, m.chainId, m.sourceCommit, m.attestationHash]).toEqual([handoff.launchId, handoff.chainId, handoff.sourceCommit, handoff.attestationHash]);
    expect(m.contracts).toEqual(handoff.contracts.map((c: { name: string; address: string; abiHash: string }) => ({ name: c.name, address: c.address, abiHash: c.abiHash, abiPath: `abi/${c.name}.json` })));
    expect(m.network).toEqual(network.network);
    expect(m.walletAddChain).toEqual(network.walletAddChain);
    for (const a of m.assets) expect(createHash("sha256").update(readFileSync(`../dist/${a.path}`)).digest("hex")).toBe(a.sha256);
    expect(m.assets.map((a: { path: string }) => a.path)).toContain("index.html");
  });
  it("loadRuntime refuses a manifest without the contract", async () => {
    const f = vi.fn(async () => new Response(JSON.stringify({ version: 1, contracts: [], network: network.network, chainId: 11155111 })));
    await expect(loadRuntime(f as never)).rejects.toThrow(/not in the deployment manifest/);
  });
});

describe("receipts", () => {
  it("reports the outcome from the receipt's events", () => {
    const topics = encodeEventTopics({ abi, eventName: "OrnamentBought", args: { slot: 42, buyer: "0x48E4E74fE1d0c14404cEB57B9fec5b21329C6ec9", referrer: "0x0000000000000000000000000000000000000000" } } as never);
    const data = encodeAbiParameters([{ type: "uint8" }, { type: "uint24" }, { type: "string" }], [3, 0xff0000, "hi"]);
    const out = summarizeReceipt(rt, { logs: [{ address: rt.address, topics, data } as never] });
    expect(out[0]).toMatch(/Slot 42 now holds your bell/);
  });
  it("says so when a successful transaction emitted nothing", () => {
    expect(summarizeReceipt(rt, { logs: [] })[0]).toMatch(/no event/);
  });
});

describe("switch chain", () => {
  it("adds the chain with walletAddChain after a 4902 and switches again", async () => {
    const calls: string[] = [];
    let added = false;
    const provider = { request: async ({ method, params }: { method: string; params?: unknown[] }) => {
      calls.push(method);
      if (method === "wallet_switchEthereumChain" && !added) throw Object.assign(new Error("Unrecognized chain"), { code: 4902 });
      if (method === "wallet_addEthereumChain") { expect(params![0]).toEqual(network.walletAddChain); added = true; }
      return null;
    } };
    await switchToChain(provider, rt);
    expect(calls).toEqual(["wallet_switchEthereumChain", "wallet_addEthereumChain", "wallet_switchEthereumChain"]);
  });
  it("does not add the chain when the user rejects the switch", async () => {
    const provider = { request: async () => { throw Object.assign(new Error("rejected"), { code: 4001 }); } };
    await expect(switchToChain(provider, rt)).rejects.toMatchObject({ code: 4001 });
  });
});
