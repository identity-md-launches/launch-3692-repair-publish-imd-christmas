import { sha256Hex } from "../lib";

export interface SlotFile {
  format: "imd-christmas-tree-slots";
  version: number;
  count: number;
  model: { sourceSha256: string; lods: { path: string; sha256: string }[] };
  convention: Record<string, string>;
  fields: string[];
  /** [contactX, contactY, contactZ, x, y, z, rotX, rotY, rotZ] per slot ID */
  slots: number[][];
}
export interface LoadedSlots { file: SlotFile; sha256: string }

/** Fetch the slot file and hash its exact bytes; the digest is compared with the contract's slotData. */
export async function loadSlots(url: string, fetcher: typeof fetch = fetch): Promise<LoadedSlots> {
  const res = await fetcher(url);
  if (!res.ok) throw new Error(`Slot file could not be loaded (${res.status})`);
  const bytes = await res.arrayBuffer();
  const file = JSON.parse(new TextDecoder().decode(bytes)) as SlotFile;
  if (file.format !== "imd-christmas-tree-slots" || file.slots.length !== file.count || file.count !== 10000) throw new Error("Slot file is malformed");
  return { file, sha256: await sha256Hex(bytes) };
}

/** Fixture ornaments for the clearly labelled performance fixtures (#fixture=0|100|10000). */
export function fixtureOrnaments(n: number) {
  const out: { slot: number; kind: number; color: number; owner: `0x${string}`; wish: string }[] = [];
  const palette = [0xc8102e, 0xffd36b, 0x0f8a5f, 0xf5f1e6, 0x1f5fbf, 0xb8860b, 0x7b2cbf];
  const step = n >= 10000 ? 1 : Math.max(1, Math.floor(10000 / Math.max(1, n)));
  for (let i = 0; i < n; i++) {
    const slot = (i * step) % 10000;
    out.push({ slot, kind: (i % 7) + 1, color: palette[(i * 3) % palette.length], owner: "0x000000000000000000000000000000000000f1c7", wish: `Fixture wish ${i}` });
  }
  return out;
}

/** Radius of the picking sphere around each slot's ornament centre (model units). */
export const PICK_RADIUS = 0.036;

/**
 * Slot picking shared by every view distance: a ray is tested against a sphere at each candidate
 * slot's ornament centre from the slot file, never against the LOD render meshes, so the same ray
 * resolves to the same slot whichever ornament or tree LOD is drawn. Among the spheres the ray
 * enters within one diameter of the first entry, the slot whose centre lies closest to the ray wins.
 */
export function pickSlot(
  origin: readonly [number, number, number], dir: readonly [number, number, number],
  slots: readonly (readonly number[])[], candidates: Iterable<number>, radius = PICK_RADIUS,
): number | null {
  const len = Math.hypot(dir[0], dir[1], dir[2]) || 1;
  const dx = dir[0] / len, dy = dir[1] / len, dz = dir[2] / len, r2 = radius * radius;
  const hits: { slot: number; t: number; d2: number }[] = [];
  for (const id of candidates) {
    const s = slots[id]; if (!s) continue;
    const ox = s[3] - origin[0], oy = s[4] - origin[1], oz = s[5] - origin[2];
    const along = ox * dx + oy * dy + oz * dz;
    const d2 = ox * ox + oy * oy + oz * oz - along * along;
    if (d2 > r2 || along < 0) continue;
    hits.push({ slot: id, t: along - Math.sqrt(r2 - d2), d2 });
  }
  if (!hits.length) return null;
  const first = Math.min(...hits.map((h) => h.t));
  let best = null as { slot: number; d2: number } | null;
  for (const h of hits) if (h.t <= first + 2 * radius && (!best || h.d2 < best.d2 || (h.d2 === best.d2 && h.slot < best.slot))) best = h;
  return best!.slot;
}

/** Parse the slot field: an integer 0-9999 written in digits, else null. */
export function parseSlot(text: string): number | null {
  const t = text.trim();
  if (!/^\d{1,4}$/.test(t)) return null;
  const n = Number(t);
  return n >= 0 && n < 10000 ? n : null;
}
