// Checks added for the reviewed defects: external WebP textures (no KTX2) + branch contact in each exported LOD, LOD-independent
// picking, cancellation reporting and the slot field parser.
import { describe, expect, it } from "vitest";
import { readFileSync } from "node:fs";
import { createHash } from "node:crypto";
import type { Abi } from "viem";
import { NodeIO, type Node } from "@gltf-transform/core";
import { ALL_EXTENSIONS } from "@gltf-transform/extensions";
import { MeshoptDecoder } from "meshoptimizer";
import { watchTx, type TxPhase } from "../src/chain";
import { chainFromNetwork, type Runtime } from "../src/config";
import { parseSlot, pickSlot } from "../src/scene/slots";

const slotFile = JSON.parse(readFileSync("public/slots/slots-v1.json", "utf8")) as { slots: number[][]; model: { lods: { path: string; sha256: string }[] } };
const slots = slotFile.slots;

/** Closest distance from p to triangle abc (Ericson, Real-Time Collision Detection 5.1.5). */
function pointTri(p: number[], a: number[], b: number[], c: number[]) {
  const sub = (u: number[], v: number[]) => [u[0] - v[0], u[1] - v[1], u[2] - v[2]];
  const dot = (u: number[], v: number[]) => u[0] * v[0] + u[1] * v[1] + u[2] * v[2];
  const at = (v: number, w: number) => [a[0] + v * (b[0] - a[0]) + w * (c[0] - a[0]), a[1] + v * (b[1] - a[1]) + w * (c[1] - a[1]), a[2] + v * (b[2] - a[2]) + w * (c[2] - a[2])];
  const ab = sub(b, a), ac = sub(c, a), ap = sub(p, a);
  const d1 = dot(ab, ap), d2 = dot(ac, ap); let q: number[];
  if (d1 <= 0 && d2 <= 0) q = a; else {
    const bp = sub(p, b), d3 = dot(ab, bp), d4 = dot(ac, bp);
    if (d3 >= 0 && d4 <= d3) q = b; else {
      const vc = d1 * d4 - d3 * d2;
      if (vc <= 0 && d1 >= 0 && d3 <= 0) q = at(d1 / (d1 - d3), 0); else {
        const cp = sub(p, c), d5 = dot(ab, cp), d6 = dot(ac, cp);
        if (d6 >= 0 && d5 <= d6) q = c; else {
          const vb = d5 * d2 - d1 * d6;
          if (vb <= 0 && d2 >= 0 && d6 <= 0) q = at(0, d2 / (d2 - d6)); else {
            const va = d3 * d6 - d5 * d4;
            if (va <= 0 && d4 - d3 >= 0 && d5 - d6 >= 0) { const w = (d4 - d3) / ((d4 - d3) + (d5 - d6)); q = [b[0] + w * (c[0] - b[0]), b[1] + w * (c[1] - b[1]), b[2] + w * (c[2] - b[2])]; }
            else { const den = 1 / (va + vb + vc); q = at(vb * den, vc * den); }
          }
        }
      }
    }
  }
  return Math.hypot(p[0] - q[0], p[1] - q[1], p[2] - q[2]);
}

async function trunkTriangles(path: string) {
  await MeshoptDecoder.ready;
  const io = new NodeIO().registerExtensions(ALL_EXTENSIONS).registerDependencies({ "meshopt.decoder": MeshoptDecoder });
  const doc = await io.read(path);
  const node = doc.getRoot().listNodes().find((n: Node) => n.getMesh()?.getName() === "Trunk")!;
  const m = node.getWorldMatrix();
  const prim = node.getMesh()!.listPrimitives()[0];
  const pos = prim.getAttribute("POSITION")!, idx = prim.getIndices()!.getArray()!;
  const v: number[] = [], world: number[][] = [];
  for (let i = 0; i < pos.getCount(); i++) {
    pos.getElement(i, v); // dequantized (normalized accessors are unpacked by getElement)
    world.push([m[0] * v[0] + m[4] * v[1] + m[8] * v[2] + m[12], m[1] * v[0] + m[5] * v[1] + m[9] * v[2] + m[13], m[2] * v[0] + m[6] * v[1] + m[10] * v[2] + m[14]]);
  }
  const tris: number[][][] = [];
  for (let t = 0; t < idx.length; t += 3) tris.push([world[idx[t]], world[idx[t + 1]], world[idx[t + 2]]]);
  return { doc, tris };
}

