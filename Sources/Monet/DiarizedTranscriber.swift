import Foundation
import MLX
import MLXAudioSTT

/// Carries non-Sendable MLX models into the transcriber actor, which is then
/// the only thing that touches them.
struct DiarizerBox: @unchecked Sendable {
    let model: NemotronDiarizer
}

struct ParakeetModelBox: @unchecked Sendable {
    let model: ParakeetModel
}

/// Real-time speaker-attributed transcription.
///
/// Nemotron 3 Diarization runs as a live stream (about a second behind the
/// mic) and decides who is speaking every 10 ms. Whenever a speaker's turn
/// closes — someone else takes over, or there is a pause — that turn's audio
/// goes to Parakeet and lands as one labelled line. While a turn is still
/// open, the words so far are re-transcribed every so often as a preview.
actor DiarizedTranscriber {
    struct Update: Sendable {
        var segments: [SpeakerSegment] = []
        /// Set when the in-progress line changed; `partial == nil` clears it.
        var partialChanged = false
        var partial: SpeakerSegment?
        /// How much audio the diarizer has decided on.
        var diarizedSeconds: Double = 0
    }

    // Timeline in 10 ms diarization frames.
    private static let samplesPerFrame = 160
    private static let sampleRate = 16_000
    private static let activityThreshold: Float = 0.5
    /// A pause this long ends a turn.
    private static let pauseFrames = 60
    /// Another voice must hold the floor this long to take the turn.
    private static let switchFrames = 30
    /// Long monologues are cut so text keeps arriving.
    private static let maxTurnFrames = 1_500
    /// Audio margin around each turn so word edges are not clipped.
    private static let marginFrames = 12
    /// Shorter than this is not worth an ASR pass.
    private static let minTurnFrames = 25
    private static let partialInterval = 1.2

    private let diarizer: NemotronDiarizer
    private let asr: ParakeetModel
    private let stream: NemotronDiarizer.Stream
    private let live: Bool

    /// Captured audio from absolute sample `audioStart` on.
    private var audio: [Float] = []
    private var audioStart = 0
    /// Per-frame dominant speaker (-1 for silence) from absolute frame `labelStart` on.
    private var labels: [Int8] = []
    private var labelStart = 0
    private var diarizedFrames = 0
    /// Everything before this frame has been transcribed or skipped.
    private var committedFrame = 0
    private var lastPartialSample = 0
    private var hasPartial = false

    init(diarizer: DiarizerBox, asr: ParakeetModelBox, latency: DiarizationLatency, live: Bool) {
        self.diarizer = diarizer.model
        self.asr = asr.model
        self.stream = diarizer.model.makeStream(latency: latency)
        self.live = live
    }

    /// Feeds newly captured 16 kHz mono audio.
    func process(_ samples: [Float]) -> Update {
        audio.append(contentsOf: samples)
        ingest(diarizer.feed(samples, stream: stream))
        return advance(final: false)
    }

    /// Flushes the diarizer's lookahead and closes the last turn.
    func finish() -> Update {
        ingest(diarizer.feed([], stream: stream, final: true))
        // The tail past the last full frame never gets a label.
        diarizedFrames = max(diarizedFrames, (audioStart + audio.count) / Self.samplesPerFrame)
        return advance(final: true)
    }

    // MARK: - Timeline

    private func ingest(_ probabilities: [Float]) {
        let speakers = diarizer.numSpeakers
        let frames = probabilities.count / speakers
        guard frames > 0 else { return }
        labels.reserveCapacity(labels.count + frames)
        for frame in 0..<frames {
            var best = -1
            var bestValue = Self.activityThreshold
            for speaker in 0..<speakers {
                let value = probabilities[frame * speakers + speaker]
                if value > bestValue {
                    bestValue = value
                    best = speaker
                }
            }
            labels.append(Int8(best))
        }
        diarizedFrames = labelStart + labels.count
    }

    private func label(at frame: Int) -> Int {
        let index = frame - labelStart
        guard index >= 0, index < labels.count else { return -1 }
        return Int(labels[index])
    }

    private func advance(final: Bool) -> Update {
        var update = Update()
        while let turn = nextTurn(final: final) {
            committedFrame = turn.end
            if hasPartial {
                hasPartial = false
                update.partialChanged = true
                update.partial = nil
            }
            guard turn.end - turn.start >= Self.minTurnFrames else { continue }
            let text = transcribe(
                fromFrame: turn.start - Self.marginFrames,
                toFrame: turn.end + Self.marginFrames
            )
            guard !text.isEmpty else { continue }
            update.segments.append(SpeakerSegment(
                start: Double(turn.start) * frameSeconds,
                end: Double(turn.end) * frameSeconds,
                speaker: Self.speakerName(turn.speaker),
                text: text
            ))
        }

        if live, !final, let partial = makePartial() {
            update.partialChanged = true
            update.partial = partial
        }
        trimBuffers()
        update.diarizedSeconds = Double(diarizedFrames) * frameSeconds
        return update
    }

    private var frameSeconds: Double { Double(Self.samplesPerFrame) / Double(Self.sampleRate) }

    /// The next closed turn after `committedFrame`, if one has been decided.
    private func nextTurn(final: Bool) -> (start: Int, end: Int, speaker: Int)? {
        // Skip silence up to the first speech frame.
        var start = committedFrame
        while start < diarizedFrames, label(at: start) < 0 { start += 1 }
        guard start < diarizedFrames else {
            // Hold back a little silence in case speech is just starting.
            committedFrame = final ? diarizedFrames : max(committedFrame, diarizedFrames - Self.switchFrames)
            return nil
        }
        committedFrame = start

        var current = label(at: start)
        var lastSpeech = start
        var votes = [Int](repeating: 0, count: diarizer.numSpeakers)
        var frame = start
        var end: Int?

        scan: while frame < diarizedFrames {
            let speaker = label(at: frame)
            if speaker < 0 {
                if frame - lastSpeech >= Self.pauseFrames {
                    end = lastSpeech + 1
                    break scan
                }
                frame += 1
                continue
            }
            if speaker != current {
                // Does the new voice hold the floor, or is it a blip?
                var run = 0
                while frame + run < diarizedFrames, label(at: frame + run) == speaker { run += 1 }
                if run >= Self.switchFrames {
                    // A short opening blip is not a turn of its own.
                    if votes.reduce(0, +) < Self.switchFrames {
                        current = speaker
                    } else {
                        end = frame
                        break scan
                    }
                } else if frame + run >= diarizedFrames && !final {
                    break scan  // Undecided until more frames arrive.
                }
                for offset in 0..<run { votes[label(at: frame + offset)] += 1 }
                lastSpeech = frame + run - 1
                frame += run
                continue
            }
            votes[speaker] += 1
            lastSpeech = frame
            if frame - start >= Self.maxTurnFrames {
                end = frame + 1
                break scan
            }
            frame += 1
        }

        if end == nil, final { end = lastSpeech + 1 }
        guard let end else { return nil }
        let speaker = votes.indices.max { votes[$0] < votes[$1] } ?? current
        return (start, end, speaker)
    }

    /// Live preview of the open turn: everything heard since it began.
    private func makePartial() -> SpeakerSegment? {
        var start = committedFrame
        while start < diarizedFrames, label(at: start) < 0 { start += 1 }
        guard start < diarizedFrames else { return nil }

        let audioEnd = audioStart + audio.count
        let turnStartSample = start * Self.samplesPerFrame
        guard Double(audioEnd - turnStartSample) >= 0.8 * Double(Self.sampleRate),
              Double(audioEnd - lastPartialSample) >= Self.partialInterval * Double(Self.sampleRate)
        else { return nil }
        lastPartialSample = audioEnd

        let text = transcribe(fromFrame: start - Self.marginFrames, toFrame: audioEnd / Self.samplesPerFrame)
        guard !text.isEmpty else { return nil }

        var votes = [Int](repeating: 0, count: diarizer.numSpeakers)
        for frame in start..<diarizedFrames {
            let speaker = label(at: frame)
            if speaker >= 0 { votes[speaker] += 1 }
        }
        let speaker = votes.indices.max { votes[$0] < votes[$1] } ?? 0
        hasPartial = true
        return SpeakerSegment(
            start: Double(start) * frameSeconds,
            end: Double(audioEnd) / Double(Self.sampleRate),
            speaker: Self.speakerName(speaker),
            text: text
        )
    }

    private func transcribe(fromFrame: Int, toFrame: Int) -> String {
        let lower = max(fromFrame * Self.samplesPerFrame, audioStart)
        let upper = min(toFrame * Self.samplesPerFrame, audioStart + audio.count)
        guard upper - lower >= Self.minTurnFrames * Self.samplesPerFrame else { return "" }
        let slice = Array(audio[(lower - audioStart)..<(upper - audioStart)])
        let output = asr.generate(audio: MLXArray(slice))
        return output.text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Drops audio and labels nobody will look at again.
    private func trimBuffers() {
        let keepFrame = max(0, committedFrame - Self.marginFrames)
        let dropSamples = keepFrame * Self.samplesPerFrame - audioStart
        if dropSamples > 30 * Self.sampleRate {
            audio.removeFirst(dropSamples)
            audioStart += dropSamples
        }
        let dropLabels = keepFrame - labelStart
        if dropLabels > 3_000 {
            labels.removeFirst(dropLabels)
            labelStart += dropLabels
        }
    }

    /// Arrival order: the first voice heard is S01.
    static func speakerName(_ index: Int) -> String {
        String(format: "S%02d", index + 1)
    }
}
