// The laptop's display, drawn as the app would look at each point in the story.
export const W = 1600, H = 1038;
const ink = "#1E2142", soft = "#676C91", line = "#E5E3F1", iris = "#40599C", bloom = "#F6B9CB";
const font = (size, weight = 500) => `${weight} ${size}px Schibsted, system-ui, sans-serif`;

export const SAID = "um so lunch at uh one works I'll grab us the table by the window";
export const TYPED = "Lunch at one works. I'll grab us the table by the window.";

function box(c, x, y, w, h, r, fill, stroke) {
  c.beginPath();
  c.roundRect(x, y, w, h, r);
  if (fill) { c.fillStyle = fill; c.fill(); }
  if (stroke) { c.strokeStyle = stroke; c.lineWidth = 2; c.stroke(); }
}
function text(c, s, x, y, size, weight, colour, align = "left") {
  c.font = font(size, weight);
  c.fillStyle = colour;
  c.textAlign = align;
  c.fillText(s, x, y);
}
function wrap(c, s, x, y, width, lineHeight, size, weight, colour) {
  c.font = font(size, weight);
  let row = "", top = y;
  for (const word of s.split(" ")) {
    const next = row ? `${row} ${word}` : word;
    if (row && c.measureText(next).width > width) { text(c, row, x, top, size, weight, colour); row = word; top += lineHeight; }
    else row = next;
  }
  text(c, row, x, top, size, weight, colour);
  return { x: x + c.measureText(row).width, y: top };
}
function lily(c, x, y, s, sway) {
  c.save();
  c.translate(x, y);
  c.rotate(sway);
  c.scale(s, s);
  c.translate(-20, -47);
  c.strokeStyle = "#5C9A4A"; c.lineWidth = 2.8; c.lineCap = "round";
  c.stroke(new Path2D("M20 24C19 32 22 38 20 47"));
  for (const [fill, d] of [
    ["#77AE55", "M21 39C26 32 32 33 35 33C32 39 27 42 21 39Z"],
    ["#E98BB0", "M20 25C11 25 5 19 4 11C11 12 17 16 20 25ZM20 25C29 25 35 19 36 11C29 12 23 16 20 25Z"],
    ["#F2A9C0", "M20 25C12 21 11 11 13 5C19 9 22 17 20 25ZM20 25C28 21 29 11 27 5C21 9 18 17 20 25Z"],
    ["#FBDDE2", "M20 25C15 18 16 9 20 2C24 9 25 18 20 25Z"],
  ]) { c.fillStyle = fill; c.fill(new Path2D(d)); }
  c.fillStyle = "#FFC53D"; c.beginPath(); c.ellipse(20, 23, 5, 3, 0, 0, 7); c.fill();
  c.restore();
}
function windowFrame(c, x, y, w, h, title) {
  c.save();
  c.shadowColor = "#0b132066"; c.shadowBlur = 60; c.shadowOffsetY = 26;
  box(c, x, y, w, h, 22, "#FBFAFE");
  c.restore();
  ["#FF5F57", "#FEBC2E", "#28C840"].forEach((f, i) => { c.fillStyle = f; c.beginPath(); c.arc(x + 30 + i * 26, y + 30, 8, 0, 7); c.fill(); });
  text(c, title, x + w / 2, y + 38, 22, 600, soft, "center");
  c.fillStyle = line; c.fillRect(x, y + 60, w, 2);
}

function chat(c, s) {
  windowFrame(c, 330, 190, 940, 690, "Priya");
  box(c, 370, 300, 470, 72, 24, "#EDEDF8");
  text(c, "Still on for lunch today?", 400, 346, 30, 500, ink);
  const said = s.words > 0, shown = (s.tidy ? TYPED : SAID).split(" ").slice(0, s.tidy ? 99 : s.words).join(" ");
  box(c, 370, 680, 860, 160, 22, "#fff", s.listening ? iris : "#C8C7E0");
  if (!said) text(c, "Message", 404, 740, 30, 500, "#9A9DBA");
  const end = said ? wrap(c, shown, 404, 740, 790, 46, 31, 500, ink) : { x: 404, y: 740 };
  c.fillStyle = iris; c.fillRect(end.x + (said ? 8 : -6), end.y - 28, 3, 36);
}

function meeting(c, s) {
  windowFrame(c, 220, 170, 1160, 760, "Monet");
  text(c, "Design review", 270, 300, 46, 700, ink);
  text(c, "3 speakers, transcribed on this Mac", 270, 342, 24, 500, soft);
  // Who spoke when.
  const colours = ["#3F77AD", "#B85A36", "#4D7D4A"];
  [[0, .17], [1, .14], [0, .09], [2, .22], [1, .2], [0, .18]].reduce((at, [who, len]) => {
    box(c, 270 + at * 1060, 372, len * 1060 - 6, 16, 8, colours[who]);
    return at + len;
  }, 0);
  [["Asha", 0, "Let's ship the new indicator this week."],
   ["Ravi", 1, "I'll check it on the older laptop first."],
   ["Meera", 2, "Then I can write the release notes on Friday."],
   ["Asha", 0, "Perfect. Ravi, tell us by Wednesday."]].forEach(([name, who, said], i) => {
    if (i >= s.lines) return;
    const y = 462 + i * 112;
    c.fillStyle = colours[who]; c.beginPath(); c.arc(292, y + 10, 22, 0, 7); c.fill();
    text(c, name[0], 292, y + 19, 24, 700, "#fff", "center");
    text(c, name, 334, y, 24, 700, colours[who]);
    text(c, said, 334, y + 42, 30, 500, ink);
  });
}

// s: { scene, words, tidy, listening, lines, island, sway, offline }
export function draw(c, s, wallpaper) {
  c.clearRect(0, 0, W, H);
  const r = Math.max(W / wallpaper.width, H / wallpaper.height);
  c.drawImage(wallpaper, (W - wallpaper.width * r) / 2, (H - wallpaper.height * r) / 2, wallpaper.width * r, wallpaper.height * r);
  c.fillStyle = "#101a3055"; c.fillRect(0, 0, W, 54);
  text(c, "Messages   File   Edit   View", 34, 36, 23, 600, "#fff");
  text(c, "9:41", W - 34, 36, 23, 600, "#fff", "right");
  if (s.offline) text(c, "Wi-Fi off", W - 130, 36, 23, 600, bloom, "right");

  if (s.scene === "meeting") meeting(c, s); else chat(c, s);

  // The notch, which grows into the indicator.
  const grow = s.island, w = 250 + grow * 360, h = 54 + grow * 38, x = (W - w) / 2;
  c.fillStyle = "#000";
  c.beginPath(); c.roundRect(x, -30, w, h + 30, 28); c.fill();
  if (grow > .6) {
    c.globalAlpha = (grow - .6) / .4;
    lily(c, x + 70, h - 10, 1.45, s.sway);
    text(c, s.listening ? "Listening" : `${TYPED.split(" ").length} words`, x + w - 38, h - 32, 28, 700, s.listening ? "#fff" : bloom, "right");
    c.globalAlpha = 1;
  }
}
