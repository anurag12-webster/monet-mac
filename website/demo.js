// Hold the button (or Space while it has focus) to see how dictating goes.
(() => {
  const key = document.getElementById("hold");
  const out = document.getElementById("spoken");
  const pill = document.getElementById("pill");
  const status = document.getElementById("status");
  const words = "Running ten minutes late, save me a seat by the window.".split(" ");
  let timer, count = 0, held = false, touched = false;

  const show = () => { out.textContent = words.slice(0, count).join(" "); };

  function start() {
    if (held) return;
    held = true;
    count = 0;
    show();
    pill.dataset.state = "listening";
    key.classList.add("down");
    status.textContent = "Listening";
    timer = setInterval(() => {
      if (count < words.length) { count++; show(); }
    }, 190);
  }

  function stop() {
    if (!held) return;
    held = false;
    clearInterval(timer);
    key.classList.remove("down");
    pill.dataset.state = "done";
    status.textContent = count ? `${count} words` : "Hold a little longer";
  }

  const person = (fn) => (event) => { touched = true; fn(event); };
  key.addEventListener("pointerdown", person((e) => { if (e.button === 0) { key.setPointerCapture(e.pointerId); start(); } }));
  key.addEventListener("pointerup", stop);
  key.addEventListener("pointercancel", stop);
  key.addEventListener("keydown", person((e) => { if (e.key === " " || e.key === "Enter") { e.preventDefault(); start(); } }));
  key.addEventListener("keyup", stop);
  key.addEventListener("blur", stop);

  // Play once by itself so the idea is clear, unless someone got there first.
  if (matchMedia("(prefers-reduced-motion: reduce)").matches) {
    count = words.length;
    show();
  } else {
    setTimeout(() => {
      if (touched) return;
      start();
      setTimeout(() => !touched && stop(), 2600);
    }, 900);
  }
})();
