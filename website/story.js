// The first part of the page: one laptop, moved through the story by scrolling.
// Everything on it is a function of how far you've scrolled, so it rewinds too.
import * as THREE from "three";
import { RoomEnvironment } from "three/addons/environments/RoomEnvironment.js";
import { draw, W, H, SAID } from "./screen.js";

const story = document.getElementById("story");
const canvas = document.getElementById("stage");
const chapters = [...document.querySelectorAll(".chapter")];
const calm = matchMedia("(prefers-reduced-motion: reduce)").matches;

const clamp = (v) => Math.min(1, Math.max(0, v));
const ramp = (p, a, b) => { const t = clamp((p - a) / (b - a)); return t * t * (3 - 2 * t); };

function slab(w, d, h, radius, bevel, material) {
  const s = new THREE.Shape(), x = -w / 2 + bevel, y = -d / 2 + bevel, ww = w - bevel * 2, dd = d - bevel * 2, r = Math.max(.001, radius - bevel);
  s.moveTo(x + r, y);
  s.lineTo(x + ww - r, y); s.quadraticCurveTo(x + ww, y, x + ww, y + r);
  s.lineTo(x + ww, y + dd - r); s.quadraticCurveTo(x + ww, y + dd, x + ww - r, y + dd);
  s.lineTo(x + r, y + dd); s.quadraticCurveTo(x, y + dd, x, y + dd - r);
  s.lineTo(x, y + r); s.quadraticCurveTo(x, y, x + r, y);
  const g = new THREE.ExtrudeGeometry(s, { depth: Math.max(.001, h - bevel * 2), bevelThickness: bevel, bevelSize: bevel, bevelSegments: 3, curveSegments: 10 });
  g.rotateX(-Math.PI / 2);      // lie flat, thickness upwards
  g.translate(0, bevel, 0);     // sit on y = 0
  return new THREE.Mesh(g, material);
}

function legend(label, w, d, align) {
  const k = 520, c = document.createElement("canvas");
  c.width = Math.round(w * k); c.height = Math.round(d * k) * 1;
  const x = c.getContext("2d");
  x.fillStyle = "#E9E9F2";
  const small = label.length > 2, size = c.height * (small ? .22 : .38);
  x.font = `500 ${size}px Schibsted, system-ui, sans-serif`;
  x.textAlign = align; x.textBaseline = small ? "alphabetic" : "middle";
  x.fillText(label, align === "center" ? c.width / 2 : align === "left" ? 9 : c.width - 9, small ? c.height - 11 : c.height / 2);
  const t = new THREE.CanvasTexture(c);
  t.colorSpace = THREE.SRGBColorSpace; t.anisotropy = 8;
  return t;
}

