const calm = matchMedia("(prefers-reduced-motion: reduce)").matches;
const $ = (s, root = document) => root.querySelector(s);
const $$ = (s, root = document) => [...root.querySelectorAll(s)];

// Give manual interaction priority over autoplay. Each run owns its timers.
function loop(el, play) {
  let active,
    visible = false,
    manual = false;
  function run() {
    active?.abort();
    const controller = new AbortController();
    active = controller;
    const { signal } = controller;
    const wait = (ms) =>
      new Promise((resolve, reject) => {
        signal.throwIfAborted();
        if (calm) return resolve();
        const cancel = () => {
          clearTimeout(timer);
          reject(signal.reason);
        };
        const timer = setTimeout(() => {
          signal.removeEventListener("abort", cancel);
          resolve();
        }, ms);
        signal.addEventListener("abort", cancel, { once: true });
      });
    async function cycle() {
      do {
        await play(wait);
        signal.throwIfAborted();
      } while (!manual && !calm && visible);
    }
    cycle().catch((error) => {
      if (error !== signal.reason) console.error(error);
    });
  }
  const observer = new IntersectionObserver(([entry]) => {
    visible = entry.isIntersecting;
    if (manual) return;
    if (visible) run();
    else active?.abort();
  });
  observer.observe(el);
  return function takeOver(start = true) {
    manual = true;
    observer.disconnect();
    active?.abort();
    if (start) run();
  };
}
async function typeInto(el, text, pace, wait) {
  const words = text.split(" ");
  for (let i = 1; i <= words.length; i++) {
    el.textContent = words.slice(0, i).join(" ");
    await wait(pace);
  }
}

