@preconcurrency import AVFoundation
import Foundation

/// Owns microphone capture for Monet.
///
/// We drive our own `AVAudioEngine` (rather than Moonshine's `MicTranscriber`)
/// so a specific input device can be selected, so the HUD can show a live level,
/// and so the same 16 kHz mono stream that feeds transcription can also be
/// written to disk as a recording.
///
/// Marked `@unchecked Sendable`: the tap runs on the audio thread and only
/// touches the writer through `writerLock`; lifecycle calls come from the main actor.
final class AudioCaptureEngine: @unchecked Sendable {
    /// Sample rate handed to Moonshine and used for recordings.
    static let sampleRate: Double = 16_000

    private let onAudio: @Sendable ([Float], Int32) -> Void
    private let onLevel: @Sendable (Float) -> Void

    private var engine: AVAudioEngine?
    private let writerLock = NSLock()
    private var writer: WAVWriter?
    private var levelAccumulator: Float = 0
    private var levelSamples: Int = 0

    init(
        onAudio: @escaping @Sendable ([Float], Int32) -> Void,
        onLevel: @escaping @Sendable (Float) -> Void
    ) {
        self.onAudio = onAudio
        self.onLevel = onLevel
    }

    /// - Parameters:
    ///   - deviceUID: CoreAudio UID of the input device, or nil for the system default.
    ///   - recordingURL: when non-nil, the captured stream is also written there.
    func start(deviceUID: String?, recordingURL: URL?) throws {
        stop()

        let engine = AVAudioEngine()
        let input = engine.inputNode

        if let deviceUID, let deviceID = AudioDeviceManager.deviceID(forUID: deviceUID) {
            do {
                try input.auAudioUnit.setDeviceID(deviceID)
            } catch {
                AppLogger.log("input device selection failed, falling back to default: \(error.localizedDescription)")
            }
        }

        let inputFormat = input.inputFormat(forBus: 0)
        guard inputFormat.sampleRate > 0 else {
            throw NSError(
                domain: "com.oss.monet",
                code: -1,
                userInfo: [NSLocalizedDescriptionKey: "The selected microphone reported no input format."]
            )
        }

        guard let targetFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: AudioCaptureEngine.sampleRate,
            channels: 1,
            interleaved: false
        ) else {
            throw NSError(
                domain: "com.oss.monet",
                code: -2,
                userInfo: [NSLocalizedDescriptionKey: "Failed to create the 16 kHz capture format."]
            )
        }

        let needsConversion = inputFormat.sampleRate != targetFormat.sampleRate
            || inputFormat.channelCount != targetFormat.channelCount
            || inputFormat.commonFormat != targetFormat.commonFormat
        let converter = needsConversion ? AVAudioConverter(from: inputFormat, to: targetFormat) : nil

        if let recordingURL {
            do {
                let created = try WAVWriter(url: recordingURL, sampleRate: Int(AudioCaptureEngine.sampleRate))
                writerLock.lock()
                writer = created
                writerLock.unlock()
            } catch {
                AppLogger.log("recording could not be started: \(error.localizedDescription)")
            }
        }

        input.installTap(onBus: 0, bufferSize: 1_024, format: inputFormat) { [weak self] buffer, _ in
            guard let self else { return }
            let samples = AudioCaptureEngine.samples(
                from: buffer,
                converter: converter,
                inputFormat: inputFormat,
                targetFormat: targetFormat
            )
            guard !samples.isEmpty else { return }
            let rate = Int32(converter == nil ? inputFormat.sampleRate : targetFormat.sampleRate)
            self.handle(samples, sampleRate: rate)
        }

        engine.prepare()
        try engine.start()
        self.engine = engine
        AppLogger.log("capture engine started; device=\(deviceUID ?? "system default") recording=\(recordingURL != nil)")
    }

    /// Stops capture and finalizes any recording. Returns the recorded duration.
    @discardableResult
    func stop() -> TimeInterval {
        if let engine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
        }
        engine = nil

        writerLock.lock()
        let finished = writer
        writer = nil
        writerLock.unlock()
        levelAccumulator = 0
        levelSamples = 0
        return finished?.finish() ?? 0
    }

    private func handle(_ samples: [Float], sampleRate: Int32) {
        writerLock.lock()
        writer?.append(samples)
        writerLock.unlock()

        onAudio(samples, sampleRate)

        // Report a normalized level roughly 25×/second instead of per buffer.
        var sumOfSquares: Float = 0
        for sample in samples { sumOfSquares += sample * sample }
        levelAccumulator += sumOfSquares
        levelSamples += samples.count
        let reportingInterval = Int(AudioCaptureEngine.sampleRate / 25)
        guard levelSamples >= reportingInterval else { return }
        let meanSquare = levelAccumulator / Float(levelSamples)
        levelAccumulator = 0
        levelSamples = 0
        onLevel(AudioCaptureEngine.normalizedLevel(meanSquare: meanSquare))
    }

    /// Maps RMS to 0…1 across a -55 dB … -5 dB window, which is where speech sits.
    private static func normalizedLevel(meanSquare: Float) -> Float {
        let rms = sqrt(max(meanSquare, 0))
        guard rms > 0 else { return 0 }
        let decibels = 20 * log10(rms)
        let floorDb: Float = -55
        let ceilingDb: Float = -5
        return max(0, min(1, (decibels - floorDb) / (ceilingDb - floorDb)))
    }

    private static func samples(
        from buffer: AVAudioPCMBuffer,
        converter: AVAudioConverter?,
        inputFormat: AVAudioFormat,
        targetFormat: AVAudioFormat
    ) -> [Float] {
        guard let converter else {
            guard let channelData = buffer.floatChannelData else { return [] }
            return Array(UnsafeBufferPointer(start: channelData[0], count: Int(buffer.frameLength)))
        }

        let capacity = AVAudioFrameCount(
            max(1, Double(buffer.frameLength) * targetFormat.sampleRate / inputFormat.sampleRate) + 1
        )
        guard let converted = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: capacity) else {
            return []
        }

        var error: NSError?
        // The input block is called synchronously by `convert`, but the
        // compiler can't know that — a reference box keeps it happy.
        let delivered = DeliveryFlag()
        converter.convert(to: converted, error: &error) { _, status in
            if delivered.value {
                status.pointee = .noDataNow
                return nil
            }
            delivered.value = true
            status.pointee = .haveData
            return buffer
        }

        if let error {
            NSLog("Monet audio conversion error: %@", error.localizedDescription)
            return []
        }
        guard let channelData = converted.floatChannelData else { return [] }
        return Array(UnsafeBufferPointer(start: channelData[0], count: Int(converted.frameLength)))
    }
}

/// One-shot flag for `AVAudioConverter`'s input block.
private final class DeliveryFlag: @unchecked Sendable {
    var value = false
}
