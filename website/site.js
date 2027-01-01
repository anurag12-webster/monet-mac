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

// The hero: a message dictated, tidied and sent. Holding the button takes over.
(() => {
  const mac = $(".mac"), island = $(".island", mac), status = $(".status", mac), clock = $(".clock", mac),
    heard = $(".heard", mac), typed = $(".typed", mac), reply = $(".me", mac), key = $("#hold");
  const lines = [
    ["um yes lunch at uh one works I'll grab the table by the window", "Yes, lunch at one works. I'll grab the table by the window."],
    ["sounds lovely uh bring the camera no wait I'll bring mine", "Sounds lovely, I'll bring mine."],
    ["running like ten minutes late order me a lemonade", "Running ten minutes late. Order me a lemonade."],
  ];
  let turn = 0, take = 0, held = false;

  const state = (name, text) => { island.dataset.state = name; status.textContent = text; };
  const listen = async (raw, alive) => {
    state("listening", "Listening");
    const words = raw.split(" ");
    for (let i = 1; i <= words.length && alive(); i++) {
      heard.innerHTML = "<bdi></bdi>";
      heard.firstChild.textContent = words.slice(0, i).join(" ");
      clock.textContent = `0:0${Math.min(9, Math.ceil(i / 3))}`;
      await sleep(210);
    }
  };
  const finish = async (tidy, alive) => {
    state("done", `${tidy.split(" ").length} words`);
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
    held = true; take++;
    const mine = take;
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
  const win = $(".app"), title = $("#apptitle"), head = $("#apphead"), text = $("#apptext"), tabs = $$(".anywhere .tabs button");
  const apps = {
    mail: ["New message", "To: the design team", "Hi all, the new build is ready. Try it today and tell me what feels slow."],
    notes: ["Notes", "Saturday", "Buy oat milk, sourdough and lemons. Call the framer about the big print."],
    code: ["site.js", "// what this function does", "Play each demo only while it is on screen, and stop politely when it leaves."],
  };
  let current = "mail", take = 0, picked = false;
  function show(name) {
    current = name; win.dataset.app = name;
    tabs.forEach((t) => t.setAttribute("aria-pressed", t.dataset.app === name));
    [title.textContent, head.textContent] = apps[name];
    text.textContent = "";
  }
  tabs.forEach((t) => t.addEventListener("click", () => { picked = true; take++; show(t.dataset.app); typeInto(text, apps[current][2], 150, ((mine) => () => mine === take)(take)); }));
  loop(win, async () => {
    if (picked) { await sleep(6000); picked = false; return; }
    const mine = ++take, alive = () => mine === take;
    show(current);
    await typeInto(text, apps[current][2], 160, alive);
    await sleep(2200); if (!alive() || calm) return;
    const names = Object.keys(apps);
    current = names[(names.indexOf(current) + 1) % names.length];
  });
})();

// Keys: hold, tap and cancel.
(() => {
  const panel = $(".speak"), board = $(".board"), island = $(".island", board), status = $(".status", board), out = $(".output"),
    buttons = $$(".ways button"), keys = Object.fromEntries($$("[data-key]", board).map((k) => [k.dataset.key, k]));
  const order = ["hold", "tap", "esc"];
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
    if (order[way] === "tap") { if (!await step(220)) return; press(both, false); state("listening", "Hands-free"); }
    out.classList.remove("empty");
    await typeInto(out, "Let's meet by the pond at six and walk home.", 190, alive);
    if (!await step(500)) return;
    if (order[way] === "esc") {
      press(both, false); press(["esc"], true); state("idle", "Cancelled"); say("Nothing typed.", true);
      if (!await step(260)) return; press(["esc"], false);
    } else {
      if (order[way] === "tap") { press(both, true); if (!await step(220)) return; }
      press(both, false); state("done", "10 words");
    }
    await step(2200);
  }
  buttons.forEach((b, i) => b.addEventListener("click", () => { way = i; run(++take); }));
  loop(panel, async () => {
    const mine = ++take;
    await run(mine);
    if (mine === take && !calm) way = (way + 1) % order.length;
    else await sleep(5000);
  });
})();

// What you said, then what was typed.
(() => {
  const said = $("#said"), typed = $("#typed"), engines = $$(".engines span");
  // [text, kind]: "drop" is struck out of what you said, "fix" is what replaces it.
  const takes = [
    [[["um ", "drop"], ["can we move the review to "], ["friday no wait ", "drop"], ["thursday at "], ["like three thirty", "drop"]],
     [["Can we move the review to "], ["Thursday", "fix"], [" at "], ["3:30", "fix"], ["?"]]],
    [[["so ", "drop"], ["I'm "], ["gonna", "drop"], [" bring "], ["uh ", "drop"], ["two hundred", "drop"], [" stickers"]],
     [["I'm "], ["going to", "fix"], [" bring "], ["200", "fix"], [" stickers."]]],
  ];
  let turn = 0;
  const add = async (el, parts, pace) => {
    for (const [text, kind] of parts) for (const word of text.match(/\s*\S+\s*/g)) {
      const span = document.createElement("span");
      span.textContent = word;
      el.append(span);
      await sleep(pace);
      if (kind) span.dataset.kind = kind;
    }
  };
  loop($(".clean .papers"), async () => {
    const [before, after] = takes[turn % takes.length];
    said.replaceChildren(); typed.replaceChildren();
    engines.forEach((e, i) => e.classList.toggle("on", i === turn % engines.length));
    await add(said, before, 190);
    await sleep(500);
    $$("[data-kind=drop]", said).forEach((s) => s.classList.add("drop"));
    await sleep(700);
    await add(typed, after, 130);
    $$("[data-kind=fix]", typed).forEach((s) => s.classList.add("fix"));
    await sleep(3200);
    turn++;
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
