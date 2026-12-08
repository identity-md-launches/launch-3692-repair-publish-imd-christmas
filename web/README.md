# IMD Christmas Tree web app

Install: `npm ci`. Build: `npm run build` (typecheck, Vite export to ../dist at the repository root, then
../dist/imd-deployment.json). Preview: `npm run preview` or any static server over ../dist. Tests:
`npx vitest run`. Assets: `node scripts/build-assets.mjs` rebuilds the two meshopt glTF LODs and the three
external WebP textures in public/models from assets-src/balsam-fir.glb (vinish.dev, CC BY 4.0). The pinned
public/slots/slots-v1.json is never rebuilt (`--check-slots` verifies it). There is no KTX2/Basis path.

Configuration: deployment values come only from ../deployments/handoff.json and network.json, emitted into
dist/imd-deployment.json, which the app fetches at runtime. Presentation constants are in src/config.ts.
No keys or private RPCs. Fixtures: `?fixture=0|100|10000`. Validation: ../docs/frontend-validation.md;
design: ../DESIGN.md. The older tests/e2e scripts predate this release and were not rerun.
