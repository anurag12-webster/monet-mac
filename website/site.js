const calm = matchMedia("(prefers-reduced-motion: reduce)").matches;
const $ = (s, root = document) => root.querySelector(s);
const $$ = (s, root = document) => [...root.querySelectorAll(s)];
const sleep = (ms) => new Promise((r) => setTimeout(r, calm ? 0 : ms));

// Runs a demo over and over while it is on screen. With motion turned down it
// runs once, instantly, and rests on the finished picture.
function loop(el, play) {
  let seen = false, running = false;
  new IntersectionObserver(async ([e]) => {
    seen = e.isIntersecting;
    if (!seen || running) return;
    running = true;
    do { await play(); } while (seen && !calm);
    running = calm;
  }, { threshold: .25 }).observe(el);
}
async function typeInto(el, text, pace = 150, alive = () => true) {
  const words = text.split(" ");
  for (let i = 1; i <= words.length && alive(); i++) { el.textContent = words.slice(0, i).join(" "); await sleep(pace); }
}

// The app's own lily, ported from SwayingLily.swift: it sways on its stem and
// opens with the voice.
function paintLily(g, w, h, time, voice) {
  const wind = Math.sin(time * 1.55) * .6 + Math.sin(time * 2.7 + 1.3) * .25 + Math.sin(time * .47 + .4) * .35;
  const lean = wind * (.75 + .25 * voice), turn = Math.sin(time * .83) * .8 + Math.sin(time * 1.91 + 2) * .2;
  const base = [w * .5, h * .99], head = [w * .5 + lean * w * .11, h * .52 + Math.abs(lean) * h * .025], bend = [w * .5 - lean * w * .07, h * .76];
  const ramp = (a, b, from, to) => { const s = g.createLinearGradient(...a, ...b); s.addColorStop(0, from); s.addColorStop(1, to); return s; };
  const petal = (x, y, angle, len, wide, from, to) => {
    g.save(); g.translate(x, y); g.rotate(angle); g.beginPath(); g.moveTo(0, 0);
    g.bezierCurveTo(-wide * .75, -len * .18, -wide * .55, -len * .72, 0, -len);
    g.bezierCurveTo(wide * .55, -len * .72, wide * .75, -len * .18, 0, 0);
    g.fillStyle = ramp([0, 0], [0, -len], from, to); g.fill(); g.restore();
  };
  const dot = (x, y, rx, ry, colour) => { g.beginPath(); g.ellipse(x, y, rx, ry, 0, 0, 7); g.fillStyle = colour; g.fill(); };
  g.beginPath(); g.moveTo(...base); g.quadraticCurveTo(...bend, ...head);
  g.strokeStyle = ramp(base, head, "#2F6B45", "#6FB46B"); g.lineWidth = Math.max(1.4, h * .065); g.lineCap = "round"; g.stroke();
  const joint = [0, 1].map((i) => .4096 * base[i] + .4608 * bend[i] + .1296 * head[i]);
  petal(...joint, 1.02 + Math.sin(time * 1.55 - .9) * .16, h * .3, h * .12, "#3F8553", "#8CC97C");
  g.save(); g.translate(head[0], head[1] + h * .07); g.rotate(lean * .2);
  const reach = h * .47, open = .78 + .3 * voice;
  [[[-1.38, 1.38], .82, .34, "#B84C7E", "#E57BA3"], [[-.88, -.3, .3, .88], 1, .38, "#D9628F", "#F4A9C4"], [[-.55, .02, .55], .82, .36, "#EC86AB", "#FFE0E9"]]
    .forEach(([angles, len, wide, from, to], ring) => angles.forEach((angle, i) => {
      const facing = 1 - .16 * turn * Math.sign(angle), shiver = Math.sin(time * 3.1 + i * 1.9 + ring) * .035;
      petal(0, 0, angle * open * facing + turn * .17 + shiver, reach * len * (.96 + .04 * facing), reach * wide * facing, from, to);
    }));
  const hx = turn * reach * .09, hy = -reach * .12;
  for (let d = -2; d <= 2; d++) dot(hx + d * reach * .075, hy - reach * (.13 - .025 * Math.abs(d)), reach * .045, reach * .045, "#FFD76A");
  dot(hx, hy, reach * .19, reach * .1, "#F5B729");
  g.restore();
}
(() => {
  const flowers = $$("canvas.lily"), seen = new Set();
  const draw = (c, time) => {
    const w = c.clientWidth, h = c.clientHeight, dpr = Math.min(devicePixelRatio || 1, 2);
    if (!w) return;
    if (c.width !== Math.round(w * dpr)) { c.width = Math.round(w * dpr); c.height = Math.round(h * dpr); }
    const g = c.getContext("2d"); g.setTransform(dpr, 0, 0, dpr, 0, 0); g.clearRect(0, 0, w, h);
    const talking = c.closest('[data-state="listening"], .pill');
    paintLily(g, w, h, time, talking ? .45 + .35 * Math.sin(time * 7) * Math.sin(time * 2.3) : 0);
  };
  const watch = new IntersectionObserver((es) => es.forEach((e) => { e.isIntersecting ? seen.add(e.target) : seen.delete(e.target); if (calm) draw(e.target, 0); }));
  flowers.forEach((c) => watch.observe(c));
  let last = 0;
  if (!calm) requestAnimationFrame(function tick(now) {
    if (now - last > 32) { last = now; seen.forEach((c) => draw(c, now / 1000)); }
    requestAnimationFrame(tick);
  });
})();