function laptop(screenTexture) {
  const metal = new THREE.MeshPhysicalMaterial({ color: 0xb4b8c4, metalness: 1, roughness: .34, clearcoat: .25, clearcoatRoughness: .4 });
  const dark = new THREE.MeshStandardMaterial({ color: 0x0b0c10, roughness: .75, metalness: .2 });
  const glass = new THREE.MeshPhysicalMaterial({ color: 0x050608, roughness: .12, metalness: .3 });
  const body = new THREE.Group();
  body.add(slab(3.12, 2.18, .11, .13, .018, metal));

  // Keyboard well and keys.
  const well = slab(2.8, 1.08, .004, .05, .001, dark); well.position.set(0, .11, -.37); body.add(well);
  const rows = [
    [.105, "esc F1 F2 F3 F4 F5 F6 F7 F8 F9 F10 F11 F12 ⏻".split(" ").map((l, i) => [l, i === 0 ? 1.5 : 1])],
    [.17, [..."`1234567890-="].map((l) => [l, 1]).concat([["delete", 1.5]])],
    [.17, [["tab", 1.5]].concat([..."QWERTYUIOP[]\\"].map((l) => [l, 1]))],
    [.17, [["caps lock", 1.75]].concat([..."ASDFGHJKL;'"].map((l) => [l, 1]), [["return", 1.75]])],
    [.17, [["shift", 2.25]].concat([..."ZXCVBNM,./"].map((l) => [l, 1]), [["shift", 2.25]])],
    [.185, [["fn", 1], ["control", 1], ["option", 1], ["command", 1.25], ["", 5], ["command", 1.25], ["option", 1], ["◀", 1], ["▲▼", 1], ["▶", 1]]],
  ];
  const keys = {}, gap = .016;
  let z = -.89;
  for (const [depth, row] of rows) {
    const u = 2.74 / row.reduce((a, [, n]) => a + n, 0);
    let x = -1.37;
    for (const [label, n] of row) {
      const w = u * n - gap, d = depth - gap;
      const key = new THREE.Group();
      const cap = new THREE.MeshStandardMaterial({ color: 0x14151b, roughness: .55, metalness: .15, emissive: 0x000000 });
      key.add(slab(w, d, .024, .022, .005, cap));
      if (label) {
        const align = label === "tab" || label === "caps lock" || (label === "shift" && x < 0) ? "left" : label === "delete" || label === "return" || label === "shift" ? "right" : "center";
        const face = new THREE.Mesh(new THREE.PlaneGeometry(w, d), new THREE.MeshBasicMaterial({ map: legend(label, w, d, align), transparent: true, opacity: .88 }));
        face.rotation.x = -Math.PI / 2; face.position.y = .0246; key.add(face);
      }
      key.position.set(x + (u * n) / 2, .108, z + depth / 2);
      body.add(key);
      if (label === "fn" || label === "control") keys[label] = { key, cap };
      x += u * n;
    }
    z += depth;
  }

  // Speaker holes, each one.
  const hole = new THREE.CircleGeometry(.0052, 8); hole.rotateX(-Math.PI / 2);
  const holes = new THREE.InstancedMesh(hole, new THREE.MeshBasicMaterial({ color: 0x2a2c34 }), 2 * 5 * 60);
  const m = new THREE.Matrix4();
  let n = 0;
  for (const side of [-1, 1]) for (let i = 0; i < 5; i++) for (let j = 0; j < 60; j++)
    holes.setMatrixAt(n++, m.makeTranslation(side * (1.428 + i * .02), .1112, -.89 + j * .0171 + (i % 2) * .0085));
  body.add(holes);

  const rim = slab(1.31, .76, .002, .052, .0005, new THREE.MeshStandardMaterial({ color: 0x7d818d, metalness: .9, roughness: .4 }));
  rim.position.set(0, .1095, .62); body.add(rim);
  const pad = slab(1.295, .745, .003, .048, .0008, new THREE.MeshPhysicalMaterial({ color: 0xaaaebb, metalness: .85, roughness: .22 }));
  pad.position.set(0, .1098, .62); body.add(pad);
  const lip = slab(.46, .03, .004, .012, .001, new THREE.MeshStandardMaterial({ color: 0x70747f, metalness: 1, roughness: .35 }));
  lip.position.set(0, .108, 1.068); body.add(lip);
  for (const [zz, len] of [[-.72, .2], [-.46, .13], [-.28, .13]]) {
    const port = new THREE.Mesh(new THREE.BoxGeometry(.012, .036, len), dark);
    port.position.set(-1.558, .055, zz); body.add(port);
  }
  const hinge = new THREE.Mesh(new THREE.CylinderGeometry(.035, .035, 2.5, 24), dark);
  hinge.rotation.z = Math.PI / 2; hinge.position.set(0, .1, -1.06); body.add(hinge);

  // Lid: turns about the hinge. Closed, it lies over the keys.
  const lid = new THREE.Group();
  lid.position.set(0, .118, -1.06);
  const shell = slab(3.12, 2.14, .058, .13, .012, metal); shell.position.z = 1.07; lid.add(shell);
  const bezel = slab(3.06, 2.08, .002, .11, .0005, glass); bezel.position.set(0, -.002, 1.07); lid.add(bezel);
  const display = new THREE.Mesh(new THREE.PlaneGeometry(2.96, 2.96 * H / W), new THREE.MeshBasicMaterial({ map: screenTexture, toneMapped: false }));
  display.rotation.x = Math.PI / 2;  // faces down when closed, forward when open
  display.position.set(0, -.0035, 1.09);
  lid.add(display);
  // A lily on the lid, cut into the metal.
  const mark = document.createElement("canvas"); mark.width = 400; mark.height = 400;
  const ink = mark.getContext("2d");
  // Separate petals over a floating pad, so it reads as a water lily.
  ink.strokeStyle = ink.fillStyle = "#3f4350";
  ink.lineWidth = 9; ink.lineJoin = "round";
  for (const [angle, length] of [[-84, 130], [84, 130], [-56, 160], [56, 160], [-28, 180], [28, 180], [0, 195]]) {
    ink.save(); ink.translate(200, 255); ink.rotate(angle * Math.PI / 180);
    ink.beginPath(); ink.moveTo(0, 0);
    ink.quadraticCurveTo(-30, -length * .5, 0, -length);
    ink.quadraticCurveTo(30, -length * .5, 0, 0);
    ink.stroke(); ink.restore();
  }
  ink.beginPath(); ink.ellipse(200, 286, 170, 30, 0, .12, Math.PI * 2 - .12); ink.stroke();
  const emblem = new THREE.Mesh(new THREE.PlaneGeometry(.52, .52), new THREE.MeshStandardMaterial({ map: new THREE.CanvasTexture(mark), transparent: true, metalness: 1, roughness: .18 }));
  emblem.rotation.x = -Math.PI / 2; emblem.position.set(0, .0592, 1.07);
  lid.add(emblem);
  body.add(lid);
  return { body, lid, keys, display };
}

