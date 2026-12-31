import Foundation

/// Streams 16-bit mono PCM to a .wav file, patching the RIFF sizes on close.
final class WAVWriter {
    private let handle: FileHandle
    private let sampleRate: Int
    private var sampleCount: Int = 0
    private var isClosed = false

    init(url: URL, sampleRate: Int) throws {
        self.sampleRate = sampleRate
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        guard FileManager.default.createFile(atPath: url.path, contents: nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        handle = try FileHandle(forWritingTo: url)
        try handle.write(contentsOf: WAVWriter.header(sampleRate: sampleRate, dataBytes: 0))
    }

    var duration: TimeInterval {
        sampleRate > 0 ? TimeInterval(sampleCount) / TimeInterval(sampleRate) : 0
    }

    func append(_ samples: [Float]) {
        guard !isClosed, !samples.isEmpty else { return }
        var bytes = Data(capacity: samples.count * 2)
        for sample in samples {
            let clamped = max(-1, min(1, sample))
            let value = Int16(clamped * 32_767)
            withUnsafeBytes(of: value.littleEndian) { bytes.append(contentsOf: $0) }
        }
        do {
            try handle.write(contentsOf: bytes)
            sampleCount += samples.count
        } catch {
            NSLog("Monet wav write failed: %@", error.localizedDescription)
        }
    }

    /// Rewrites the header with the final sizes. Returns the recorded duration.
    @discardableResult
    func finish() -> TimeInterval {
        guard !isClosed else { return duration }
        isClosed = true
        let recorded = duration
        do {
            try handle.seek(toOffset: 0)
            try handle.write(contentsOf: WAVWriter.header(sampleRate: sampleRate, dataBytes: UInt32(sampleCount * 2)))
            try handle.close()
        } catch {
            NSLog("Monet wav finalize failed: %@", error.localizedDescription)
        }
        return recorded
    }

    private static func header(sampleRate: Int, dataBytes: UInt32) -> Data {
        var data = Data()
        func appendString(_ value: String) { data.append(contentsOf: Array(value.utf8)) }
        func appendUInt32(_ value: UInt32) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        func appendUInt16(_ value: UInt16) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }

        let channels: UInt16 = 1
        let bitsPerSample: UInt16 = 16
        let byteRate = UInt32(sampleRate) * UInt32(channels) * UInt32(bitsPerSample / 8)

        appendString("RIFF")
        appendUInt32(36 + dataBytes)
        appendString("WAVE")
        appendString("fmt ")
        appendUInt32(16)
        appendUInt16(1)  // PCM
        appendUInt16(channels)
        appendUInt32(UInt32(sampleRate))
        appendUInt32(byteRate)
        appendUInt16(channels * bitsPerSample / 8)
        appendUInt16(bitsPerSample)
        appendString("data")
        appendUInt32(dataBytes)
        return data
    }
}
