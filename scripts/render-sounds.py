#!/usr/bin/env python3
"""Renders the cue sounds in Resources/Sounds with ruido (https://ruido.ana.sh, MIT).

Run it, open the printed address in a browser and wait for "Done". The page
loads ruido from esm.sh, renders each cue offline and posts the WAV back here.
"""
import http.server
import pathlib
import re

OUT = pathlib.Path(__file__).resolve().parent.parent / "Resources" / "Sounds"

PAGE = b"""<!doctype html><meta charset="utf-8"><title>Render sounds</title><body>Rendering...
<script type="module">
const base = 'https://esm.sh/@anaarsonist/ruido@0.2.8'
const { renderToBuffer } = await import(base)
const themes = await import(base + '/themes')

function wav(data, rate) {
  const view = new DataView(new ArrayBuffer(44 + data.length * 2))
  const text = (at, value) => [...value].forEach((c, i) => view.setUint8(at + i, c.charCodeAt(0)))
  text(0, 'RIFF'); view.setUint32(4, 36 + data.length * 2, true); text(8, 'WAVEfmt ')
  view.setUint32(16, 16, true); view.setUint16(20, 1, true); view.setUint16(22, 1, true)
  view.setUint32(24, rate, true); view.setUint32(28, rate * 2, true)
  view.setUint16(32, 2, true); view.setUint16(34, 16, true)
  text(36, 'data'); view.setUint32(40, data.length * 2, true)
  data.forEach((v, i) => view.setInt16(44 + i * 2, Math.max(-1, Math.min(1, v)) * 32767, true))
  return view.buffer
}

for (const theme of ['wood', 'glass', 'plastic', 'synth']) {
  for (const [cue, name] of [['open', 'start'], ['close', 'stop'], ['error', 'error']]) {
    const buffer = await renderToBuffer(cue, { theme: themes[theme], seed: 7, sampleRate: 44100 })
    const channels = [...Array(buffer.numberOfChannels)].map((_, i) => buffer.getChannelData(i))
    let data = Array.from(channels[0], (_, i) => channels.reduce((sum, c) => sum + c[i], 0) / channels.length)
    const peak = Math.max(...data.map(Math.abs))
    let end = data.length
    while (end > 1 && Math.abs(data[end - 1]) < peak * 0.002) end--
    data = data.slice(0, end + 220).map((v) => (v * 0.6) / peak)
    await fetch('/' + theme + '-' + name, { method: 'POST', body: wav(data, 44100) })
  }
}
document.body.textContent = 'Done'
</script>
"""


class Handler(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        self.send_response(200)
        self.send_header("Content-Type", "text/html")
        self.end_headers()
        self.wfile.write(PAGE)

    def do_POST(self):
        name = self.path.lstrip("/")
        data = self.rfile.read(int(self.headers["Content-Length"]))
        if not re.fullmatch(r"[a-z]+-[a-z]+", name) or data[:4] != b"RIFF" or len(data) > 600_000:
            self.send_response(400)
        else:
            (OUT / f"{name}.wav").write_bytes(data)
            self.send_response(204)
        self.end_headers()


print("Open http://127.0.0.1:8765/")
http.server.ThreadingHTTPServer(("127.0.0.1", 8765), Handler).serve_forever()