// The app's own lily, ported from SwayingLily.swift: it sways on its stem and
// opens with the voice.
function paintLily(g, w, h, time, voice) {
  const wind =
    Math.sin(time * 1.55) * 0.6 + Math.sin(time * 2.7 + 1.3) * 0.25 + Math.sin(time * 0.47 + 0.4) * 0.35;
  const lean = wind * (0.75 + 0.25 * voice),
    turn = Math.sin(time * 0.83) * 0.8 + Math.sin(time * 1.91 + 2) * 0.2;
  const base = [w * 0.5, h * 0.99],
    head = [w * 0.5 + lean * w * 0.11, h * 0.52 + Math.abs(lean) * h * 0.025],
    bend = [w * 0.5 - lean * w * 0.07, h * 0.76];
  const ramp = (a, b, from, to) => {
    const s = g.createLinearGradient(...a, ...b);
    s.addColorStop(0, from);
    s.addColorStop(1, to);
    return s;
  };
  const petal = (x, y, angle, len, wide, from, to) => {
    g.save();
    g.translate(x, y);
    g.rotate(angle);
    g.beginPath();
    g.moveTo(0, 0);
    g.bezierCurveTo(-wide * 0.75, -len * 0.18, -wide * 0.55, -len * 0.72, 0, -len);
    g.bezierCurveTo(wide * 0.55, -len * 0.72, wide * 0.75, -len * 0.18, 0, 0);
    g.fillStyle = ramp([0, 0], [0, -len], from, to);
    g.fill();
    g.restore();
  };
  const dot = (x, y, rx, ry, colour) => {
    g.beginPath();
    g.ellipse(x, y, rx, ry, 0, 0, 7);
    g.fillStyle = colour;
    g.fill();
  };
  g.beginPath();
  g.moveTo(...base);
  g.quadraticCurveTo(...bend, ...head);
  g.strokeStyle = ramp(base, head, "#2F6B45", "#6FB46B");
  g.lineWidth = Math.max(1.4, h * 0.065);
  g.lineCap = "round";
  g.stroke();
  const joint = [0, 1].map((i) => 0.4096 * base[i] + 0.4608 * bend[i] + 0.1296 * head[i]);
  petal(...joint, 1.02 + Math.sin(time * 1.55 - 0.9) * 0.16, h * 0.3, h * 0.12, "#3F8553", "#8CC97C");
  g.save();
  g.translate(head[0], head[1] + h * 0.07);
  g.rotate(lean * 0.2);
  const reach = h * 0.47,
    open = 0.78 + 0.3 * voice;
  [
    [[-1.38, 1.38], 0.82, 0.34, "#B84C7E", "#E57BA3"],
    [[-0.88, -0.3, 0.3, 0.88], 1, 0.38, "#D9628F", "#F4A9C4"],
    [[-0.55, 0.02, 0.55], 0.82, 0.36, "#EC86AB", "#FFE0E9"],
  ].forEach(([angles, len, wide, from, to], ring) =>
    angles.forEach((angle, i) => {
      const facing = 1 - 0.16 * turn * Math.sign(angle),
        shiver = Math.sin(time * 3.1 + i * 1.9 + ring) * 0.035;
      petal(
        0,
        0,
        angle * open * facing + turn * 0.17 + shiver,
        reach * len * (0.96 + 0.04 * facing),
        reach * wide * facing,
        from,
        to,
      );
    }),
  );
  const hx = turn * reach * 0.09,
    hy = -reach * 0.12;
  for (let d = -2; d <= 2; d++)
    dot(
      hx + d * reach * 0.075,
      hy - reach * (0.13 - 0.025 * Math.abs(d)),
      reach * 0.045,
      reach * 0.045,
      "#FFD76A",
    );
  dot(hx, hy, reach * 0.19, reach * 0.1, "#F5B729");
  g.restore();
}
(() => {
  const flowers = $$("canvas.lily"),
    seen = new Set();
  const draw = (c, time) => {
    const w = c.clientWidth,
      h = c.clientHeight,
      dpr = Math.min(devicePixelRatio || 1, 2);
    if (!w) return;
    if (c.width !== Math.round(w * dpr)) {
      c.width = Math.round(w * dpr);
      c.height = Math.round(h * dpr);
    }
    const g = c.getContext("2d");
    g.setTransform(dpr, 0, 0, dpr, 0, 0);
    g.clearRect(0, 0, w, h);
    const talking = c.closest('[data-state="listening"], .pill');
    paintLily(g, w, h, time, talking ? 0.45 + 0.35 * Math.sin(time * 7) * Math.sin(time * 2.3) : 0);
  };
  let frame,
    last = 0;
  function tick(now) {
    if (now - last > 32) {
      last = now;
      seen.forEach((c) => draw(c, now / 1000));
    }
    frame = requestAnimationFrame(tick);
  }
  const watch = new IntersectionObserver((entries) => {
    for (const { target, isIntersecting } of entries) {
      if (isIntersecting) {
        seen.add(target);
        if (calm) draw(target, 0);
      } else seen.delete(target);
    }
    if (!seen.size) {
      cancelAnimationFrame(frame);
      frame = null;
    } else if (!calm && !frame) frame = requestAnimationFrame(tick);
  });
  flowers.forEach((c) => watch.observe(c));
})();

