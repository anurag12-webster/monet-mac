const calm = matchMedia("(prefers-reduced-motion: reduce)").matches;

// The first screen: words land on the painting as if spoken.
(() => {
  const h1 = document.querySelector("h1");
  const line = document.getElementById("line");
  const island = document.getElementById("island");
  const status = document.getElementById("status");
  const key = document.getElementById("hold");
  const title = "Write out loud.";
  const sayings = [
    "Running ten minutes late, save me a seat by the window.",
    "Can we move the design review to Thursday morning?",
    "Remind me to water the lilies before we leave.",
  ];
  let timer, back, next = 0, held = false, touched = false;

  const state = (name, text) => {
    island.dataset.state = name;
    status.textContent = text;
    h1.classList.toggle("typing", name === "listening");
  };
  function type(sentence, done) {
    const words = sentence.split(" ");
    let count = 0;
    line.textContent = "";
    clearInterval(timer);
    timer = setInterval(() => {
      line.textContent = words.slice(0, ++count).join(" ");
      if (count === words.length) { clearInterval(timer); done?.(); }
    }, 200);
  }
  const rest = () => { h1.classList.remove("spoken"); line.textContent = title; state("idle", "Monet"); };

  function start() {
    if (held) return;
    held = true;
    clearTimeout(back);
    key.classList.add("down");
    h1.classList.add("spoken");
    state("listening", "Listening");
    type(sayings[next++ % sayings.length]);
  }
  function stop() {
    if (!held) return;
    held = false;
    clearInterval(timer);
    key.classList.remove("down");
    const count = line.textContent.split(" ").filter(Boolean).length;
    state("done", count ? `${count} words` : "Hold a little longer");
    back = setTimeout(rest, count ? 3200 : 900);
  }

  key.addEventListener("pointerdown", (e) => { if (e.button === 0) { touched = true; key.setPointerCapture(e.pointerId); start(); } });
  key.addEventListener("keydown", (e) => { if (e.key === " " || e.key === "Enter") { e.preventDefault(); touched = true; start(); } });
  ["pointerup", "pointercancel", "keyup", "blur"].forEach((name) => key.addEventListener(name, stop));

  if (calm) return;
  line.textContent = "";
  back = setTimeout(() => {
    if (touched) return;
    state("listening", "Listening");
    type(title, () => { state("idle", "Monet"); });
  }, 500);
})();

// What you said, and what gets typed.
(() => {
  const sentence = document.getElementById("sentence");
  const buttons = [...document.querySelectorAll(".switch button")];
  let chosen = false;
  const show = (view) => {
    sentence.dataset.view = view;
    buttons.forEach((b) => b.setAttribute("aria-pressed", b.dataset.view === view));
  };
  buttons.forEach((b) => b.addEventListener("click", () => { chosen = true; show(b.dataset.view); }));
  // Tidy it once, the first time it is properly in view.
  new IntersectionObserver((entries, observer) => {
    if (!entries[0].isIntersecting) return;
    observer.disconnect();
    setTimeout(() => !chosen && show("typed"), 1800);
  }, { threshold: 1 }).observe(sentence);
})();

// Screens of the app.
(() => {
  const tabs = [...document.querySelectorAll("[role=tab]")];
  const screen = document.getElementById("screen");
  const caption = document.getElementById("caption");
  const panel = document.getElementById("shot");
  tabs.forEach((t) => { new Image().src = `assets/${t.dataset.src}.jpg`; });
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
