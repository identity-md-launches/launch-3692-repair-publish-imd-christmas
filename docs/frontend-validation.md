# Frontend validation: repair release (job 8fd21b90-cc65-412b-b023-3af35a3392de)

Base: `identity-md-launches/goal-3691-repair-imd-christmas-tree@da4be899be55e109c49917fb83a29fdb63377afe`.
Old site: https://imd-christmas-tree-hang-an-ornam.imd.site/ (its live CSP, copied below, is the one tested).

## Delivery

- Export: `dist/` at the repository root (18 files, 3,182,402 bytes, manifest `dist/imd-deployment.json`
  lists each file's SHA-256 with the handoff's launch ID, chain, source commit, attestation and ABI hash).
- URL and CID: not available from this run. Publication is done by IMD after the job; this run did not
  publish (the old site's CID was `bafybeihrr76wpv4kekksr2ducquuewkgm3g3ujr6ye7bozzb5mdziwhc2u`).
  The final HTTPS build could therefore only be tested from a local server sending the host's CSP header.
- Release commit: the commit that adds this file (see `git log`).
- ABI provenance: `deployments/abi/ImdChristmasTree.json` unchanged from the base commit; canonical keccak
  equals handoff `abiHash` `7ac76394571a8564e821682a0bc65d562371b24b491bc5788d8ab7f42aa7fe02`, enforced by
  `web/scripts/deployment.mjs` at build and by `tests/unit.test.ts`. Handoff source commit
  `24fbec684328a125d429c4deaab18f66a049dbdc`; contract `0xfb0c33907d902e7cc49fad5ce36b2ebc95072d6f`; deployed
  code is 12,515 bytes at block 12294095 (live read).
- slots-v1.json: byte-identical, SHA-256 `e8b16598…adec7` (test-enforced).

## Legacy terms read from Sepolia (live read-only, block 12294095)

owner = feeBeneficiary = `0x48E4E74fE1d0c14404cEB57B9fec5b21329C6ec9`; pendingOwner, judge = zero;
launched false; deadline 0; settlementWindow 0; failureRuleConfigured false; judgingPolicySha256 zero;
URI empty; slotData (0, zero); outcome Pending; refundsAvailable false; treasury 0; totalClaimable 0;
ornaments 0; wishes 0; winner shares all 0; prices 0.001/0.002/0.003/0.005/0.008/0.012/0.020 ETH.
The site shows each unset value explicitly and the sales gate as eight unmet checks.

## What changed

- Assets: the KTX2/Basis path (KTX2Loader, `./basis/` transcoder, ktx2-encoder) is removed. LODs are
  meshopt glTF + .bin with three external same-origin WebP textures shared by both LODs (needle alpha kept):
  1,0 MB total versus 1.87 MB before.
- Scene: courtyard (stone plaza and paths, brass inlays, snow-edged beds, 40 lanterns, benches, gifts,
  forest, village, hills, stars, moon on all sides), warm twinkling fairy lights, subtle bloom, ten frogs in
  five loops, Front/Side/Rear/Close views, whole-tree framing fitted to the free canvas area, pause when the
  tab is hidden.
- App: `?fixture=0|100|10000` isolated views (no chain reads, no wallet, writes off, rendered count shown);
  contingent refund and refundable-now per wallet; treasury, total claimable, their sum and the contract
  balance at one block; sales gate; legacy single-policy limitation; activation disabled; asset and
  software notices page.

## Commands and results (this machine)

| Command | Result |
|---|---|
| `npm ci` (web) | ok |
| `node scripts/build-assets.mjs` | ok; lod0.bin 465,880 B, lod1.bin 359,240 B, needles.webp 94,332 B, bark 16,952 B, normal 38,284 B |
| `npm run build` | ok; tsc clean; three chunk 684 kB, vendor 636 kB, app 81 kB |
| `npm run typecheck` | ok |
| `npx vitest run` | 4 files, 28 tests passed (LOD branch contact: 0 misses of 10,000 in both LODs; picking; cancellation; manifest binding) |
| `node .imd/reads/skills/design-critic/scripts/taste.mjs --out test/scratch/taste` | 16/16 checks passed (render, layout, targets, contrast, casing, tracking, eyebrows, type-sizes 3, type-faces 2 families / 3 weights, glyphs, slogans, repetition, copy-budget 13 words at 390, chrome, motion, share) |
| Browser script (Playwright Chromium, local server with the host CSP header) | see below |

## Browser evidence

All of it is **software-GPU** (Chromium with SwiftShader) against a **local** server sending the host CSP.
The wallet is a **mocked** EIP-6963 provider. Contract reads are **live read-only** Sepolia calls.
No **real-device** test was possible.

| Check | Desktop 1440×900 | Mobile 390×844 |
|---|---|---|
| CSP violations / console errors / failed requests | 0 / 0 / 0 in every run | 0 / 0 / 0 |
| Texture and model loads | 3 WebP, 2 .gltf, 2 .bin, all 200 | same |
| `?fixture=0` rendered count, draw calls, triangles, frame time | 0, 193, 107k, 325 ms | 0, 82, 74k, 125 ms |
| `?fixture=100` | 100, 200, 132k, 343 ms | 100, 89, 80k, 78 ms |
| `?fixture=10000` | 10,000, 200, 2.6M, 434 ms | 10,000, 89, 646k, 185 ms |
| Buy disabled and no Connect control in fixtures | yes | yes |
| Picking in `?fixture=10000` (click at projected slot) | Slot 3258 card opened | Slot 3258 card opened |
| Horizontal overflow | none | none |
| Connect sheet rows | Mock Wallet, Coinbase Wallet | same |
| Connect on chain 1, then Switch to Sepolia | "Switch to Sepolia" then `0x1111…1111 · Disconnect` | same |
| Account change / chain change events | header follows to `0x2222…`; back to "Switch to Sepolia" | same |
| Account tab | contingent refund 0 ETH, refundable now 0 ETH at a stated block | same |
| Rules tab | 8 unmet gate checks, "Not set (0)", "Not set (zero address)", "Not set (all ten are 0)" | same |
| Reload | renders again, no errors; mock wallet does not persist permission so it shows Connect | same |
| Frog feet (min y, ground 0.012) | walkers −0.012, lantern −0.009–0.011, arrangers −0.009–0.011, dancers airborne on hops, readers seated on the bench at 0.363 | similar |
| Reduced motion | autoRotate off, frogs still | — |
| Views Front/Side/Rear/Close | screenshots taken; whole tree and star framed in Front/Side/Rear | whole tree and star above the panel |

Frame times are SwiftShader numbers and say nothing about a real GPU. Draw calls (about 200 desktop,
89 mobile at LOD1) and triangles are the meaningful figures.

## Better Interface review

Coverage: the six domains (accessibility, layout, writing, typography, colours, UI) were applied while
building and reviewed on the final source and the screenshots above.

Findings fixed:
- `web/src/styles.css` `.tabs`: tab row collapsed to zero height in the fixed panel (seen in the first
  desktop screenshot); fixed with `.panel > * { flex-shrink: 0 }`.
- `web/src/App.tsx` obstruction effect: on phones the fixture banner hid the star; overlays now count as
  header when fitting the camera.
- Mobile first screen: Buy was at the bottom edge; the duplicate rendered line is hidden under 760 px.
- Writing: the long split paragraph on the Hang tab became one short line; the full rules moved to Rules.
- Unset values were shown as "Not set" or blanks; they now say what the contract holds ("Not set (0)").
- Colour is never the only signal: gate marks carry "Met"/"Not met" text.

Remaining limitations: rendered checks were made in Chromium only (no WebKit run), at two viewports, with
a software GPU; contrast was measured by the taste probe on DOM text only, not on text over the 3D scene.

## Blockers and limits

- URL/CID: assigned at publication by IMD, after this job.
- Launch: intentionally not offered; the owner must set and freeze terms on chain (all unset today).
- No real-device or hardware-GPU measurement; no WebKit run.