function shadow() {
  const c = document.createElement("canvas"); c.width = c.height = 256;
  const x = c.getContext("2d"), g = x.createRadialGradient(128, 128, 20, 128, 128, 128);
  g.addColorStop(0, "#000c"); g.addColorStop(.6, "#0006"); g.addColorStop(1, "#0000");
  x.fillStyle = g; x.fillRect(0, 0, 256, 256);
  const mesh = new THREE.Mesh(new THREE.PlaneGeometry(5.2, 3.8), new THREE.MeshBasicMaterial({ map: new THREE.CanvasTexture(c), transparent: true, depthWrite: false }));
  mesh.rotation.x = -Math.PI / 2; mesh.position.y = -.02;
  return mesh;
}

// Camera by scroll position: where it is, what it looks at, and where on the
// page the laptop sits (shift, as a share of the window) to leave room for words.
const shots = [
  // p,    position,            target,             wide shift,   tall shift
  [0.00, [0, 3.0, 5.2],       [0, 0, .1],        [0, -.22],    [0, -.2]],
  [0.13, [.5, 2.1, 5.4],      [0, .8, -.5],      [-.17, 0],    [0, .16]],
  [0.27, [-.75, 1.3, 1.35],   [-1.02, .1, -.02], [-.14, 0],    [0, .17]],
  [0.35, [-.75, 1.3, 1.35],   [-1.02, .1, -.02], [-.14, 0],    [0, .17]],
  [0.46, [0, 2.2, 2.35],      [-.05, 1.72, -1.5], [-.17, -.03], [0, .14]],
  [0.58, [0, 1.6, 3.5],       [0, 1.05, -1.25],  [-.17, 0],    [0, .16]],
  [0.68, [0, 1.55, 3.2],      [0, 1.0, -1.25],   [-.17, 0],    [0, .16]],
  [0.77, [1.9, 1.9, 4.3],     [0, .95, -.9],     [-.17, 0],    [0, .16]],
  [0.88, [-2.5, 2.1, 4.6],    [0, 1.0, -.7],     [-.17, .04],    [0, .16]],
  [1.00, [0, 3.9, 3.9],       [0, 0, .1],        [0, -.18],    [0, -.16]],
];

function view(p) {
  let i = 0;
  while (i < shots.length - 2 && p > shots[i + 1][0]) i++;
  const a = shots[i], b = shots[i + 1], t = ramp(p, a[0], b[0]);
  return [1, 2, 3, 4].map((k) => a[k].map((v, j) => v + (b[k][j] - v) * t));
}

