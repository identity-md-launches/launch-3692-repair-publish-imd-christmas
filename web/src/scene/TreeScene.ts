// The shared tree: Balsam Fir (vinish.dev, CC BY 4.0) in two meshopt glTF LODs with external WebP
// textures, branch-hung instanced ornaments (one InstancedMesh per kind and detail level, picked per
// slot), slot markers, falling snow, warm fairy lights, the IMD star, a subtle bloom, the courtyard
// (courtyard.ts) and the decorative frogs (frogs.ts, never picked or counted).
import * as THREE from "three";
import { GLTFLoader } from "three/examples/jsm/loaders/GLTFLoader.js";
import { MeshoptDecoder } from "three/examples/jsm/libs/meshopt_decoder.module.js";
import { OrbitControls } from "three/examples/jsm/controls/OrbitControls.js";
import { RoomEnvironment } from "three/examples/jsm/environments/RoomEnvironment.js";
import { EffectComposer } from "three/examples/jsm/postprocessing/EffectComposer.js";
import { RenderPass } from "three/examples/jsm/postprocessing/RenderPass.js";
import { UnrealBloomPass } from "three/examples/jsm/postprocessing/UnrealBloomPass.js";
import { OutputPass } from "three/examples/jsm/postprocessing/OutputPass.js";
import { pickSlot, type SlotFile } from "./slots";
import { buildCourtyard } from "./courtyard";
import { FrogTroupe } from "./frogs";

export type ViewName = "front" | "side" | "rear" | "close";
/** Tree base at y = 0; the star tip is at about 11.5 m. */
const TREE_TOP = 11.55, TREE_R = 3.1, TARGET_Y = TREE_TOP / 2;

export interface SceneOrnament { slot: number; kind: number; color: number }
export interface SceneStats { drawCalls: number; triangles: number; lod: number }

const S = 0.028; // ornament base radius in model units

function starShape(outer: number, inner: number, points = 5) {
  const s = new THREE.Shape();
  for (let i = 0; i <= points * 2; i++) {
    const r = i % 2 ? inner : outer, a = (i / (points * 2)) * Math.PI * 2 + Math.PI / 2;
    const x = Math.cos(a) * r, y = Math.sin(a) * r;
    if (i === 0) s.moveTo(x, y); else s.lineTo(x, y);
  }
  return s;
}

/** Geometry per kind 1-7 at two detail levels: [near, far]. */
function kindGeometries(kind: number): [THREE.BufferGeometry, THREE.BufferGeometry] {
  switch (kind) {
    case 1: return [new THREE.SphereGeometry(S, 20, 14), new THREE.SphereGeometry(S, 8, 6)];
    case 2: {
      const g = (d: number) => new THREE.ExtrudeGeometry(starShape(S * 1.25, S * 0.45, 6), { depth: S * 0.25, bevelEnabled: d > 0, bevelSize: S * 0.08, bevelThickness: S * 0.08, bevelSegments: d }).center();
      return [g(2), g(0)];
    }
    case 3: {
      const pts = [[0, -1], [0.95, -0.95], [0.85, -0.6], [0.6, 0.1], [0.5, 0.6], [0.3, 0.95], [0, 1]].map(([x, y]) => new THREE.Vector2(x * S * 1.1, y * S * 1.1));
      return [new THREE.LatheGeometry(pts, 20), new THREE.LatheGeometry(pts, 7)];
    }
    case 4: return [new THREE.BoxGeometry(S * 1.6, S * 1.6, S * 1.6, 1, 1, 1), new THREE.BoxGeometry(S * 1.6, S * 1.6, S * 1.6)];
    case 5: {
      const near = new THREE.SphereGeometry(S * 1.1, 18, 12); near.scale(1.15, 0.9, 1);
      const far = new THREE.SphereGeometry(S * 1.1, 8, 6); far.scale(1.15, 0.9, 1);
      return [near, far];
    }
    case 6: return [new THREE.TorusGeometry(S, S * 0.22, 8, 20), new THREE.TorusGeometry(S, S * 0.22, 4, 8)];
    default: {
      const g = (d: number) => new THREE.ExtrudeGeometry(starShape(S * 1.4, S * 0.6), { depth: S * 0.35, bevelEnabled: d > 0, bevelSize: S * 0.08, bevelThickness: S * 0.08, bevelSegments: d }).center();
      return [g(2), g(0)];
    }
  }
}

