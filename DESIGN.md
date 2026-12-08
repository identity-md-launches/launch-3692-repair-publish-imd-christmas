# DESIGN: IMD Christmas Tree

Taken from the final source: `web/src/styles.css`, `web/src/App.tsx`, `web/src/scene/*.ts`.

## Idea

A shared 3D balsam fir standing in a midnight emerald and gold courtyard. The scene fills the screen; one
panel carries the product's actions. Gold marks the one action that matters on each surface.

## Colour tokens (`:root` in styles.css)

| Token | Value | Use |
|---|---|---|
| `--bg` | `#041611` | page and scene background, fog colour (scene uses `0x041611`) |
| `--surface` | `rgba(6,18,12,0.92)` | panel, view toolbar |
| `--surface-2` | `#0c2218` | cards, secondary buttons, active tab |
| `--line` | `#1f4434` | borders, dividers |
| `--text` | `#eef3ee` | body text |
| `--muted` | `#a9bcb0` | hints, notes, labels in fact lists |
| `--emerald` | `#19a874` | "met" gate marks, success edge, open-sales pill |
| `--gold` | `#f2c14e` | primary button, links, counts, active view, unset values |
| `--gold-press` | `#d9a933` | primary button pressed |
| `--danger` | `#ff8a80` | errors, invalid fields, "not met" marks |

Scene palette: needles tinted `rgb(0.42,0.6,0.4)` over the vinish.dev texture, bark `rgb(0.85,0.72,0.6)`,
snow `#8fa8a0`, granite setts painted on a canvas (`rgb(52–78)` greens with gold flecks), brass inlay
`#d4a640`, lantern glass and fairy lights warm `#ffc56b`/`#ffc469` at 2.2–2.6× for the bloom, frog skin
`#4f9a3a`, belly `#c9d98a`, lips `#9c3b2c`.

## Typography

One family, `system-ui, -apple-system, "Segoe UI", Roboto, sans-serif`; `ui-monospace` only for addresses
and digests (`.mono`). Scale of four sizes: 13 (`--fs-s`), 15 (`--fs-m`, body), 17 (`--fs-l`, h2),
20 (`--fs-xl`, h1 and the ornament count). Weights 400, 600, 700. Line height 1.5 body, 1.25 headings.
Counts use `font-variant-numeric: tabular-nums`. No uppercase labels, no letter-spacing.

## Spacing and shape

4/8/12/16 px steps; panel padding 16 (12 on phones), section gap 8, panel gap 12. Radii: 8 inputs,
10 buttons and cards (`--radius`), 12 view toolbar, 14 panel and sheet, 999 pills and tabs.
Controls are 40–44 px tall (`.btn` 44, inputs 40, tabs 36, view buttons 40).

## Components

- Header `.top`: name at left, the one Connect control at right (Switch to Sepolia on the wrong chain,
  short address + Disconnect when connected; "Fixture view" pill in fixtures).
- View toolbar `.views`: Front, Side, Rear, Close (`aria-pressed`), gold when active.
- Panel `.panel`: count line with sales pill, rendered-ornament line, scrolling tab row, then one section.
- Tabs: Hang, Find, Wish, Account, Rules, Owner/Judge (only for those roles), Export. Fixtures: Hang, Find, Rules.
- Buttons: `.btn` (secondary), `.btn-primary` (gold), `.btn-ghost`, `.link`, `.x` close.
- Fact lists `.facts` (two-column `dl`), sales gate `.gate` (✓/✗ marks with "Met"/"Not met" text),
  unset values `.unset` in gold words ("Not set (0)", "Not set (zero address)").
- Cards `.card`: selected ornament, transaction status (emerald/danger left edge).
- Connect sheet: native `<dialog>`, EIP-6963 wallets by name, Coinbase Wallet, phone "Open in" links.
- Banners: `.fixture` (amber, states count, "Writes are off" and the rendered count), `.scene-msg`, `.toast`.

## 3D scene

Three.js WebGL, ACES tone mapping, UnrealBloom (strength 0.5, threshold 0.86), FogExp2 0.0105.
Tree: two glTF LODs (switch at 22 m) with external WebP textures; ornaments: one InstancedMesh per kind
per LOD (switch at 24 m); 640 instanced fairy lights; IMD star with a point light. Courtyard: stone
plaza (r 8.5) with brass rings, four 3 m radial paths with snow banks, 12 snow-edged planting beds,
40 lanterns (4 with real point lights), 8 benches, 20 wrapped gifts, 300 forest firs, 22 lit houses,
hills, 900 stars and a moon on every side. Ten frogs (walk ×2, read ×2, lantern ×2, dance ×2, arrange
gifts ×2) with a near/far LOD; they never raycast and are not counted.

## Responsive behaviour

- Over 760 px: panel fixed at right (380 px wide, full height), view toolbar bottom-left.
- 760 px and under: panel becomes a bottom sheet (max 54 dvh), view toolbar under the header at right,
  fixture banner under the toolbar, the rendered line is hidden (the fixture banner carries the count).
- The camera fits the whole tree and star into the canvas area left free by the header, overlays and
  panel (`TreeScene.fitDistance` + `setViewOffset`), for Front, Side and Rear, on every resize.
- 360 px and under: h1 drops to 17 px.
- Reduced motion: no auto-rotate, no camera flights, no falling snow, no twinkle, frogs hold one pose,
  CSS transitions off.