// A simulated dictation. No recording or microphone permission is needed.
(() => {
  const hero = $(".hero");
  $$(".switch button").forEach((button) =>
    button.addEventListener("click", () => {
      const pond = hero.classList.toggle("pond");
      $("#painting").textContent = pond ? "Water-lily Pond, 1917–1919" : "Water Lilies, 1906";
      $("#count").textContent = pond ? "02 / 02" : "01 / 02";
    }),
  );
  const sample = $("#sample"),
    status = $(".status", sample),
    text = $(".transcript"),
    key = $("#hold");
  const meter = $(".meter");
  for (let i = 0; i < 21; i++) {
    const bar = meter.appendChild(document.createElement("i"));
    bar.style.setProperty(
      "--h",
      Math.round(5 + 17 * Math.abs(Math.sin(i * 0.71) * Math.cos(i * 0.21))) + "px",
    );
    bar.style.setProperty("--delay", -i * 0.13 + "s");
  }
  const lines = [
    ["um let’s meet by the water at one", "Let’s meet by the water at one."],
    ["bring the camera no wait I’ll bring mine", "I’ll bring the camera."],
    ["the garden opens at nine thirty tomorrow", "The garden opens at 9:30 tomorrow."],
  ];
  let turn = 0,
    heldBy = null;
  function show(listening) {
    sample.dataset.state = listening ? "listening" : "done";
    status.textContent = listening ? "Listening" : "Typed";
  }
  function finish() {
    show(false);
    text.textContent = lines[turn][1];
    turn = (turn + 1) % lines.length;
  }
  const replay = loop(sample, async (wait) => {
    if (!calm || heldBy !== null) {
      show(true);
      await typeInto(text, lines[turn][0], 260, wait);
      if (heldBy !== null) return;
      await wait(500);
    }
    finish();
    await wait(3600);
  });
  function start(input) {
    if (heldBy !== null) return;
    heldBy = input;
    key.classList.add("down");
    replay();
  }
  function stop(input) {
    if (heldBy === null || input !== heldBy) return;
    replay(false);
    heldBy = null;
    key.classList.remove("down");
    finish();
  }
  key.addEventListener("pointerdown", (e) => {
    if (e.button !== 0 || !e.isPrimary) return;
    key.setPointerCapture(e.pointerId);
    start(e.pointerId);
  });
  for (const event of ["pointerup", "lostpointercapture", "pointercancel"])
    key.addEventListener(event, (e) => stop(e.pointerId));
  key.addEventListener("keydown", (e) => {
    if (e.key !== " " && e.key !== "Enter") return;
    e.preventDefault();
    if (!e.repeat) start(e.key);
  });
  key.addEventListener("keyup", (e) => stop(e.key));
  key.addEventListener("blur", () => stop(heldBy));
  window.addEventListener("blur", () => stop(heldBy));
})();

// The same dictation, in different apps.
(() => {
  const win = $(".app"),
    title = $("#apptitle"),
    text = $("#apptext"),
    tabs = $$(".anywhere .tabs button");
  const apps = {
    mail: ["New message", "Hi all, the new build is ready. Try it today and tell me what feels slow."],
    notes: ["Saturday", "Buy oat milk, sourdough and lemons. Call the framer about the big print."],
    code: ["site.js", "Play each demo only while it is on screen, and stop politely when it leaves."],
  };
  let current = "mail",
    picked = false;
  const names = Object.keys(apps);
  const replay = loop(win, async (wait) => {
    win.dataset.app = current;
    title.textContent = apps[current][0];
    tabs.forEach((t) => t.setAttribute("aria-pressed", t.dataset.app === current));
    await typeInto(text, apps[current][1], 160, wait);
    await wait(2200);
    if (!picked) current = names[(names.indexOf(current) + 1) % names.length];
  });
  tabs.forEach((t) =>
    t.addEventListener("click", () => {
      picked = true;
      current = t.dataset.app;
      replay();
    }),
  );
})();

// Keys: hold, tap and cancel.
(() => {
  const panel = $(".speak"),
    board = $(".board"),
    island = $(".notch", board),
    status = $(".status", board),
    out = $(".output"),
    buttons = $$(".ways button"),
    keys = Object.fromEntries($$("[data-key]", board).map((k) => [k.dataset.key, k]));
  let way = 0,
    picked = false;
  const press = (names, down) => names.forEach((n) => keys[n].classList.toggle("down", down));
  const state = (name, text) => {
    island.dataset.state = name;
    status.textContent = text;
  };
  const say = (text, empty = false) => {
    out.textContent = text;
    out.classList.toggle("empty", empty);
  };
  const both = ["fn", "control"];
  const replay = loop(panel, async (wait) => {
    buttons.forEach((b, i) => b.setAttribute("aria-pressed", i === way));
    press([...both, "esc"], false);
    state("idle", "Monet");
    say("Your words land here.", true);
    await wait(700);
    press(both, true);
    state("listening", "Listening");
    if (way === 1) {
      await wait(220);
      press(both, false);
      state("listening", "Hands-free");
    }
    out.classList.remove("empty");
    await typeInto(out, "Let's meet by the pond at six and walk home.", 190, wait);
    await wait(500);
    if (way === 2) {
      press(both, false);
      press(["esc"], true);
      state("idle", "Cancelled");
      say("Nothing typed.", true);
      await wait(260);
      press(["esc"], false);
    } else {
      if (way === 1) {
        press(both, true);
        await wait(220);
      }
      press(both, false);
      state("done", "Typed 10 words");
    }
    await wait(2200);
    if (!picked) way = (way + 1) % buttons.length;
  });
  buttons.forEach((b, i) =>
    b.addEventListener("click", () => {
      picked = true;
      way = i;
      replay();
    }),
  );
})();

