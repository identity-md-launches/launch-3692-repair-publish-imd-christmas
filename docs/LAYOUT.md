# IMD Christmas Tree trunk layout

The imported site and contract are from the latest published frontend repository commit, [c70d1ea9e5600008d8c06ba3ac62a03c170f699b](https://github.com/identity-md-launches/launch-3684-workflow-frontend-stage-context/tree/c70d1ea9e5600008d8c06ba3ac62a03c170f699b). The Sepolia deployment was built from contract-stage commit [24fbec684328a125d429c4deaab18f66a049dbdc](https://github.com/identity-md-launches/launch-3683-workflow-contract-stage-context/tree/24fbec684328a125d429c4deaab18f66a049dbdc). Its Solidity source is byte-identical to the frontend repository copy.

## Scene and assets

| File | Responsibility |
| --- | --- |
| `web/src/scene/TreeScene.ts` | Owns the scene, camera, OrbitControls, lighting, bloom, snow, gifts, topper and horizontal snow ground. `loadTree` attaches the two fir levels at distances 0 and 22. `setOrnaments` batches confirmed ornaments by kind into near and far instanced meshes. The marker layer is also instanced. `pickAt` builds a ray in camera space with Raycaster and resolves it against slot coordinates independently of ornament LOD. |
| `web/src/scene/slots.ts` | Reads the slots and resolves picks against their centres, including the tie-break for clustered slots. The zero-based array index is the contract slot ID. |
| `web/public/slots/slots-v1.json` | Version 1 slot data for IDs 0–9999, ordered from the top of the tree down. Each record contains branch contact XYZ, ornament centre XYZ and Euler XYZ rotation in radians. The distributed bytes are used for the slot commitment. |
| `web/scripts/build-assets.mjs` | Generates both compressed GLBs and derives the numbered slots from the pinned `web/assets-src/balsam-fir.glb` using a seeded sampler on trunk and branch triangles. Asset rebuilds can change the slot commitment. |
| `web/public/models/balsam-fir-lod0.glb`, `web/public/models/balsam-fir-lod1.glb` | Near and far variants of Balsam Fir by vinish.dev, CC BY 4.0. Geometry uses meshopt and textures use KTX2/Basis. The woody mesh is preserved in both LODs. |
| `web/src/config.ts`, `web/src/App.tsx` | Configuration defines relative model and slot URLs and attribution. The app creates the scene, loads its assets, applies confirmed ornaments and handles slot focus and selection. |
| `web/vite.config.ts` | Bundles dependencies locally and copies the Basis JS and WASM from Three.js to the same-origin `basis/` directory. `TreeScene.loadTree` connects KTX2Loader and MeshoptDecoder to GLTFLoader. |
| `web/src/styles.css` | Sizes the canvas and overlay UI, including the mobile panel. |

The scene uses metres and Three.js right-handed coordinates. +Y is up, X and Z span the ground at Y = 0, and the initial view looks toward the tree from +Z. The fir base is at the origin and the model height is 10.69 m. The initial perspective camera and Reset View use position `(0, 6.2, 17)` and target `(0, 5, 0)`. Vertical field of view is 42°, with clipping planes at 0.05 and 200 m. Slot focus can offset the projection to account for the UI.

## Contract, site and hosting

| File | Responsibility |
| --- | --- |
| `src/ImdChristmasTree.sol` | Slot IDs, prices, wishes, referrals, claims, launch configuration and onchain settlement and refund logic. |
| `foundry.toml`, `remappings.txt`, `lib/forge-std/` | Solidity 0.8.30 with optimization enabled at 200 runs, Cancun target and metadata bytecode hash disabled. Forge Standard Library v1.9.7 is vendored as ordinary files with its licenses. |
| `test/` and `script/` | Solidity tests are in `test/`. `script/` is Foundry's default script path. The original source includes no deployment scripts, so this path has no tracked files. |
| `launch.json` | Original contract launch descriptor with the owner supplied by the deployment workflow. |
| `deployments/handoff.json`, `deployments/network.json`, `deployments/abi/ImdChristmasTree.json` | Original Sepolia deployment evidence, network configuration and raw ABI. The site serves a byte-identical ABI from `web/public/abi/ImdChristmasTree.json`. |
| `web/scripts/deployment.mjs`, `web/scripts/emit-manifest.mjs` | Read the handoff and chain configuration, validate the ABI hash and write the runtime manifest and build asset hashes. |
| `web/src/main.tsx`, `web/src/config.ts` | Load the runtime manifest and configure React, chain clients and wallet providers. |
| `web/src/wallet/wagmi.ts`, `ConnectSheet.tsx`, `open-in.ts`, `wallet-icons.ts` (all under `web/src/wallet/`) | Wagmi connectors and RPC transports, wallet picker, mobile wallet links and built-in wallet icons. |
| `web/src/chain.ts`, `web/src/App.tsx` | Viem contract reads and confirmed snapshots are in `chain.ts`. Connection status, chain switching and transaction actions are in `App.tsx`. |
| `web/src/App.tsx` | Hardcoded participant-facing refund text lives in the `AccountPanel` and `RulesPanel`. `SetupPanel` also describes refund-related actions. See `docs/contracts.md` and the Solidity contract for the onchain terms. |
| `web/index.html` | HTML entry point. The hosted Content-Security-Policy lives in the IMD site's HTTP response header. The imported source has no CSP meta tag or host-header configuration. The published header includes `script-src 'self' 'unsafe-inline' 'wasm-unsafe-eval'`, `img-src 'self' data: blob: https:` and `worker-src 'self' blob:`. Local Vite preview does not exercise that hosting policy. |

The published site is [imd-christmas-tree-hang-an-ornam.imd.site](https://imd-christmas-tree-hang-an-ornam.imd.site/). Historical browser validation is preserved in [frontend-validation.md](frontend-validation.md).

## Local build and tests

Use Foundry with solc 0.8.30 installed and Node.js 24 with npm. Prime the npm cache once when dependencies are available, then use an offline clean install and build. `npm ci` replaces `node_modules`, and Vite empties its build destination. Run the web build before the web tests, because the unit tests validate the exported manifest and its assets.

```sh
# From the repository root
forge build --offline --force
forge test --offline

cd web
npm ci --no-audit --no-fund
npm ci --offline --no-audit --no-fund
npm run build
npm test
```

The static export is `web/dist/`. Use `npm run dev` for development or `npm run preview` to serve the built export from `web/`. The original browser probes are under `web/tests/e2e/`. With Chromium installed via `npx playwright install chromium`, run `node tests/e2e/run.mjs <outDir>` or `node tests/e2e/review-fixture.mjs` from `web/`. The revision fixture mocks RPC responses. The general browser probe can use live read-only RPC calls. Append `#fixture=0`, `#fixture=100` or `#fixture=10000` to select the corresponding synthetic ornament count.