function kindMaterial(kind: number) {
  const base = { color: 0xffffff, envMapIntensity: 1.4 };
  switch (kind) {
    case 2: return new THREE.MeshPhysicalMaterial({ ...base, metalness: 0.1, roughness: 0.15, transmission: 0, clearcoat: 1 });
    case 4: return new THREE.MeshStandardMaterial({ ...base, metalness: 0.2, roughness: 0.45 });
    case 5: return new THREE.MeshStandardMaterial({ ...base, metalness: 0.15, roughness: 0.35 });
    case 6: return new THREE.MeshStandardMaterial({ ...base, metalness: 0.3, roughness: 0.3, emissive: 0xffc46b, emissiveIntensity: 0.9 });
    case 7: return new THREE.MeshStandardMaterial({ ...base, metalness: 1, roughness: 0.18, emissive: 0x3a2a00, emissiveIntensity: 0.4 });
    default: return new THREE.MeshStandardMaterial({ ...base, metalness: 0.95, roughness: 0.12 });
  }
}

export class TreeScene {
  readonly renderer: THREE.WebGLRenderer;
  readonly scene = new THREE.Scene();
  readonly camera = new THREE.PerspectiveCamera(40, 1, 0.05, 400);
  readonly controls: OrbitControls;
  private composer: EffectComposer;
  private bloom: UnrealBloomPass;
  private treeLod = new THREE.LOD();
  private ornamentLod = new THREE.LOD();
  /** per kind: [near, far] instanced meshes; instance index i maps to slotsByKind[kind][i] */
  private kindMeshes = new Map<number, [THREE.InstancedMesh, THREE.InstancedMesh]>();
  private slotsByKind = new Map<number, number[]>();
  private soldSlots: number[] = [];
  /** Unobstructed part of the canvas in CSS px (between the header and the panel). */
  private visible: { x0: number; y0: number; x1: number; y1: number } | null = null;
  private focused = false;
  private frogs: FrogTroupe;
  private fairy: THREE.InstancedMesh | null = null;
  private fairyBase: THREE.Color[] = [];
  private fly: { from: THREE.Vector3; to: THREE.Vector3; tFrom: THREE.Vector3; tTo: THREE.Vector3; t: number } | null = null;
  private view: ViewName = "front";
  private clock = 0;
  onRendered: (count: number) => void = () => {};
  private markers: THREE.InstancedMesh | null = null;
  private preview: THREE.Mesh | null = null;
  private highlight: THREE.Mesh;
  private snow: THREE.Points;
  private raycaster = new THREE.Raycaster();
  private slots: SlotFile | null = null;
  private reducedMotion: boolean;
  private frame = 0;
  private running = true;
  private down = { x: 0, y: 0 };
  frameTimes: number[] = [];
  onPick: (slot: number, sold: boolean) => void = () => {};
  pickEmpty = false;