// The hero: a message dictated, tidied and sent. Holding the button takes over.
(() => {
  const mac = $(".mac"), island = $(".notch", mac), status = $(".status", mac), clock = $(".clock", mac),
    heard = $(".heard", mac), typed = $(".typed", mac), reply = $(".me", mac), key = $("#hold");
  const lines = [
    ["um yes lunch at uh one works I'll grab the table by the window", "Yes, lunch at one works. I'll grab the table by the window."],
    ["sounds lovely uh bring the camera no wait I'll bring mine", "Sounds lovely, I'll bring mine."],
    ["running like ten minutes late order me a lemonade", "Running ten minutes late. Order me a lemonade."],
  ];
  let turn = 0, take = 0, held = false;
  const state = (name, text) => { island.dataset.state = name; status.textContent = text; };
  const listen = async (raw, alive) => {
    state("listening", "Listening"); heard.textContent = ""; clock.textContent = "0:00";
    const words = raw.split(" ");
    for (let i = 1; i <= words.length && alive(); i++) {
      const line = document.createElement("bdi");
      line.textContent = words.slice(0, i).join(" ");
      heard.replaceChildren(line);
      clock.textContent = `0:0${Math.min(9, Math.ceil(i / 3))}`;
      await sleep(210);
    }
  };
  const finish = async (tidy, alive) => {
    state("done", `Typed ${tidy.split(" ").length} words`);
    typed.textContent = tidy;
    await sleep(1300); if (!alive()) return;
    typed.textContent = ""; reply.textContent = tidy; reply.hidden = false;
    state("idle", "Monet");
    await sleep(2600); if (!alive()) return;
    reply.hidden = true;
  };
  loop(mac, async () => {
    const mine = ++take, alive = () => mine === take && !held;
    const [raw, tidy] = lines[turn % lines.length];
    if (held) return sleep(300);
    await sleep(900); if (!alive()) return;
    await listen(raw, alive); await sleep(500); if (!alive()) return;
    await finish(tidy, alive);
    if (alive()) turn++;
  });
  function start() {
    if (held) return;
    held = true; const mine = ++take;
    key.classList.add("down"); reply.hidden = true; typed.textContent = "";
    mac.scrollIntoView({ block: "nearest", behavior: calm ? "auto" : "smooth" });
    listen(lines[turn % lines.length][0], () => held && mine === take);
  }
  async function stop() {
    if (!held) return;
    const mine = take;
    key.classList.remove("down");
    await finish(lines[turn++ % lines.length][1], () => mine === take);
    if (mine === take) held = false;
  }
  key.addEventListener("pointerdown", (e) => { if (e.button === 0) { key.setPointerCapture(e.pointerId); held = false; start(); } });
  key.addEventListener("keydown", (e) => { if ((e.key === " " || e.key === "Enter") && !e.repeat) { e.preventDefault(); held = false; start(); } });
  ["pointerup", "pointercancel", "keyup", "blur"].forEach((n) => key.addEventListener(n, () => key.classList.contains("down") && stop()));
})();

