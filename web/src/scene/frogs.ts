// Small original meme-style frogs (big droopy-lidded eyes, wide lips) who live in the courtyard.
// Each has one looping activity: walking, reading an IMD newspaper, carrying a lantern, dancing or
// arranging gifts. Frogs are decoration only: their meshes never raycast, they are not in any slot or
// ornament list, and they are not counted anywhere in the activity figures.
import * as THREE from "three";
import { BENCH_ANGLES, BENCH_R, PATH_W, WALK_R, blobShadowMaterial } from "./courtyard";

export type Activity = "walk" | "read" | "lantern" | "dance" | "gifts";

const mat = (color: number, rough = 0.55, extra: THREE.MeshStandardMaterialParameters = {}) => new THREE.MeshStandardMaterial({ color, roughness: rough, ...extra });
const SKIN = mat(0x4f9a3a), SKIN_DARK = mat(0x3b7a2b), BELLY = mat(0xc9d98a), LIP = mat(0x9c3b2c, 0.4);
const EYE = mat(0xf4f1e6, 0.3), PUPIL = mat(0x101010, 0.2);
const SHADOW = blobShadowMaterial();

function newspaperTexture() {
  const cv = document.createElement("canvas"); cv.width = 256; cv.height = 160;
  const c = cv.getContext("2d")!;
  c.fillStyle = "#efe9d8"; c.fillRect(0, 0, 256, 160);
  c.fillStyle = "#1a1a1a"; c.font = "700 34px Georgia, serif"; c.textAlign = "center"; c.fillText("THE IMD TIMES", 128, 38);
  c.fillRect(12, 48, 232, 3);
  c.font = "700 15px Georgia, serif"; c.fillText("Tree lights up the courtyard", 128, 70);
  c.fillStyle = "#555";
  for (let col = 0; col < 3; col++) for (let l = 0; l < 7; l++) c.fillRect(14 + col * 78, 84 + l * 10, 68 - ((l * 13 + col * 7) % 18), 4);
  const t = new THREE.CanvasTexture(cv); t.colorSpace = THREE.SRGBColorSpace;
  return t;
}
const PAPER = new THREE.MeshStandardMaterial({ map: newspaperTexture(), roughness: 0.9, side: THREE.DoubleSide });
const IRON = mat(0x17140f, 0.45, { metalness: 0.6 });
const GLOW = new THREE.MeshBasicMaterial({ color: new THREE.Color(0xffc56b).multiplyScalar(2.4) });
const GIFT = mat(0x8a1426, 0.45), RIBBON = mat(0xffd36b, 0.25, { metalness: 0.85 });

interface Rig {
  root: THREE.Group; body: THREE.Group; head: THREE.Group;
  armL: THREE.Group; armR: THREE.Group; legL: THREE.Group; legR: THREE.Group;
  prop: THREE.Group | null; glow?: THREE.Mesh;
}

const sphere = (r: number, m: THREE.Material, seg: number) => new THREE.Mesh(new THREE.SphereGeometry(r, seg, Math.max(4, Math.round(seg * 0.7))), m);