  constructor(private canvas: HTMLCanvasElement) {
    this.reducedMotion = matchMedia("(prefers-reduced-motion: reduce)").matches;
    this.renderer = new THREE.WebGLRenderer({ canvas, antialias: true, powerPreference: "high-performance" });
    this.renderer.setPixelRatio(Math.min(devicePixelRatio, matchMedia("(max-width: 760px)").matches ? 1.5 : 1.75));
    this.renderer.toneMapping = THREE.ACESFilmicToneMapping;
    this.renderer.toneMappingExposure = 1.1;
    const night = new THREE.Color(0x041611);
    this.scene.background = night;
    this.scene.fog = new THREE.FogExp2(night, 0.0105);
    const pmrem = new THREE.PMREMGenerator(this.renderer);
    this.scene.environment = pmrem.fromScene(new RoomEnvironment(), 0.04).texture;
    this.scene.environmentIntensity = 0.32;

    this.controls = new OrbitControls(this.camera, canvas);
    this.controls.enableDamping = !this.reducedMotion;
    this.controls.minDistance = 0.8;
    this.controls.maxDistance = 80;
    this.controls.maxPolarAngle = Math.PI * 0.52;
    this.controls.autoRotate = !this.reducedMotion;
    this.controls.autoRotateSpeed = 0.25;
    this.controls.target.set(0, TARGET_Y, 0);
    this.camera.position.set(0, TARGET_Y + 2, 30);
    canvas.addEventListener("pointerdown", (e) => { this.down = { x: e.clientX, y: e.clientY }; this.controls.autoRotate = false; this.fly = null; });
    canvas.addEventListener("pointerup", (e) => { if (Math.hypot(e.clientX - this.down.x, e.clientY - this.down.y) < 6) this.pickAt(e.clientX, e.clientY); });

    // midnight lighting: emerald sky, cool moonlight from behind, warm gold key, lantern pools
    this.scene.add(new THREE.HemisphereLight(0x2a7a56, 0x080604, 0.6));
    const moon = new THREE.DirectionalLight(0x9fc4ff, 0.55); moon.position.set(-10, 14, -12); this.scene.add(moon);
    const key = new THREE.DirectionalLight(0xffd08a, 1.25); key.position.set(7, 11, 9); this.scene.add(key);
    const inner = new THREE.PointLight(0xffb347, 16, 9, 1.6); inner.position.set(0, 4, 0); this.scene.add(inner);

    const court = buildCourtyard();
    this.scene.add(court.group);
    for (const p of court.lanternLights) { const l = new THREE.PointLight(0xffbf66, 7, 9, 1.8); l.position.copy(p); this.scene.add(l); }
    this.frogs = new FrogTroupe(court.giftSpots);
    this.scene.add(this.frogs.group);

    this.scene.add(this.treeLod, this.ornamentLod);
    this.addFairyLights();
    this.addTopper();
    this.snow = this.makeSnow();
    this.scene.add(this.snow);

    this.highlight = new THREE.Mesh(new THREE.TorusGeometry(S * 1.9, S * 0.18, 8, 28), new THREE.MeshBasicMaterial({ color: new THREE.Color(0xffd36b).multiplyScalar(1.6) }));
    this.highlight.visible = false;
    this.scene.add(this.highlight);

    this.composer = new EffectComposer(this.renderer);
    this.composer.addPass(new RenderPass(this.scene, this.camera));
    this.bloom = new UnrealBloomPass(new THREE.Vector2(256, 256), 0.5, 0.5, 0.86);
    this.composer.addPass(this.bloom);
    this.composer.addPass(new OutputPass());
    this.resize();
    addEventListener("resize", this.resize);
    if (this.reducedMotion) this.frogs.update(2.5, this.camera); // one still pose
    this.setView("front", false);
    this.loop();
  }

  async loadTree(urls: readonly string[], onProgress?: (p: number) => void) {
    // glTF + .bin + external same-origin WebP textures; meshopt geometry. No KTX2/Basis path.
    const loader = new GLTFLoader().setMeshoptDecoder(MeshoptDecoder);
    const [near, far] = await Promise.all(urls.map((u, i) => loader.loadAsync(u, (e) => i === 0 && e.total && onProgress?.(e.loaded / e.total))));
    for (const [gltf, dist] of [[near, 0], [far, 22]] as const) {
      gltf.scene.traverse((o) => {
        const m = o as THREE.Mesh;
        if (!m.isMesh) return;
        const mat = m.material as THREE.MeshStandardMaterial;
        if (m.name.includes("Needles")) {
          // dense dark-green needles: alpha cut-out from the WebP alpha channel, double sided
          mat.side = THREE.DoubleSide; mat.alphaToCoverage = true; mat.alphaTest = 0.42; mat.color.setRGB(0.42, 0.6, 0.4);
        }
        if (m.name.includes("Trunk")) mat.color.setRGB(0.85, 0.72, 0.6); // keep the bark brown under the green light
        mat.envMapIntensity = 0.45;
        m.raycast = () => {}; // picking uses the slot file, never the render meshes
      });
      this.treeLod.addLevel(gltf.scene, dist);
    }
  }

  setSlots(slots: SlotFile) {
    this.slots = slots;
    const geo = new THREE.SphereGeometry(S * 0.55, 6, 4);
    const mat = new THREE.MeshBasicMaterial({ color: 0xffd36b, transparent: true, opacity: 0.75 });
    this.markers = new THREE.InstancedMesh(geo, mat, slots.count);
    const m = new THREE.Matrix4();
    for (let i = 0; i < slots.count; i++) { const r = slots.slots[i]; m.makeTranslation(r[3], r[4], r[5]); this.markers.setMatrixAt(i, m); }
    this.markers.visible = false;
    this.scene.add(this.markers);
  }