// One sentence that turns from what was said into what was typed.
(() => {
  const line = $(".sentence"),
    tally = $(".tally"),
    modes = $$(".flip button"),
    engines = $$(".engines button");
  // [said, typed]: an empty second half is a word that gets dropped.
  const parts = [
    ["um ", ""],
    ["can ", "Can "],
    ["we "],
    ["move "],
    ["the "],
    ["review "],
    ["to "],
    ["friday ", ""],
    ["no wait ", ""],
    ["thursday ", "Thursday "],
    ["at "],
    ["like ", ""],
    ["three thirty", "3:30?"],
  ];
  const words = parts.map(([said, typed]) => {
    const el = line.appendChild(document.createElement("span"));
    el.className = "w";
    el.textContent = said;
    return { el, said, typed: typed ?? said };
  });
  let mode;
  const show = (mode) => {
    const neat = mode === "typed";
    modes.forEach((b) => b.setAttribute("aria-pressed", b.dataset.mode === mode));
    words.forEach(({ el, said, typed }) => {
      el.setAttribute("aria-hidden", neat && !typed);
      el.style.width = "";
      el.classList.remove("gone", "fixed", "extra");
      el.textContent = neat && typed ? typed : said;
      if (!typed) el.classList.add("extra");
      if (neat && typed && typed !== said) el.classList.add("fixed");
    });
    if (neat) {
      const removed = words.filter((w) => !w.typed).map((w) => w.el);
      const widths = removed.map((el) => el.offsetWidth);
      removed.forEach((el, i) => (el.style.width = widths[i] + "px"));
      // Commit the starting widths once before animating them together.
      void line.offsetWidth;
      removed.forEach((el) => el.classList.add("gone"));
    }
    tally.textContent = neat
      ? "The filler is gone, your change of mind is kept, and the time reads as a time."
      : "The words in pink are the ones that shouldn't be sent.";
  };
  const replay = loop($(".sheet"), async (wait) => {
    if (mode) return show(mode);
    if (!calm) {
      show("said");
      await wait(2600);
    }
    show("typed");
    await wait(4200);
  });
  modes.forEach((b) =>
    b.addEventListener("click", () => {
      mode = b.dataset.mode;
      replay();
    }),
  );
  engines.forEach((b) =>
    b.addEventListener("click", () => {
      engines.forEach((x) => x.setAttribute("aria-pressed", x === b));
      mode = null;
      replay();
    }),
  );
})();