// The same dictation, in different apps.
(() => {
  const win = $(".app"), title = $("#apptitle"), text = $("#apptext"), tabs = $$(".anywhere .tabs button");
  const apps = {
    mail: ["New message", "Hi all, the new build is ready. Try it today and tell me what feels slow."],
    notes: ["Saturday", "Buy oat milk, sourdough and lemons. Call the framer about the big print."],
    code: ["site.js", "Play each demo only while it is on screen, and stop politely when it leaves."],
  };
  let current = "mail", take = 0, picked = false;
  const show = (name) => {
    current = name; win.dataset.app = name; title.textContent = apps[name][0]; text.textContent = "";
    tabs.forEach((t) => t.setAttribute("aria-pressed", t.dataset.app === name));
  };
  tabs.forEach((t) => t.addEventListener("click", () => { picked = true; const mine = ++take; show(t.dataset.app); typeInto(text, apps[current][1], 150, () => mine === take); }));
  loop(win, async () => {
    if (picked) { await sleep(6000); picked = false; return; }
    const mine = ++take, alive = () => mine === take;
    show(current);
    await typeInto(text, apps[current][1], 160, alive);
    await sleep(2200); if (!alive() || calm) return;
    const names = Object.keys(apps);
    current = names[(names.indexOf(current) + 1) % names.length];
  });
})();

// Keys: hold, tap and cancel.
(() => {
  const panel = $(".speak"), board = $(".board"), island = $(".notch", board), status = $(".status", board), out = $(".output"),
    buttons = $$(".ways button"), keys = Object.fromEntries($$("[data-key]", board).map((k) => [k.dataset.key, k]));
  let way = 0, take = 0;
  const press = (names, down) => names.forEach((n) => keys[n].classList.toggle("down", down));
  const state = (name, text) => { island.dataset.state = name; status.textContent = text; };
  const say = (text, empty = false) => { out.textContent = text; out.classList.toggle("empty", empty); };
  const both = ["fn", "control"];
  async function run(mine) {
    const alive = () => mine === take;
    const step = async (ms) => { await sleep(ms); return alive(); };
    buttons.forEach((b, i) => b.setAttribute("aria-pressed", i === way));
    press([...both, "esc"], false); state("idle", "Monet"); say("Your words land here.", true);
    if (!await step(700)) return;
    press(both, true); state("listening", "Listening");
    if (way === 1) { if (!await step(220)) return; press(both, false); state("listening", "Hands-free"); }
    out.classList.remove("empty");
    await typeInto(out, "Let's meet by the pond at six and walk home.", 190, alive);
    if (!await step(500)) return;
    if (way === 2) {
      press(both, false); press(["esc"], true); state("idle", "Cancelled"); say("Nothing typed.", true);
      if (!await step(260)) return; press(["esc"], false);
    } else {
      if (way === 1) { press(both, true); if (!await step(220)) return; }
      press(both, false); state("done", "Typed 10 words");
    }
    await step(2200);
  }
  buttons.forEach((b, i) => b.addEventListener("click", () => { way = i; run(++take); }));
  loop(panel, async () => {
    const mine = ++take;
    await run(mine);
    if (mine === take && !calm) way = (way + 1) % buttons.length;
    else await sleep(5000);
  });
})();

// One sentence that turns from what was said into what was typed.
(() => {
  const line = $(".sentence"), tally = $(".tally"), modes = $$(".flip button"), engines = $$(".engines button");
  // [said, typed]: an empty second half is a word that gets dropped.
  const parts = [["um ", ""], ["can ", "Can "], ["we "], ["move "], ["the "], ["review "], ["to "], ["friday ", ""], ["no wait ", ""], ["thursday ", "Thursday "], ["at "], ["like ", ""], ["three thirty", "3:30?"]];
  const words = parts.map(([said, typed]) => {
    const el = line.appendChild(document.createElement("span"));
    el.className = "w"; el.textContent = said;
    return { el, said, typed: typed ?? said };
  });
  let take = 0;
  const show = (mode) => {
    const neat = mode === "typed";
    modes.forEach((b) => b.setAttribute("aria-pressed", b.dataset.mode === mode));
    words.forEach(({ el, said, typed }) => {
      el.style.width = ""; el.classList.remove("gone", "fixed", "extra");
      el.textContent = neat && typed ? typed : said;
      if (!typed) el.classList.add("extra");
      if (neat && typed && typed !== said) el.classList.add("fixed");
    });
    if (neat) words.filter((w) => !w.typed).forEach(({ el }) => { el.style.width = `${el.offsetWidth}px`; el.offsetWidth; el.classList.add("gone"); });
    tally.textContent = neat ? "The filler is gone, your change of mind is kept, and the time reads as a time." : "The words in pink are the ones that shouldn't be sent.";
  };
  show("said");
  modes.forEach((b) => b.addEventListener("click", () => { take = -1; show(b.dataset.mode); }));
  engines.forEach((b) => b.addEventListener("click", () => {
    engines.forEach((x) => x.setAttribute("aria-pressed", x === b));
    show("said"); setTimeout(() => show("typed"), calm ? 0 : 700);
  }));
  loop($(".sheet"), async () => {
    if (take < 0 || calm) { if (calm && take >= 0) show("typed"); return sleep(1000); }
    show("said"); await sleep(2600); if (take < 0) return;
    show("typed"); await sleep(4200);
  });
})();