/** About 0.55 m tall; the soles of the feet sit at y = 0 of the root. */
function makeFrog(seg = 14): Rig {
  const root = new THREE.Group(), body = new THREE.Group(), head = new THREE.Group();
  root.add(body);
  const torso = sphere(0.17, SKIN, seg); torso.scale.set(1, 0.95, 0.85); torso.position.y = 0.22; body.add(torso);
  const belly = sphere(0.13, BELLY, seg); belly.scale.set(1, 1.05, 0.6); belly.position.set(0, 0.2, 0.08); body.add(belly);
  head.position.set(0, 0.38, 0.02); body.add(head);
  const skull = sphere(0.15, SKIN, seg); skull.scale.set(1.3, 0.78, 1.05); head.add(skull);
  for (const s of [-1, 1]) {
    const eye = sphere(0.068, EYE, seg); eye.position.set(s * 0.085, 0.09, 0.07); head.add(eye);
    const pupil = sphere(0.03, PUPIL, 8); pupil.position.set(s * 0.08, 0.085, 0.13); head.add(pupil);
    // heavy half-closed lid: the meme look
    const lid = new THREE.Mesh(new THREE.SphereGeometry(0.073, seg, 6, 0, Math.PI * 2, 0, Math.PI * 0.42), SKIN_DARK);
    lid.position.copy(eye.position); lid.rotation.x = 0.55; head.add(lid);
  }
  const lips = new THREE.Mesh(new THREE.TorusGeometry(0.115, 0.016, 6, 18, Math.PI), LIP);
  lips.rotation.set(Math.PI, 0, 0); lips.position.set(0, -0.005, 0.11); lips.scale.set(1, 0.38, 1); head.add(lips);
  const limb = (side: number, arm: boolean) => {
    const pivot = new THREE.Group();
    if (arm) {
      pivot.position.set(side * 0.15, 0.29, 0.03);
      const a = new THREE.Mesh(new THREE.CapsuleGeometry(0.03, 0.13, 3, 8), SKIN); a.position.y = -0.08; pivot.add(a);
      const hand = sphere(0.037, SKIN, 8); hand.position.y = -0.17; pivot.add(hand);
      pivot.rotation.z = side * 0.25;
      body.add(pivot);
    } else {
      pivot.position.set(side * 0.09, 0.12, 0);
      const thigh = sphere(0.075, SKIN, seg); thigh.scale.set(0.9, 1.1, 1.2); thigh.position.set(side * 0.03, -0.03, -0.01); pivot.add(thigh);
      const foot = sphere(0.06, SKIN_DARK, 10); foot.scale.set(1.2, 0.38, 1.6); foot.position.set(side * 0.02, -0.098, 0.05); pivot.add(foot);
      root.add(pivot);
    }
    return pivot;
  };
  const shadow = new THREE.Mesh(new THREE.CircleGeometry(0.22, 16), SHADOW);
  shadow.rotation.x = -Math.PI / 2; shadow.position.y = 0.004; root.add(shadow);
  return { root, body, head, armL: limb(-1, true), armR: limb(1, true), legL: limb(-1, false), legR: limb(1, false), prop: null };
}

function newspaper() {
  const g = new THREE.Group();
  for (const s of [-1, 1]) {
    const page = new THREE.Mesh(new THREE.PlaneGeometry(0.17, 0.22), PAPER);
    page.position.set(s * 0.083, 0, 0); page.rotation.y = -s * 0.28;
    (page.geometry.attributes.uv as THREE.BufferAttribute).set(s < 0 ? [0, 1, 0.5, 1, 0, 0, 0.5, 0] : [0.5, 1, 1, 1, 0.5, 0, 1, 0]);
    g.add(page);
  }
  return g;
}

function lantern(): [THREE.Group, THREE.Mesh] {
  const g = new THREE.Group();
  const handle = new THREE.Mesh(new THREE.TorusGeometry(0.035, 0.006, 4, 10, Math.PI), IRON); handle.position.y = 0.0; g.add(handle);
  const cap = new THREE.Mesh(new THREE.ConeGeometry(0.055, 0.05, 4), IRON); cap.position.y = -0.03; cap.rotation.y = Math.PI / 4; g.add(cap);
  const glass = new THREE.Mesh(new THREE.BoxGeometry(0.065, 0.09, 0.065), GLOW); glass.position.y = -0.1; g.add(glass);
  const base = new THREE.Mesh(new THREE.BoxGeometry(0.08, 0.015, 0.08), IRON); base.position.y = -0.152; g.add(base);
  return [g, glass];
}

function smallGift() {
  const g = new THREE.Group();
  const box = new THREE.Mesh(new THREE.BoxGeometry(0.2, 0.16, 0.2), GIFT); box.position.y = 0.08; g.add(box);
  const r1 = new THREE.Mesh(new THREE.BoxGeometry(0.205, 0.165, 0.035), RIBBON); r1.position.y = 0.08; g.add(r1);
  const r2 = new THREE.Mesh(new THREE.BoxGeometry(0.035, 0.165, 0.205), RIBBON); r2.position.y = 0.08; g.add(r2);
  return g;
}