  /** Rebuild all ornaments from confirmed chain state (or a labelled fixture). */
  setOrnaments(list: SceneOrnament[]) {
    if (!this.slots) return;
    this.clearOrnamentLevels();
    this.soldSlots = list.map((o) => o.slot);
    const nearGroup = new THREE.Group(), farGroup = new THREE.Group();
    const byKind = new Map<number, SceneOrnament[]>();
    for (const o of list) { if (!byKind.has(o.kind)) byKind.set(o.kind, []); byKind.get(o.kind)!.push(o); }
    const m = new THREE.Matrix4(), q = new THREE.Quaternion(), e = new THREE.Euler(), p = new THREE.Vector3(), one = new THREE.Vector3(1, 1, 1), c = new THREE.Color();
    for (const [kind, items] of byKind) {
      const [gNear, gFar] = kindGeometries(kind);
      const mat = kindMaterial(kind);
      const pair: [THREE.InstancedMesh, THREE.InstancedMesh] = [new THREE.InstancedMesh(gNear, mat, items.length), new THREE.InstancedMesh(gFar, mat, items.length)];
      items.forEach((o, i) => {
        const r = this.slots!.slots[o.slot];
        p.set(r[3], r[4], r[5]); e.set(r[6], r[7], r[8]); q.setFromEuler(e); m.compose(p, q, one);
        c.setHex(o.color).convertSRGBToLinear();
        for (const im of pair) { im.setMatrixAt(i, m); im.setColorAt(i, c); }
      });
      for (const im of pair) { im.computeBoundingSphere(); im.userData.kind = kind; }
      nearGroup.add(pair[0]); farGroup.add(pair[1]);
      this.kindMeshes.set(kind, pair);
      this.slotsByKind.set(kind, items.map((o) => o.slot));
    }
    this.ornamentLod.addLevel(nearGroup, 0);
    this.ornamentLod.addLevel(farGroup, 24);
    this.onRendered(this.renderedOrnaments());
    // markers: hide sold slots
    if (this.markers) {
      const sold = new Set(list.map((o) => o.slot));
      const mm = new THREE.Matrix4();
      for (let i = 0; i < this.slots.count; i++) {
        const r = this.slots.slots[i];
        if (sold.has(i)) mm.makeScale(0, 0, 0); else mm.makeTranslation(r[3], r[4], r[5]);
        this.markers.setMatrixAt(i, mm);
      }
      this.markers.instanceMatrix.needsUpdate = true;
      this.markers.computeBoundingSphere();
    }
  }

  /** Remove every previous ornament LOD group (near and far) and free its GPU resources. */
  private clearOrnamentLevels() {
    const materials = new Set<THREE.Material>();
    for (const level of this.ornamentLod.levels) {
      this.ornamentLod.remove(level.object);
      level.object.traverse((o) => {
        const im = o as THREE.InstancedMesh;
        if (!im.isInstancedMesh) return;
        im.geometry.dispose(); materials.add(im.material as THREE.Material); im.dispose();
      });
    }
    for (const m of materials) m.dispose();
    this.ornamentLod.levels.length = 0;
    this.kindMeshes.clear(); this.slotsByKind.clear();
  }

  /** Ornament instances drawn in the LOD level currently shown (the figure the page displays). */
  renderedOrnaments() {
    const lvl = this.ornamentLod.levels[this.ornamentLod.getCurrentLevel()] ?? this.ornamentLod.levels[0];
    return lvl ? lvl.object.children.reduce((n, c) => n + (c as THREE.InstancedMesh).count, 0) : 0;
  }

  /** Visible ornament instances in each ornament LOD level (for checks). */
  ornamentCounts() {
    return { children: this.ornamentLod.children.length, levels: this.ornamentLod.levels.map((l) => l.object.children.reduce((n, c) => n + (c as THREE.InstancedMesh).count, 0)) };
  }

  /**
   * Tell the scene which part of the canvas is not covered by the header and the panel. A focused
   * slot is projected into the centre of that area and framed to fit its height.
   */
  setObstructions(headerBottom: number, panel: { left: number; top: number; width: number } | null) {
    const w = this.canvas.clientWidth || innerWidth, h = this.canvas.clientHeight || innerHeight;
    let x1 = w, y1 = h;
    if (panel && panel.width > 0) { if (panel.width >= w * 0.6) y1 = Math.max(headerBottom + 80, panel.top); else x1 = Math.max(80, panel.left); }
    this.visible = { x0: 0, y0: Math.max(0, headerBottom), x1, y1 };
    this.applyViewOffset();
    if (!this.focused) this.setView(this.view === "close" ? "front" : this.view, false);
  }

