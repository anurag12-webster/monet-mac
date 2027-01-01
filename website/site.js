const calm = matchMedia("(prefers-reduced-motion: reduce)").matches;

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
