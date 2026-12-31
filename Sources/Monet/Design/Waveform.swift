import AVFoundation
import SwiftUI

/// Voice drawn as a shape: the one picture that runs through Monet, in the
/// indicator, on Home, in a recording's player and on a meeting's timeline.
///
/// `levels` are 0...1, oldest first. Bars before `progress` are lit.
struct Waveform: View {
    var levels: [Float]
    var color: Color
    var rest: Color?
    var progress: Double = 1
    var barWidth: CGFloat = 2.5
    var spacing: CGFloat = 2

    var body: some View {
        Canvas { context, size in
            let step = barWidth + spacing
            let count = max(1, Int((size.width + spacing) / step))
            // Centre the run of bars, so both ends have the same margin.
            let inset = (size.width - (CGFloat(count) * step - spacing)) / 2
            for index in 0..<count {
                let level = CGFloat(Self.sample(levels, index, of: count))
                let height = max(barWidth, level * size.height)
                let rect = CGRect(x: inset + CGFloat(index) * step, y: (size.height - height) / 2, width: barWidth, height: height)
                let lit = (Double(index) + 0.5) / Double(count) <= progress
                context.fill(Path(roundedRect: rect, cornerRadius: barWidth / 2), with: .color(lit ? color : rest ?? color.opacity(0.3)))
            }
        }
        .accessibilityHidden(true)
    }

    /// The loudest value in the slice of `levels` that bar `index` stands for.
    private static func sample(_ levels: [Float], _ index: Int, of count: Int) -> Float {
        guard !levels.isEmpty else { return 0 }
        let from = index * levels.count / count
        let to = max(from + 1, (index + 1) * levels.count / count)
        return min(1, levels[from..<min(to, levels.count)].max() ?? 0)
    }
}

/// The shape of a recording on disk, read once off the main thread.
enum RecordingShape {
    static func load(_ url: URL, buckets: Int = 160) async -> (levels: [Float], duration: TimeInterval) {
        await Task.detached(priority: .userInitiated) {
            guard let file = try? AVAudioFile(forReading: url), file.length > 0,
                  let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 1 << 15) else { return ([], 0) }
            let perBucket = max(1, Int(file.length) / buckets)
            var peaks = [Float](repeating: 0, count: buckets)
            var frame = 0
            while (try? file.read(into: buffer)) != nil, buffer.frameLength > 0, let samples = buffer.floatChannelData?[0] {
                for index in 0..<Int(buffer.frameLength) {
                    let bucket = min(buckets - 1, (frame + index) / perBucket)
                    peaks[bucket] = max(peaks[bucket], abs(samples[index]))
                }
                frame += Int(buffer.frameLength)
            }
            // Quiet recordings still deserve a readable shape.
            let loudest = max(peaks.max() ?? 0, 0.02)
            return (peaks.map { max(0.08, sqrt($0 / loudest)) }, Double(file.length) / file.processingFormat.sampleRate)
        }.value
    }
}