  private applyViewOffset() {
    const w = this.canvas.clientWidth || innerWidth, h = this.canvas.clientHeight || innerHeight, v = this.visible;
    if (!v) { this.camera.clearViewOffset(); return; }
    const cx = (v.x0 + v.x1) / 2, cy = (v.y0 + v.y1) / 2;
    this.camera.setViewOffset(w, h, w / 2 - cx, h / 2 - cy, w, h);
  }

  /** Where a world point lands on the canvas in CSS px (for checks). */
  project(x: number, y: number, z: number) {
    this.camera.updateMatrixWorld();
    const p = new THREE.Vector3(x, y, z).project(this.camera), r = this.canvas.getBoundingClientRect();
    return { x: r.left + ((p.x + 1) / 2) * r.width, y: r.top + ((1 - p.y) / 2) * r.height };
  }

  setPickEmpty(on: boolean) { this.pickEmpty = on; if (this.markers) this.markers.visible = on; }

  setPreview(slot: number | null, kind: number, color: number) {
    if (this.preview) { this.scene.remove(this.preview); this.preview.geometry.dispose(); this.preview = null; }
    if (slot == null || !this.slots) return;
    const r = this.slots.slots[slot];
    const mat = kindMaterial(kind); mat.color.setHex(color).convertSRGBToLinear();
    mat.emissive = new THREE.Color(0x705010); mat.emissiveIntensity = 0.6;
    this.preview = new THREE.Mesh(kindGeometries(kind)[0], mat);
    this.preview.position.set(r[3], r[4], r[5]); this.preview.rotation.set(r[6], r[7], r[8]);
    this.preview.scale.setScalar(1.25);
    this.scene.add(this.preview);
  }

  /** Highlight a slot and fly the camera to it. */
  focusSlot(slot: number | null, fly = true) {
    if (slot == null || !this.slots) { this.highlight.visible = false; this.focused = false; return; }
    const r = this.slots.slots[slot];
    const pos = new THREE.Vector3(r[3], r[4], r[5]);
    this.highlight.position.copy(pos);
    this.highlight.lookAt(pos.x * 2, pos.y, pos.z * 2);
    this.highlight.visible = true;
    if (!fly) return;
    const out = new THREE.Vector3(pos.x, 0, pos.z).normalize();
    // Frame about 0.5 model units above and below the slot inside the unobstructed height.
    const h = this.canvas.clientHeight || innerHeight, v = this.visible;
    const visFrac = v ? Math.max(0.15, (v.y1 - v.y0) / h) : 1;
    const dist = Math.min(4.5, Math.max(1.0, 0.5 / (Math.tan(THREE.MathUtils.degToRad(this.camera.fov / 2)) * visFrac)));
    this.controls.autoRotate = false;
    this.focused = true;
    this.applyViewOffset();
    this.flyTo(pos.clone().addScaledVector(out, dist).add(new THREE.Vector3(0, dist * 0.18, 0)), pos, true);
  }

  /** Distance that fits the whole tree and star inside the unobstructed part of the canvas. */
  fitDistance() {
    const w = this.canvas.clientWidth || innerWidth, h = this.canvas.clientHeight || innerHeight, v = this.visible ?? { x0: 0, y0: 0, x1: w, y1: h };
    const t = Math.tan(THREE.MathUtils.degToRad(this.camera.fov / 2));
    const dv = (TREE_TOP / 2) * 1.12 / (t * Math.max(0.2, (v.y1 - v.y0) / h));
    const dh = TREE_R * 1.2 / (t * Math.max(0.2, (v.x1 - v.x0) / h));
    return Math.max(dv, dh) + TREE_R * 0.6;
  }

