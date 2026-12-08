// Builds the bundled 3D assets from the pinned Balsam Fir source.
//   node scripts/build-assets.mjs
// Input:  assets-src/balsam-fir.glb ("Balsam Fir" by vinish.dev, CC BY 4.0), SHA-256 checked below.
// Output: public/models/balsam-fir-lod0.gltf + .bin   full geometry, meshopt-compressed (EXT_meshopt_compression)
//         public/models/balsam-fir-lod1.gltf + .bin   distant-view LOD: needles and cones simplified, the woody
//                                                     Trunk mesh (branches the slots hang on) kept unsimplified
//         public/models/fir-bark.webp, fir-bark-normal.webp, fir-needles.webp
//                                                     external same-origin WebP textures shared by both LODs
//                                                     (needles keep their alpha cut-out channel)
// No KTX2 / Basis Universal: textures are plain WebP, decoded by the browser's image decoder, so the page
// needs no transcoder download or WebAssembly compile for textures.
//
// public/slots/slots-v1.json is NOT rebuilt here. It is the pinned slot file (sha256
// e8b16598b7864600bfb8335ce697cf065409d7954572bcf8b4aa48b835aadec7) and is reused byte for byte; its slot
// positions come from the unchanged Trunk geometry of the same source file. Its `model.lods` digests name
// the legacy KTX2 LOD files it was generated with. Run `node scripts/build-assets.mjs --check-slots` to
// confirm the file is still the pinned one.
import { createHash } from "node:crypto";
import { mkdir, readFile, rm } from "node:fs/promises";
import { NodeIO } from "@gltf-transform/core";
import { ALL_EXTENSIONS } from "@gltf-transform/extensions";
import { meshopt, simplifyPrimitive, weldPrimitive, dedup, prune } from "@gltf-transform/functions";
import { MeshoptEncoder, MeshoptSimplifier } from "meshoptimizer";
import sharp from "sharp";

const SOURCE = "assets-src/balsam-fir.glb";
const SOURCE_SHA256 = "a0609f002e1603427765f3948b9fc891d5df4b16503a56df71ca4171d1b558b8";
const SLOTS_SHA256 = "e8b16598b7864600bfb8335ce697cf065409d7954572bcf8b4aa48b835aadec7";
const sha = (b) => createHash("sha256").update(b).digest("hex");

const slotBytes = await readFile("public/slots/slots-v1.json");
if (sha(slotBytes) !== SLOTS_SHA256) throw new Error("public/slots/slots-v1.json is not the pinned slot file");
if (process.argv.includes("--check-slots")) { console.log("slots-v1.json matches the pinned digest"); process.exit(0); }

const src = await readFile(SOURCE);
if (sha(src) !== SOURCE_SHA256 || src.length !== 1352012) throw new Error("balsam-fir.glb does not match the pinned digest");
await MeshoptEncoder.ready;
await MeshoptSimplifier.ready;
const io = new NodeIO().registerExtensions(ALL_EXTENSIONS).registerDependencies({ "meshopt.encoder": MeshoptEncoder });

/** Texture name in the source -> [output file, sharp WebP options]. */
const TEXTURES = {
  firBark: ["fir-bark.webp", { quality: 82, effort: 6 }],
  firBark_normal: ["fir-bark-normal.webp", { quality: 90, effort: 6 }],
  // needle colour + alpha cut-out: alpha kept at full quality so the cut-out edges stay clean
  firNeedles: ["fir-needles.webp", { quality: 86, alphaQuality: 100, effort: 6 }],
};

async function writeLod(ratio, name) {
  const doc = await io.readBinary(new Uint8Array(src));
  doc.getRoot().getAsset().extras = {
    ...doc.getRoot().getAsset().extras,
    modifiedBy: "IMD Christmas Tree scripts/build-assets.mjs",
    modifications: ratio < 1 ? "meshopt compression, foliage simplified for distance, textures re-encoded to WebP" : "meshopt compression, textures re-encoded to WebP",
  };
  if (ratio < 1) {
    // Only foliage and cones are simplified. The Trunk mesh carries the branches every slot hangs on,
    // so it stays identical in both LODs (branch contact and picking are the same at every distance).
    for (const mesh of doc.getRoot().listMeshes()) {
      if (mesh.getName() === "Trunk") continue;
      for (const prim of mesh.listPrimitives()) { weldPrimitive(prim); simplifyPrimitive(prim, { simplifier: MeshoptSimplifier, ratio, error: 0.004, lockBorder: true }); }
    }
  }
  for (const t of doc.getRoot().listTextures()) {
    const spec = TEXTURES[t.getName()];
    if (!spec) throw new Error(`unexpected texture ${t.getName()}`);
    const webp = await sharp(Buffer.from(t.getImage())).webp(spec[1]).toBuffer();
    t.setImage(new Uint8Array(webp)).setMimeType("image/webp").setURI(spec[0]);
  }
  await doc.transform(dedup(), prune(), meshopt({ encoder: MeshoptEncoder, level: "medium" }));
  doc.getRoot().listBuffers().forEach((b) => b.setURI(`${name}.bin`));
  await io.write(`public/models/${name}.gltf`, doc);
}

await rm("public/models", { recursive: true, force: true });
await mkdir("public/models", { recursive: true });
await writeLod(1, "balsam-fir-lod0");
await writeLod(0.35, "balsam-fir-lod1");

const { readdir } = await import("node:fs/promises");
const out = {};
for (const f of (await readdir("public/models")).sort()) { const b = await readFile(`public/models/${f}`); out[f] = { bytes: b.length, sha256: sha(b) }; }
console.log(JSON.stringify(out, null, 1));