interface Frog { rig: Rig; lod: THREE.LOD; activity: Activity; phase: number; speed: number; update: (t: number) => void }

const tri = (x: number) => 1 - Math.abs(((x % 2) + 2) % 2 - 1); // 0..1..0 over a period of 2
const smooth = (x: number) => x * x * (3 - 2 * x);

function walkCycle(rig: Rig, t: number, amp = 1) {
  const s = Math.sin(t * 9);
  rig.legL.rotation.x = s * 0.55 * amp; rig.legR.rotation.x = -s * 0.55 * amp;
  rig.legL.position.y = 0.12 + Math.max(0, s) * 0.03 * amp; rig.legR.position.y = 0.12 + Math.max(0, -s) * 0.03 * amp;
  rig.body.position.y = Math.abs(Math.cos(t * 9)) * 0.022 * amp;
  rig.body.rotation.z = s * 0.06 * amp;
}

export class FrogTroupe {
  readonly group = new THREE.Group();
  readonly frogs: Frog[] = [];

  constructor(giftSpots: THREE.Vector3[]) {
    // two walkers on the plaza ring, one in each direction
    this.add("walk", 0, 1, (f, t) => this.walkRing(f, t, WALK_R, 1));
    this.add("walk", 3.1, 0.8, (f, t) => this.walkRing(f, t, WALK_R + 0.9, -1));
    // readers on a front and a rear bench
    this.add("read", 0, 1, (f, t) => this.read(f, t, BENCH_ANGLES[0]));
    this.add("read", 1.7, 1, (f, t) => this.read(f, t, BENCH_ANGLES[5]));
    // lantern carriers along the front and the side path
    this.add("lantern", 0, 1, (f, t) => this.lanternWalk(f, t, 0));
    this.add("lantern", 4, 0.9, (f, t) => this.lanternWalk(f, t, Math.PI / 2));
    // dancers beside the gift piles (one in front, one behind)
    this.add("dance", 0, 1, (f, t) => this.dance(f, t, new THREE.Vector3(Math.sin(0.35) * 4.5, 0, Math.cos(0.35) * 4.5)));
    this.add("dance", 0.8, 1.1, (f, t) => this.dance(f, t, new THREE.Vector3(Math.sin(3.4) * 4.6, 0, Math.cos(3.4) * 4.6)));
    // gift arrangers at both piles
    giftSpots.forEach((s, i) => this.add("gifts", i * 2.3, 1, (f, t) => this.arrange(f, t, s)));
    this.group.traverse((o) => { o.raycast = () => {}; });
  }

  private add(activity: Activity, phase: number, speed: number, fn: (f: Frog, t: number) => void) {
    const rig = makeFrog(14);
    // far level: one low-poly body, enough at courtyard distance
    const far = new THREE.Group();
    const blob = sphere(0.19, SKIN, 6); blob.position.y = 0.26; blob.scale.set(1, 1.15, 0.9); far.add(blob);
    const lod = new THREE.LOD(); lod.addLevel(rig.root, 0); lod.addLevel(far, 26);
    const f: Frog = { rig, lod, activity, phase, speed, update: () => {} };
    f.update = (t) => { fn(f, t * speed + phase); far.position.copy(rig.root.position); far.rotation.copy(rig.root.rotation); };
    if (activity === "read") { rig.prop = newspaper(); rig.body.add(rig.prop); rig.prop.position.set(0, 0.25, 0.2); rig.prop.rotation.x = -0.35; }
    if (activity === "lantern") { const [g, glass] = lantern(); rig.prop = g; rig.glow = glass; g.position.y = -0.18; rig.armR.add(g); }
    if (activity === "gifts") { rig.prop = smallGift(); this.group.add(rig.prop); }
    this.group.add(lod);
    this.frogs.push(f);
  }