async function start() {
  const renderer = new THREE.WebGLRenderer({ canvas, antialias: true, alpha: true });
  renderer.setPixelRatio(Math.min(devicePixelRatio, 2));
  renderer.toneMapping = THREE.ACESFilmicToneMapping;

  const wallpaper = new Image();
  wallpaper.src = "assets/lilies.jpg";
  await Promise.all([wallpaper.decode(), document.fonts.load("700 30px Schibsted")]);

  const face = document.createElement("canvas"); face.width = W; face.height = H;
  const pen = face.getContext("2d");
  const texture = new THREE.CanvasTexture(face);
  texture.colorSpace = THREE.SRGBColorSpace; texture.anisotropy = renderer.capabilities.getMaxAnisotropy();

  const scene = new THREE.Scene();
  const pmrem = new THREE.PMREMGenerator(renderer);
  scene.environment = pmrem.fromScene(new RoomEnvironment(), .04).texture;
  const sun = new THREE.DirectionalLight(0xfff1e6, 1.1); sun.position.set(-3, 5, 3); scene.add(sun);
  const rose = new THREE.DirectionalLight(0xf6b9cb, .8); rose.position.set(4, 2, -3); scene.add(rose);
  const mac = laptop(texture);
  scene.add(mac.body, shadow());
  const camera = new THREE.PerspectiveCamera(30, 1, .05, 60);

  let width = 0, height = 0, painted = "", shown = -1, goal = 0;
  const resize = () => {
    width = canvas.clientWidth; height = canvas.clientHeight;
    renderer.setSize(width, height, false);
    shown = -1;
  };
  const read = () => {
    const room = story.offsetHeight - innerHeight;
    goal = clamp(-story.getBoundingClientRect().top / room);
  };

  function render(p, time) {
    const [pos, target, wide, tall] = view(p);
    const aspect = width / height, narrow = aspect < 1;
    const back = Math.max(1, (narrow ? 1.12 : 1.5) / aspect);
    camera.aspect = aspect;
    camera.position.set(...pos).sub(new THREE.Vector3(...target)).multiplyScalar(back).add(new THREE.Vector3(...target));
    camera.lookAt(...target);
    const [sx, sy] = narrow ? tall : wide;
    camera.setViewOffset(width, height, sx * width, sy * height, width, height);

    const open = ramp(p, .03, .14) * (1 - ramp(p, .9, .985));
    mac.lid.rotation.x = -open * THREE.MathUtils.degToRad(104);
    mac.display.visible = open > .02;

    const press = ramp(p, .24, .3) * (1 - ramp(p, .64, .68));
    for (const { key, cap } of Object.values(mac.keys)) {
      key.position.y = .108 - press * .016;
      cap.emissive.setRGB(.55 * press, .16 * press, .3 * press);
    }

    const total = SAID.split(" ").length;
    const s = {
      scene: p > .72 && p < .83 ? "meeting" : "chat",
      words: p >= .83 ? total : Math.floor(ramp(p, .42, .6) * total),
      tidy: p > .65,
      listening: p > .36 && p < .65,
      island: ramp(p, .36, .43) * (1 - ramp(p, .7, .73)) + ramp(p, .83, .86) * (1 - ramp(p, .9, .92)),
      lines: Math.floor(ramp(p, .73, .8) * 4.99),
      offline: p >= .83,
    };
    s.sway = s.listening && !calm ? Math.sin(time / 300) * .17 : 0;
    // Redraw the display only when what's on it has changed.
    const key = JSON.stringify([s.scene, s.words, s.tidy, s.listening, Math.round(s.island * 40), s.lines, s.offline, Math.round(s.sway * 60)]);
    if (key !== painted && open > .02) { draw(pen, s, wallpaper); texture.needsUpdate = true; painted = key; }

    renderer.render(scene, camera);

    chapters.forEach((el) => {
      const a = +el.dataset.from, b = +el.dataset.to;
      const o = (a === 0 ? 1 : ramp(p, a, a + .025)) * (b === 1 ? 1 : 1 - ramp(p, b - .025, b));
      el.style.opacity = o;
      el.style.visibility = o < .01 ? "hidden" : "visible";
      el.style.translate = `0 ${(1 - o) * 14}px`;
    });
    // The side shade is only for scenes with words beside the laptop.
    story.style.setProperty("--shade", (ramp(p, .07, .12) * (1 - ramp(p, .9, .95))).toFixed(2));
    story.dataset.progress = p.toFixed(3);
  }

  let onscreen = true;
  new IntersectionObserver(([e]) => { onscreen = e.isIntersecting; }).observe(story);
  addEventListener("scroll", read, { passive: true });
  addEventListener("resize", () => { resize(); read(); });
  story.classList.remove("still");
  resize(); read();
  shown = goal;
  renderer.setAnimationLoop((time) => {
    if (!onscreen) return;
    // Ease towards the scroll position so wheel steps don't jump.
    const next = shown < 0 || Math.abs(goal - shown) < .0004 ? goal : shown + (goal - shown) * .14;
    const swaying = next > .36 && next < .65 && !calm;
    if (next === shown && !swaying && story.dataset.drawn === `${width}x${height}`) return;
    shown = next;
    render(shown, time);
    story.dataset.drawn = `${width}x${height}`;
  });
}

// Without WebGL, or with motion turned down, the chapters stay as plain text.
if (!calm) start().catch((error) => { console.warn("Story stays still:", error); story.classList.add("still"); });