  /** Front, side and rear frame the whole tree; close looks into the branches at mid height. */
  setView(name: ViewName, animate = true) {
    this.view = name;
    this.focused = false; this.highlight.visible = this.highlight.visible && name === "close";
    const az = name === "side" ? Math.PI / 2 : name === "rear" ? Math.PI : name === "close" ? 0.5 : 0;
    const target = name === "close" ? new THREE.Vector3(0, 4.6, 0) : new THREE.Vector3(0, TARGET_Y, 0);
    const d = name === "close" ? 6.2 : this.fitDistance();
    const el = name === "close" ? 0.12 : 0.1;
    const pos = new THREE.Vector3(Math.sin(az) * Math.cos(el) * d, target.y + Math.sin(el) * d, Math.cos(az) * Math.cos(el) * d);
    this.controls.maxDistance = Math.max(80, this.fitDistance() * 1.6);
    this.flyTo(pos, target, animate);
  }

  private flyTo(pos: THREE.Vector3, target: THREE.Vector3, animate: boolean) {
    if (!animate || this.reducedMotion) { this.fly = null; this.camera.position.copy(pos); this.controls.target.copy(target); this.controls.update(); return; }
    this.fly = { from: this.camera.position.clone(), to: pos, tFrom: this.controls.target.clone(), tTo: target, t: 0 };
  }

  get currentView() { return this.view; }
  resetView() { this.focusSlot(null); this.setView("front"); }

  /** Map a screen point to a slot: Raycaster builds the ray, pickSlot resolves it (same at every LOD). */
  pickAt(clientX: number, clientY: number) {
    const rect = this.canvas.getBoundingClientRect();
    const ndc = new THREE.Vector2(((clientX - rect.left) / rect.width) * 2 - 1, -((clientY - rect.top) / rect.height) * 2 + 1);
    this.raycaster.setFromCamera(ndc, this.camera);
    const hit = this.pickRay(this.raycaster.ray);
    if (hit) this.onPick(hit.slot, hit.sold);
  }

  /** `level` is accepted for checks and ignored: picking never depends on the drawn LOD. */
  pickRay(ray: THREE.Ray, _level?: number): { slot: number; sold: boolean } | null {
    if (!this.slots) return null;
    const sold = new Set(this.soldSlots);
    const candidates: number[] = this.pickEmpty ? Array.from({ length: this.slots.count }, (_, i) => i) : this.soldSlots;
    const slot = pickSlot([ray.origin.x, ray.origin.y, ray.origin.z], [ray.direction.x, ray.direction.y, ray.direction.z], this.slots.slots, candidates);
    return slot == null ? null : { slot, sold: sold.has(slot) };
  }

  stats(): SceneStats {
    return { drawCalls: this.renderer.info.render.calls, triangles: this.renderer.info.render.triangles, lod: this.treeLod.getCurrentLevel() };
  }

  /** Frog feet heights (for the grounding check). */
  frogFeet() { return this.frogs.feet(); }

  /** Pause rendering while the tab is hidden. */
  setRunning(on: boolean) {
    if (on === this.running) return;
    this.running = on;
    if (on) { this.last = performance.now(); this.loop(); } else cancelAnimationFrame(this.frame);
  }

  /** Warm fairy lights wound round the canopy in three garlands; they twinkle unless motion is reduced. */
  private addFairyLights() {
    const n = 640, geo = new THREE.SphereGeometry(0.028, 6, 4);
    const im = new THREE.InstancedMesh(geo, new THREE.MeshBasicMaterial({ color: 0xffffff }), n), m = new THREE.Matrix4();
    const warm = [0xffc469, 0xffd98c, 0xffb04a, 0xfff0c8];
    for (let i = 0; i < n; i++) {
      const g = i % 3, t = Math.floor(i / 3) / (n / 3), y = 0.9 + t * 9.4, r = (1 - t) * 2.5 + 0.16, a = t * Math.PI * 2 * 8 + g * 2.1;
      m.makeTranslation(Math.cos(a) * r, y, Math.sin(a) * r); im.setMatrixAt(i, m);
      const c = new THREE.Color(warm[i % warm.length]).multiplyScalar(2.2); this.fairyBase.push(c); im.setColorAt(i, c);
    }
    im.raycast = () => {};
    this.fairy = im;
    this.scene.add(im);
  }