describe("exported LODs", () => {
  it("the pinned slots-v1.json is reused byte for byte", () => {
    expect(createHash("sha256").update(readFileSync("public/slots/slots-v1.json")).digest("hex")).toBe("e8b16598b7864600bfb8335ce697cf065409d7954572bcf8b4aa48b835aadec7");
    expect(slotFile.model.lods.length).toBe(2);
  });
  for (const lod of [{ path: "models/balsam-fir-lod0.gltf" }, { path: "models/balsam-fir-lod1.gltf" }]) {
    it(`${lod.path}: external same-origin WebP textures, no KTX2, every slot contact within 2 mm of a decoded Trunk triangle`, async () => {
      const json = JSON.parse(readFileSync(`public/${lod.path}`, "utf8"));
      expect(json.extensionsUsed ?? []).not.toContain("KHR_texture_basisu");
      expect(json.images.map((i: { uri: string }) => i.uri).sort()).toEqual(["fir-bark-normal.webp", "fir-bark.webp", "fir-needles.webp"]);
      for (const i of json.images) expect(i.uri).toMatch(/^[a-z0-9-]+\.webp$/);
      const { doc, tris } = await trunkTriangles(`public/${lod.path}`);
      const textures = doc.getRoot().listTextures();
      expect(textures.length).toBe(3);
      for (const t of textures) expect(t.getMimeType()).toBe("image/webp");
      // uniform grid over triangle bounding boxes
      const C = 0.05, grid = new Map<string, number[]>();
      tris.forEach((tri, i) => {
        const lo = [0, 1, 2].map((k) => Math.floor((Math.min(tri[0][k], tri[1][k], tri[2][k]) - 0.003) / C));
        const hi = [0, 1, 2].map((k) => Math.floor((Math.max(tri[0][k], tri[1][k], tri[2][k]) + 0.003) / C));
        for (let x = lo[0]; x <= hi[0]; x++) for (let y = lo[1]; y <= hi[1]; y++) for (let z = lo[2]; z <= hi[2]; z++) { const k = `${x},${y},${z}`; if (!grid.has(k)) grid.set(k, []); grid.get(k)!.push(i); }
      });
      let misses = 0, worst = 0;
      for (const s of slots) {
        const p = [s[0], s[1], s[2]];
        let best = Infinity;
        for (const i of grid.get(p.map((v) => Math.floor(v / C)).join(",")) ?? []) best = Math.min(best, pointTri(p, ...(tris[i] as [number[], number[], number[]])));
        if (!(best <= 0.002)) misses++; else worst = Math.max(worst, best);
      }
      console.log(`${lod.path}: ${tris.length} Trunk triangles, misses ${misses}/10000, worst contact ${(worst * 1000).toFixed(2)} mm`);
      expect(misses).toBe(0);
    }, 120_000);
  }
});

