# IMD Christmas Tree

A shared 3D balsam fir with 10,000 ornament slots (IDs 0–9999) bought in ETH on Sepolia, with free or
paid wishes, a judged gift pool and pull payments. This repository holds the contract source, the
pinned deployment records and the website. The committed static export is `dist/`.

- Website source: `web/` (Vite, React, TypeScript, Three.js). Design: [DESIGN.md](DESIGN.md).
- Validation record for this release: [docs/frontend-validation.md](docs/frontend-validation.md).
- Contract reference: [docs/contracts.md](docs/contracts.md); ABI: `deployments/abi/ImdChristmasTree.json`.
- Asset and software notices: `web/public/notices.html` (shipped as `dist/notices.html`).

This release changes the website only. No chain deployment, launch transaction, token or pool. Sales stay
closed: the deployed contract at `0xfb0c33907d902e7cc49fad5ce36b2ebc95072d6f` (Sepolia) is not launched,
and the site never offers activation.

## Install, preview, rebuild

Node 20+ and npm.

```sh
cd web
npm ci                      # install the locked dependencies
npm run build               # tsc -b, vite build into ../dist, then ../dist/imd-deployment.json
npm run preview             # serves the last build; or serve ../dist with any static server
npm run dev                 # development server
```

`dist/` uses relative URLs (`base: "./"`) and works at a gateway subpath. The publisher serves the committed
`dist/` as is; rebuild and commit it after any source change.

Other commands, from `web/`:

```sh
npm run typecheck           # tsc -b
npx vitest run              # unit, deployment-binding, LOD and picking tests (28)
node scripts/build-assets.mjs              # rebuild the glTF LODs and WebP textures from assets-src/
node scripts/build-assets.mjs --check-slots  # confirm slots-v1.json is still the pinned file
```

Views: `?fixture=0`, `?fixture=100` and `?fixture=10000` show isolated synthetic trees with writes off
and the rendered ornament count on screen. Without a fixture the site reads the live contract at a
confirmed block (head − 2) over the public RPCs in `deployments/network.json`.

## Pinned inputs, reused exactly

| File | SHA-256 |
|---|---|
| `deployments/handoff.json` | as given (launch `74d579e5-…`, contract `0xfb0c…2d6f`, block 12288185) |
| `deployments/abi/ImdChristmasTree.json` = `web/public/abi/ImdChristmasTree.json` | `9891ef4a156fb9eea0e45f3ee051f706e98e35187adc09fef23137c6832abb32` (canonical keccak `7ac76394…fe02` = handoff `abiHash`, checked at every build) |
| `web/public/slots/slots-v1.json` | `e8b16598b7864600bfb8335ce697cf065409d7954572bcf8b4aa48b835aadec7` |

## Contract (unchanged)

Foundry with Solidity 0.8.30; `lib/forge-std` is vendored. `forge build --offline`, `forge test --offline`.
Prices by kind 1–7, in ETH: 0.001, 0.002, 0.003, 0.005, 0.008, 0.012, 0.020. Each payment splits 60% gifts,
25% eligible referrer (else to gifts, so 85%), 10% founder and 5% operations. Before `launch()` the owner
sets deadline, judge, winner shares, settlement window, failure rule 0 (RefundBuyers, the only supported
policy), judging-policy digest and slot data; `launch()` checks and freezes them.