  private addTopper() {
    const geo = new THREE.ExtrudeGeometry(starShape(0.42, 0.18), { depth: 0.1, bevelEnabled: true, bevelSize: 0.03, bevelThickness: 0.03, bevelSegments: 2 }).center();
    const star = new THREE.Mesh(geo, new THREE.MeshStandardMaterial({ color: 0xffcf5a, metalness: 1, roughness: 0.2, emissive: 0xffa21a, emissiveIntensity: 0.55 }));
    star.position.set(0, 11.05, 0);
    const starGlow = new THREE.PointLight(0xffc04a, 4, 6, 2); starGlow.position.set(0, 11, 0.6); this.scene.add(starGlow);
    const cv = document.createElement("canvas"); cv.width = 256; cv.height = 128;
    const ctx = cv.getContext("2d")!;
    ctx.fillStyle = "#1a1203"; ctx.font = "700 84px system-ui, sans-serif"; ctx.textAlign = "center"; ctx.textBaseline = "middle"; ctx.fillText("IMD", 128, 68);
    const label = new THREE.Mesh(new THREE.PlaneGeometry(0.34, 0.17), new THREE.MeshBasicMaterial({ map: new THREE.CanvasTexture(cv), transparent: true }));
    label.position.set(0, 11.03, 0.1);
    const back = label.clone(); back.rotation.y = Math.PI; back.position.z = -0.1;
    this.scene.add(star, label, back);
  }

  private makeSnow() {
    const n = 2400, pos = new Float32Array(n * 3);
    let s = 7;
    const rnd = () => ((s = (s * 16807) % 2147483647) / 2147483647);
    for (let i = 0; i < n; i++) { pos[i * 3] = (rnd() - 0.5) * 44; pos[i * 3 + 1] = rnd() * 18; pos[i * 3 + 2] = (rnd() - 0.5) * 44; }
    const g = new THREE.BufferGeometry(); g.setAttribute("position", new THREE.BufferAttribute(pos, 3));
    const p = new THREE.Points(g, new THREE.PointsMaterial({ color: 0xffffff, size: 0.06, transparent: true, opacity: 0.8, depthWrite: false }));
    p.raycast = () => {};
    return p;
  }

  private resize = () => {
    const w = this.canvas.clientWidth || innerWidth, h = this.canvas.clientHeight || innerHeight;
    this.renderer.setSize(w, h, false);
    this.composer.setSize(w, h);
    this.bloom.resolution.set(w / 2, h / 2);
    this.camera.aspect = w / h;
    this.camera.updateProjectionMatrix();
    this.applyViewOffset();
  };

  private last = performance.now();
  private loop = () => {
    if (!this.running) return;
    this.frame = requestAnimationFrame(this.loop);
    const now = performance.now(), dt = Math.min(0.05, (now - this.last) / 1000);
    this.frameTimes.push(now - this.last); if (this.frameTimes.length > 600) this.frameTimes.shift();
    this.last = now;
    if (!this.reducedMotion) {
      this.clock += dt;
      const p = this.snow.geometry.attributes.position as THREE.BufferAttribute;
      for (let i = 0; i < p.count; i++) { let y = p.getY(i) - dt * 0.6; if (y < 0) y += 18; p.setY(i, y); }
      p.needsUpdate = true;
      if (this.preview) this.preview.rotation.y += dt * 1.2;
      this.frogs.update(this.clock, this.camera);
      if (this.fairy && this.frame % 3 === 0) {
        const c = new THREE.Color();
        for (let i = 0; i < this.fairyBase.length; i++) { const k = 0.75 + 0.25 * Math.sin(this.clock * 2.2 + i * 1.7); this.fairy.setColorAt(i, c.copy(this.fairyBase[i]).multiplyScalar(k)); }
        this.fairy.instanceColor!.needsUpdate = true;
      }
    } else this.frogs.update(2.5, this.camera);
    if (this.fly) {
      this.fly.t = Math.min(1, this.fly.t + dt / 0.7);
      const k = this.fly.t * this.fly.t * (3 - 2 * this.fly.t);
      this.camera.position.lerpVectors(this.fly.from, this.fly.to, k);
      this.controls.target.lerpVectors(this.fly.tFrom, this.fly.tTo, k);
      if (this.fly.t >= 1) this.fly = null;
    }
    this.controls.update();
    this.treeLod.update(this.camera);
    const lvl = this.ornamentLod.getCurrentLevel();
    this.ornamentLod.update(this.camera);
    if (lvl !== this.ornamentLod.getCurrentLevel()) this.onRendered(this.renderedOrnaments());
    this.renderer.info.reset();
    this.renderer.info.autoReset = false;
    this.composer.render();
  };

  dispose() { this.running = false; cancelAnimationFrame(this.frame); removeEventListener("resize", this.resize); this.controls.dispose(); this.renderer.dispose(); }
}
