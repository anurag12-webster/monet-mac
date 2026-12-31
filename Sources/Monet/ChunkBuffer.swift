import Foundation

/// Ring of captured samples shared between the audio thread and the pump.
/// Lives outside the main actor so the capture tap can append without hopping.
final class ChunkBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var samples: [Float] = []
    private var consumed: Double = 0
    private let sampleRate: Double

    init(sampleRate: Double) {
        self.sampleRate = sampleRate
    }

    func append(_ newSamples: [Float]) {
        lock.lock()
        samples.append(contentsOf: newSamples)
        lock.unlock()
    }

    func reset() {
        lock.lock()
        samples = []
        consumed = 0
        lock.unlock()
    }

    /// Takes everything buffered once at least `minimum` samples are waiting.
    /// Taking the whole backlog (not just one chunk) lets a slow pass catch up.
    func take(minimum: Int) -> (samples: [Float], offset: Double)? {
        lock.lock()
        defer { lock.unlock() }
        guard samples.count >= minimum else { return nil }
        let taken = samples
        samples = []
        let offset = consumed
        consumed += Double(taken.count) / sampleRate
        return (taken, offset)
    }
}