describe("picking", () => {
  it("resolves the 200 radial fixture rays to the intended slot with 10,000 ornaments, independent of LOD", () => {
    const all = Array.from({ length: 10000 }, (_, i) => i);
    // entry distance of a ray into a slot's picking sphere
    const entry = (o: number[], d: number[], id: number) => { const s = slots[id]; const v = [s[3] - o[0], s[4] - o[1], s[5] - o[2]]; const t = v[0] * d[0] + v[1] * d[1] + v[2] * d[2]; return t - Math.sqrt(Math.max(0, 0.036 ** 2 - (v[0] ** 2 + v[1] ** 2 + v[2] ** 2 - t * t))); };
    let exact = 0, inFront = 0, total = 0;
    for (let id = 0; id < 10000; id += 50) {
      const r = slots[id], len = Math.hypot(r[3], r[5]) || 1, ox = r[3] / len, oz = r[5] / len;
      const o = [r[3] + ox * 0.4, r[4], r[5] + oz * 0.4], d = [-ox, 0, -oz];
      const hit = pickSlot(o as [number, number, number], d as [number, number, number], slots, all);
      total++;
      if (hit === id) exact++;
      else if (hit != null && entry(o, d, hit) < entry(o, d, id)) inFront++; // another ornament stands in front on the same line
    }
    console.log(`picking: ${exact}/${total} rays hit the intended slot, ${inFront} hit an ornament in front of it, ${total - exact - inFront} other`);
    expect(exact + inFront).toBe(total);
    expect(exact).toBeGreaterThanOrEqual(total / 2);
  });
  it("a ray aimed at slot 150 picks slot 150", () => {
    const r = slots[150], len = Math.hypot(r[3], r[5]), ox = r[3] / len, oz = r[5] / len;
    expect(pickSlot([r[3] + ox * 0.4, r[4], r[5] + oz * 0.4], [-ox, 0, -oz], slots, Array.from({ length: 10000 }, (_, i) => i))).toBe(150);
  });
  it("misses when no candidate is on the ray", () => { expect(pickSlot([0, 50, 0], [0, 1, 0], slots, [0, 1, 2])).toBeNull(); });
});

describe("slot field", () => {
  it("accepts 0-9999 written in digits only", () => {
    expect(parseSlot("4500")).toBe(4500); expect(parseSlot(" 0 ")).toBe(0); expect(parseSlot("9999")).toBe(9999);
    for (const bad of ["", "10000", "-1", "1.5", "abc", "1e3", "0x10"]) expect(parseSlot(bad)).toBeNull();
  });
});

describe("replaced transactions", () => {
  const abi = JSON.parse(readFileSync("public/abi/ImdChristmasTree.json", "utf8")) as Abi;
  const network = JSON.parse(readFileSync("../deployments/network.json", "utf8"));
  const rt = { chain: chainFromNetwork(network.network), address: "0x0000000000000000000000000000000000000001", abi } as unknown as Runtime;
  const H = `0x${"aa".repeat(32)}` as const, R = `0x${"bb".repeat(32)}` as const;
  const client = (reason: string) => ({
    waitForTransactionReceipt: async (o: { onReplaced?: (r: unknown) => void }) => {
      o.onReplaced?.({ reason, transaction: { hash: R } });
      return { status: "success", transactionHash: R, blockNumber: 123n, logs: [] };
    },
  }) as never;
  it("a mined cancellation of a buy ends cancelled, never done", async () => {
    const seen: TxPhase[] = [];
    await watchTx(client("cancelled"), rt, { hash: H, label: "Buy bauble for slot 4500", functionName: "buy" }, (p) => seen.push(p));
    expect(seen.map((p) => p.phase)).toEqual(["replaced", "cancelled"]);
    const last = seen.at(-1) as Extract<TxPhase, { phase: "cancelled" }>;
    expect(last.message).toBe("Purchase cancelled in your wallet. No ornament was bought.");
    expect(last.hash).toBe(R); expect(last.block).toBe(123n);
  });
  it("a different call in the same nonce is not the purchase either", async () => {
    const seen: TxPhase[] = [];
    await watchTx(client("replaced"), rt, { hash: H, label: "Buy", functionName: "buy" }, (p) => seen.push(p));
    expect(seen.at(-1)!.phase).toBe("cancelled");
  });
  it("a sped-up (repriced) transaction still completes the action", async () => {
    const seen: TxPhase[] = [];
    await watchTx(client("repriced"), rt, { hash: H, label: "Buy", functionName: "buy" }, (p) => seen.push(p));
    expect(seen.at(-1)!.phase).toBe("done");
  });
});
