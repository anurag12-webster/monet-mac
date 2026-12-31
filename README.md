# Monet

Dictation and meeting transcripts for the Mac. Speech is transcribed on the
Mac itself.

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
