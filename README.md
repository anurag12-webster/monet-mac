# Monet

<p align="center">
  <img src="docs/images/banner.png" alt="Monet: write out loud" width="100%">
</p>

<p align="center">
  <a href="https://github.com/anurag12-webster/monet-mac/releases/latest/download/Monet.dmg"><b>Download for Mac</b></a><br>
  Free and open source. Apple silicon, macOS 14 or later.
</p>

| | |
|---|---|
| <img src="docs/images/welcome.png" alt="The welcome tour"> | <img src="docs/images/writing.png" alt="Writing settings"> |
| <img src="docs/images/models.png" alt="Speech models"> | <img src="docs/images/indicator.png" alt="Indicator styles"> |

Dictation and meeting transcripts for the Mac. Speech is transcribed on the
Mac itself.

Website: [monet.anuragkanade.com](https://monet.anuragkanade.com)

## Install

1. Open `Monet.dmg` and drag Monet to Applications.
2. Open Monet. macOS will say it can't verify the app, because it isn't
   notarized yet. Go to **System Settings → Privacy & Security** and choose
   **Open Anyway**.
3. Allow Microphone and Accessibility access when Monet asks.

Until the app is notarized, you may have to allow Accessibility again after
installing an update.

## Features

- **Dictate anywhere.** Hold or tap the shortcut and talk. Text is typed as you
  speak, or pasted once you finish.
- **Small models, picked for you.** TinyASR (about 35 MB per language pack, 60+
  languages), Moonshine, Parakeet, Qwen3 ASR and Whisper Turbo, with published
  error rates. Details come live from Hugging Face, and search finds any other
  model there that can run. Nothing downloads until you press Get.
- **Clean up.** Built-in rules, S1-mini on the Mac, or your own ChatGPT, Claude
  or Gemini account. Tone can differ per app.
- **Voice edits.** Select text, hold the second shortcut, say what to change.
- **Meetings.** Speaker-labelled transcripts with Nemotron 3 Diarization and
  Parakeet, or MOSS Transcribe Diarize.
- **History.** Search, replay, transcribe again, or recover a lost recording.

Clean Up with a cloud model and voice edits send text to the service you
connect. Nothing else leaves the Mac except model downloads and the small pictures of model
makers, fetched from Hugging Face when you open Models.

## Requirements

- A Mac with Apple silicon
- macOS 14 or later (tested on macOS 26)
- Microphone access, and Accessibility access for the shortcut and typing

## Privacy

Monet needs no account and has no analytics or telemetry. Recordings and history stay in
`~/Library/Application Support/Monet`; you choose how long they are kept, or
whether they are kept at all.

## Build

You need Xcode: it compiles the shaders MLX uses.

    scripts/build-app.sh          # dist/Monet.app
    scripts/build-app.sh --debug  # quicker to build
    scripts/run-app.sh
    scripts/test.sh
    scripts/make-dmg.sh           # dist/Monet.dmg

Every push to `main` that changes the app publishes a new `Monet.dmg` under
Releases. To start a new minor or major version, edit `Resources/Info.plist`.

With only the Command Line Tools the script reuses
`dist/mlx-shaders/default.metallib` from an earlier build. Rebuild it with Xcode
after updating mlx-swift.

## Checks without the UI

    Monet --snapshot <folder>            every page in light and dark
    Monet --transcribe <audio> [model]   one file through a dictation model
    Monet --rehearse <audio> [model]     the whole dictation path, from a file
    Monet --install <model>              one catalogue download

Set `MONET_HOME` and `MONET_DEFAULTS` to keep these away from real data.
Model ids from the Hub look like `hf:mlx-community/whisper-tiny-asr-fp16`.

## Licence

MIT, see [LICENSE](LICENSE). Third-party code, fonts and models are credited in
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