// A meeting being written down.
(() => {
  const box = $(".recorder"), wave = $(".wave", box), line = $(".timeline", box), list = $(".lines", box), time = $(".rectime", box);
  const bars = (el, n) => Array.from({ length: n }, () => el.appendChild(document.createElement("i")));
  const big = bars(wave, 56), small = bars($(".wave.small"), 30);
  const shape = (i) => 14 + 80 * Math.abs(Math.sin(i * .62) * Math.cos(i * .23));
  small.forEach((b, i) => { b.style.height = `${shape(i)}%`; b.style.background = "#7FA372"; });
  const people = { Asha: "#3F77AD", Ravi: "#A94E2C", Meera: "#447241" };
  const script = [["Asha", "Let's ship the new indicator this week.", 30], ["Ravi", "I'll check it on the older laptop first.", 24],
    ["Meera", "Then I can write the release notes on Friday.", 28], ["Asha", "Perfect. Tell us by Wednesday.", 18]];
  loop(box, async () => {
    list.replaceChildren(); line.replaceChildren();
    let second = 0;
    for (const [who, text, share] of script) {
      const part = line.appendChild(document.createElement("i"));
      part.style.background = people[who];
      const item = list.appendChild(document.createElement("li"));
      const name = item.appendChild(document.createElement("b"));
      name.textContent = who; name.style.color = people[who];
      const words = item.appendChild(document.createElement("span"));
      requestAnimationFrame(() => { part.style.width = `${share - 1}%`; });
      const parts = text.split(" ");
      for (let i = 1; i <= parts.length; i++) {
        words.textContent = parts.slice(0, i).join(" ");
        big.forEach((b) => { b.style.height = `${12 + Math.random() * 80}%`; b.style.background = people[who]; });
        time.textContent = `0:${String(++second).padStart(2, "0")}`;
        await sleep(200);
      }
      if (calm) part.style.width = `${share - 1}%`;
    }
    big.forEach((b, i) => { b.style.height = `${shape(i) * .5}%`; b.style.background = ""; });
    await sleep(3500);
  });
})();

// The model tiles.
(() => {
  const lang = $("#lang"), phrase = $("#phrase"), live = $("#live");
  const samples = [["French", "Où est la gare ?"], ["Hindi", "मुझे पानी चाहिए"], ["Spanish", "Nos vemos mañana"], ["German", "Bis später"]];
  let i = 0;
  loop($(".one"), async () => { [lang.textContent, phrase.textContent] = samples[i++ % samples.length]; await sleep(2200); });
  loop($(".two"), async () => { await typeInto(live, "Pick up the cake on the way home", 260); await sleep(2000); });
})();

// Screens of the app.
(() => {
  const tabs = $$("[role=tab]"), screen = $("#screen"), caption = $("#caption"), panel = $("#shot");
  let swap;
  function select(tab) {
    tabs.forEach((t) => { t.setAttribute("aria-selected", t === tab); t.tabIndex = t === tab ? 0 : -1; });
    panel.setAttribute("aria-labelledby", tab.id);
    screen.classList.add("leaving");
    clearTimeout(swap);
    swap = setTimeout(() => {
      screen.src = `assets/${tab.dataset.src}.jpg`;
      screen.alt = tab.dataset.alt;
      caption.textContent = tab.dataset.caption;
      screen.decode().catch(() => {}).then(() => screen.classList.remove("leaving"));
    }, calm ? 0 : 220);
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