// A meeting being written down.
(() => {
  const box = $(".recorder"),
    wave = $(".wave", box),
    line = $(".timeline", box),
    list = $(".lines", box),
    time = $(".rectime", box);
  const bars = (el, n) => Array.from({ length: n }, () => el.appendChild(document.createElement("i")));
  const big = bars(wave, 56),
    small = bars($(".wave.small"), 30);
  const shape = (i) => 14 + 80 * Math.abs(Math.sin(i * 0.62) * Math.cos(i * 0.23));
  small.forEach((b, i) => {
    b.style.height = `${shape(i)}%`;
    b.style.background = "#7FA372";
  });
  const people = { Asha: "#3F77AD", Ravi: "#A94E2C", Meera: "#447241" };
  const script = [
    ["Asha", "Let's ship the new indicator this week.", 30],
    ["Ravi", "I'll check it on the older laptop first.", 24],
    ["Meera", "Then I can write the release notes on Friday.", 28],
    ["Asha", "Perfect. Tell us by Wednesday.", 18],
  ];
  loop(box, async (wait) => {
    list.replaceChildren();
    line.replaceChildren();
    let second = 0;
    for (const [who, text, share] of script) {
      const part = line.appendChild(document.createElement("i"));
      part.style.background = people[who];
      const item = list.appendChild(document.createElement("li"));
      const name = item.appendChild(document.createElement("b"));
      name.textContent = who;
      name.style.color = people[who];
      const words = item.appendChild(document.createElement("span"));
      requestAnimationFrame(() => {
        part.style.width = `${share - 1}%`;
      });
      const parts = text.split(" ");
      for (let i = 1; i <= parts.length; i++) {
        words.textContent = parts.slice(0, i).join(" ");
        big.forEach((b) => {
          b.style.height = `${12 + Math.random() * 80}%`;
          b.style.background = people[who];
        });
        time.textContent = `0:${String(++second).padStart(2, "0")}`;
        await wait(200);
      }
      if (calm) part.style.width = `${share - 1}%`;
    }
    big.forEach((b, i) => {
      b.style.height = `${shape(i) * 0.5}%`;
      b.style.background = "";
    });
    await wait(3500);
  });
})();

// The model tiles.
(() => {
  const lang = $("#lang"),
    phrase = $("#phrase"),
    live = $("#live");
  const samples = [
    ["French", "Où est la gare ?"],
    ["Hindi", "मुझे पानी चाहिए"],
    ["Spanish", "Nos vemos mañana"],
    ["German", "Bis später"],
  ];
  let i = 0;
  loop($(".one"), async (wait) => {
    [lang.textContent, phrase.textContent] = samples[i++ % samples.length];
    await wait(2200);
  });
  loop($(".two"), async (wait) => {
    await typeInto(live, "Pick up the cake on the way home", 260, wait);
    await wait(2000);
  });
})();

// Screens of the app.
(() => {
  const tabs = $$(".gallery [role=tab]"),
    screen = $("#screen"),
    caption = $("#caption"),
    panel = $("#shot");
  let swap;
  function select(tab) {
    tabs.forEach((t) => {
      t.setAttribute("aria-selected", t === tab);
      t.tabIndex = t === tab ? 0 : -1;
    });
    panel.setAttribute("aria-labelledby", tab.id);
    if (screen.getAttribute("src") === "assets/" + tab.dataset.src + ".jpg") {
      clearTimeout(swap);
      screen.classList.remove("leaving");
      return;
    }
    screen.classList.add("leaving");
    clearTimeout(swap);
    swap = setTimeout(
      () => {
        screen.src = `assets/${tab.dataset.src}.jpg`;
        screen.alt = tab.dataset.alt;
        caption.textContent = tab.dataset.caption;
        screen
          .decode()
          .catch(() => {})
          .then(() => {
            if (tab.getAttribute("aria-selected") === "true") screen.classList.remove("leaving");
          });
      },
      calm ? 0 : 220,
    );
  }
  tabs.forEach((tab, i) => {
    tab.addEventListener("click", () => select(tab));
    tab.addEventListener("keydown", (e) => {
      const step = { ArrowRight: 1, ArrowLeft: -1 }[e.key];
      if (!step) return;
      e.preventDefault();
      const to = tabs[(i + step + tabs.length) % tabs.length];
      to.focus();
      select(to);
    });
  });
})();

// The real star count, once the repository is public. Nothing is shown until then.
fetch("https://api.github.com/repos/anurag12-webster/monet-mac")
  .then((r) => (r.ok ? r.json() : null))
  .then((repo) => {
    if (!repo?.stargazers_count) return;
    const stars = $("#stars");
    stars.textContent = new Intl.NumberFormat("en", { notation: "compact" }).format(repo.stargazers_count);
    stars.hidden = false;
  })
  .catch(() => {});