  /** Advance every frog; with reduced motion each holds one still, grounded pose. */
  update(t: number, camera: THREE.Camera) {
    for (const f of this.frogs) { f.update(t); f.lod.update(camera); }
  }

  /** Lowest point of each frog's feet in world space (should be on the ground or seat). For checks. */
  feet() {
    return this.frogs.map((f) => {
      f.lod.updateMatrixWorld(true);
      const box = new THREE.Box3();
      for (const leg of [f.rig.legL, f.rig.legR]) box.expandByObject(leg);
      return { activity: f.activity, minY: box.min.y, rootY: f.rig.root.position.y };
    });
  }

  private walkRing(f: Frog, t: number, radius: number, dir: number) {
    const a = (t * 0.12 * dir) % (Math.PI * 2);
    const r = f.rig.root;
    r.position.set(Math.sin(a) * radius, 0.012, Math.cos(a) * radius);
    r.rotation.y = a + (dir > 0 ? Math.PI / 2 : -Math.PI / 2);
    walkCycle(f.rig, t);
    f.rig.armL.rotation.x = Math.sin(t * 9) * 0.5; f.rig.armR.rotation.x = -Math.sin(t * 9) * 0.5;
    f.rig.head.rotation.y = Math.sin(t * 0.7) * 0.25;
  }

  private read(f: Frog, t: number, benchAngle: number) {
    const r = f.rig.root;
    // seated on the slats (seat top at 0.475): the thighs rest on the seat, the feet hang in front
    r.position.set(Math.sin(benchAngle) * (BENCH_R - 0.05), 0.475 - 0.06, Math.cos(benchAngle) * (BENCH_R - 0.05));
    r.rotation.y = benchAngle + Math.PI;
    f.rig.legL.rotation.x = f.rig.legR.rotation.x = -1.2;
    f.rig.legL.position.set(-0.09, 0.08, 0.05); f.rig.legR.position.set(0.09, 0.08, 0.05);
    f.rig.armL.rotation.set(-1.15, 0, -0.35); f.rig.armR.rotation.set(-1.15, 0, 0.35);
    const turn = tri(t * 0.25) > 0.92 ? Math.sin((tri(t * 0.25) - 0.92) * 40) * 0.25 : 0;
    f.rig.prop!.rotation.set(-0.35, turn, 0);
    f.rig.head.rotation.x = 0.25 + Math.sin(t * 1.3) * 0.04; // reading line by line
    f.rig.head.rotation.y = Math.sin(t * 2.6) * 0.12;
  }

  private lanternWalk(f: Frog, t: number, pathAngle: number) {
    const from = 9.6, to = 19, period = 2 * (to - from) / 0.8;
    const u = tri((t / period) * 2);
    const d = from + (to - from) * smooth(u);
    const goingOut = Math.sin((t / period) * Math.PI * 2) > 0;
    const off = PATH_W * 0.22;
    const r = f.rig.root;
    r.position.set(Math.sin(pathAngle) * d + Math.cos(pathAngle) * off, 0.014, Math.cos(pathAngle) * d - Math.sin(pathAngle) * off);
    r.rotation.y = pathAngle + (goingOut ? 0 : Math.PI);
    walkCycle(f.rig, t, 0.9);
    f.rig.armR.rotation.set(-0.5, 0, 0.15); // holds the lantern out in front
    f.rig.prop!.rotation.x = 0.5 + Math.sin(t * 9) * 0.12; // the lantern stays upright and swings a little
    f.rig.armL.rotation.x = Math.sin(t * 9) * 0.45;
    if (f.rig.glow) (f.rig.glow.material as THREE.MeshBasicMaterial).color.setScalar(1).multiply(new THREE.Color(0xffc56b)).multiplyScalar(2.2 + Math.sin(t * 13) * 0.25);
  }

