// The app's painting (Sources/Monet/Design/Monet.swift), redone for a canvas.
(() => {
  const dusk = {
    ground: ["#2E4064", "#1C3342", "#16303A"],
    top: ["#2E4468", "#36507A", "#473F6E", "#2C5670", "#574A78"],
    low: ["#14283A", "#173246", "#1D3F44", "#22344F", "#24463C"],
    greens: ["#2F5A41", "#3D6B45", "#254B3C", "#4A7A4C"],
  };

  function paint(canvas) {
    const w = canvas.clientWidth, h = canvas.clientHeight;
    if (!w || !h) return;
    const scale = Math.min(devicePixelRatio || 1, 2);
    canvas.width = w * scale;
    canvas.height = h * scale;
    const c = canvas.getContext("2d");
    c.scale(scale, scale);

    let seed = 11;
    const random = () => {
      seed = (seed + 0x6d2b79f5) | 0;
      let t = Math.imul(seed ^ (seed >>> 15), 1 | seed);
      t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
      return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
    };
    const between = (a, b) => a + random() * (b - a);
    const pick = (list) => list[Math.floor(random() * list.length)];
    const dab = (x, y, dw, dh, colour, alpha = 1, angle = 0) => {
      c.save();
      c.translate(x, y);
      c.rotate(angle);
      c.globalAlpha = alpha;
      c.fillStyle = colour;
      c.beginPath();
      c.roundRect(-dw / 2, -dh / 2, dw, dh, dh / 2);
      c.fill();
      c.restore();
    };
    const pad = (x, y, rx, ry) => {
      for (let i = 0; i < rx * 2.6; i++) {
        const a = between(0, 6.283), d = Math.sqrt(random());
        if (a > 5.5 && a < 6) continue;
        dab(x + Math.cos(a) * d * rx, y + Math.sin(a) * d * ry, between(rx * 0.12, rx * 0.22),
          between(rx * 0.06, rx * 0.09), pick(dusk.greens), 1, between(-0.2, 0.2));
      }
    };
    const lily = (x, y, s) => {
      for (const [count, length, lift, colours] of [
        [11, 150, 0, ["#F2A9C0", "#E98BB0"]], [8, 112, 22, ["#F8C7D4", "#FBDDE2"]], [5, 68, 44, ["#FFF0EE", "#FDE7D9"]],
      ]) {
        for (let i = 0; i < count; i++) {
          const a = -Math.PI + (i / (count - 1)) * Math.PI;
          for (let step = 0; step < 7; step++) {
            const d = (length * step * s) / 7;
            dab(x + Math.cos(a) * d, y - lift * s + Math.sin(a) * d * 0.72, (46 - step * 2) * s, (32 - step * 3) * s, pick(colours), 1, a);
          }
        }
      }
      for (let i = 0; i < 60; i++) {
        dab(x + between(-34, 34) * s, y - 57 * s + between(-20, 12) * s, between(14, 24) * s, between(8, 13) * s,
          pick(["#FFD24A", "#FFB52E", "#FFE58A"]), 1, between(-1, 1));
      }
    };

    const ground = c.createLinearGradient(0, 0, 0, h);
    dusk.ground.forEach((colour, i) => ground.addColorStop([0, 0.55, 1][i], colour));
    c.fillStyle = ground;
    c.fillRect(0, 0, w, h);
    for (let i = 0; i < (w * h) / 260; i++) {
      const x = between(-20, w + 20), y = between(0, h);
      dab(x, y, between(34, 80), between(10, 19), pick(y < h * 0.4 + between(-110, 110) ? dusk.top : dusk.low), 0.8, between(-0.22, 0.22));
    }

    const small = w < 760;
    pad(w * 0.05, h * 0.965, small ? 80 : 130, small ? 28 : 44);
    pad(w * 0.9, h * 0.2, small ? 60 : 100, small ? 20 : 32);
    pad(w * 0.8, h * 0.92, small ? 110 : 190, small ? 36 : 62);
    lily(w * 0.81, h * 0.9, small ? 0.5 : 0.75);
    lily(w * 0.06, h * 0.958, small ? 0.25 : 0.36);
  }

  const canvases = [...document.querySelectorAll("canvas.pond")];
  let width = 0;
  const all = () => { width = innerWidth; canvases.forEach(paint); };
  all();
  // Phones change height as the address bar moves; only a new width repaints.
  let timer;
  addEventListener("resize", () => {
    clearTimeout(timer);
    timer = setTimeout(() => innerWidth !== width && all(), 200);
  });
})();
