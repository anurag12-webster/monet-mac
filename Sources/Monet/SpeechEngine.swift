import Foundation
import MoonshineVoice

/// Owns the Moonshine transcriber and its streaming session.
///
/// Every call into the native library is serialized on `queue` (the library is
/// not thread safe), which also keeps transcription off the audio capture thread.
/// Marked `@unchecked Sendable` for that reason: the wrapped objects are only
/// ever touched from `queue`.
final class SpeechEngine: @unchecked Sendable {
    private let transcriber: Transcriber
    private let stream: MoonshineVoice.Stream
    private let queue = DispatchQueue(label: "com.oss.monet.speech")

    init(modelPath: String, modelArch: ModelArch, updateInterval: TimeInterval = 0.25) throws {
        transcriber = try Transcriber(
            modelPath: modelPath,
            modelArch: modelArch,
            options: [TranscriberOption(name: "return_audio_data", value: "false")]
        )
        stream = try transcriber.createStream(updateInterval: updateInterval)
    }

    func addListener(_ listener: TranscriptEventListener) {
        queue.sync { stream.addListener(listener) }
    }

    func start() throws {
        try queue.sync { try stream.start() }
    }

    /// Fire-and-forget: called from the audio thread for every captured buffer.
    func addAudio(_ samples: [Float], sampleRate: Int32) {
        queue.async { [weak self] in
            guard let self else { return }
            do {
                try self.stream.addAudio(samples, sampleRate: sampleRate)
            } catch {
                NSLog("Monet addAudio failed: %@", error.localizedDescription)
            }
        }
    }

    /// Transcribes a finished recording in one pass.
    func transcribe(_ samples: [Float]) throws -> String {
        try queue.sync {
            try transcriber.transcribeWithoutStreaming(audioData: samples, sampleRate: 16_000).lines
                .map(\.text).joined(separator: " ")
        }
    }

    /// Drains queued audio and emits the trailing transcript events.
    func stop() {
        queue.sync {
            do {
                try stream.stop()
            } catch {
                NSLog("Monet stream stop failed: %@", error.localizedDescription)
            }
        }
    }

    /// Ends the stream without waiting, still ahead of any later `start`.
    func stopSoon() {
        queue.async { [self] in try? stream.stop() }
    }

    func close() {
        queue.sync {
            stream.close()
            transcriber.close()
        }
    }
}