  private dance(f: Frog, t: number, at: THREE.Vector3) {
    const r = f.rig.root;
    const hop = Math.max(0, Math.sin(t * 6));
    r.position.set(at.x, 0.012 + hop * 0.09, at.z);
    r.rotation.y = Math.atan2(at.x, at.z) + Math.PI + Math.sin(t * 1.5) * 1.2;
    f.rig.body.rotation.z = Math.sin(t * 3) * 0.18;
    f.rig.armL.rotation.set(0, 0, -2.4 + Math.sin(t * 6) * 0.4); f.rig.armR.rotation.set(0, 0, 2.4 - Math.sin(t * 6 + 1) * 0.4);
    f.rig.legL.rotation.x = -hop * 0.35; f.rig.legR.rotation.x = -hop * 0.25;
    f.rig.head.rotation.z = Math.sin(t * 3 + 0.5) * 0.15;
  }

  /**
   * Carries one small gift between two spots beside a pile: bends to pick it up, carries it, bends to set
   * it down, then walks round it to the far side and carries it back on the next loop.
   */
  private arrange(f: Frog, t: number, spot: THREE.Vector3) {
    const out = new THREE.Vector3(spot.x, 0, spot.z).normalize(), side = new THREE.Vector3(out.z, 0, -out.x);
    const A = spot.clone().addScaledVector(side, -0.55).addScaledVector(out, 0.45);
    const B = spot.clone().addScaledVector(side, 0.75).addScaledVector(out, 0.55);
    const period = 8, k = (((t % period) + period) % period) / period;
    const forward = Math.floor(t / period) % 2 === 0;
    const [P, Q] = forward ? [A, B] : [B, A];
    const d = Q.clone().sub(P).normalize(), reachD = 0.28;
    // 0-.15 bend at P, .15-.5 carry to Q, .5-.65 bend at Q, .65-1 walk round the gift to face back
    let pos: THREE.Vector3, face = d.clone(), bend = 0, carrying = false, walking = false;
    if (k < 0.15) { pos = P.clone().addScaledVector(d, -reachD); bend = Math.sin((k / 0.15) * Math.PI); carrying = k > 0.075; }
    else if (k < 0.5) { pos = P.clone().lerp(Q, smooth((k - 0.15) / 0.35)).addScaledVector(d, -reachD); carrying = true; walking = true; }
    else if (k < 0.65) { pos = Q.clone().addScaledVector(d, -reachD); bend = Math.sin(((k - 0.5) / 0.15) * Math.PI); carrying = k < 0.575; }
    else {
      const th = smooth((k - 0.65) / 0.35) * Math.PI;
      const v = d.clone().multiplyScalar(-1).applyAxisAngle(new THREE.Vector3(0, 1, 0), th);
      pos = Q.clone().addScaledVector(v, reachD); face = v.clone().multiplyScalar(-1); walking = true;
    }
    const r = f.rig.root;
    r.position.set(pos.x, 0.012, pos.z);
    r.rotation.y = Math.atan2(face.x, face.z);
    if (walking) walkCycle(f.rig, t, 0.7);
    else { f.rig.legL.rotation.x = f.rig.legR.rotation.x = 0; f.rig.legL.position.y = f.rig.legR.position.y = 0.12; f.rig.body.position.y = 0; f.rig.body.rotation.z = 0; }
    f.rig.body.rotation.x = bend * 0.6;
    const reach = carrying ? -1.1 : -0.2 - bend * 0.9;
    f.rig.armL.rotation.set(reach, 0, -0.3); f.rig.armR.rotation.set(reach, 0, 0.3);
    const gift = f.rig.prop!;
    if (carrying && bend < 0.6) {
      // held between both hands, in front of the belly
      f.rig.body.updateMatrixWorld(true);
      const hold = new THREE.Vector3(0, 0.12, 0.24).applyMatrix4(f.rig.body.matrixWorld);
      gift.position.set(hold.x, hold.y - 0.08, hold.z);
      gift.rotation.y = r.rotation.y;
    } else {
      // resting on the ground: at P until picked up, at Q once set down
      const at = k < 0.15 ? P : Q;
      gift.position.set(at.x, 0.012, at.z);
    }
  }
}
