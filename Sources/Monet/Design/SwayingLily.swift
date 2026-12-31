import SwiftUI

/// The indicator's lily: pink on a green stem, moved by a light wind.
/// Your voice opens it and stirs the breeze.
struct SwayingLily: View {
    /// Smoothed voice level, 0...1.
    var level: Double
    var size: CGSize
    /// Off while the indicator is hidden, so nothing is drawn for no one.
    var active = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: reduceMotion || !active)) { timeline in
            let time = reduceMotion ? 0 : timeline.date.timeIntervalSinceReferenceDate
            Canvas { context, canvas in
                LilyPainter.draw(in: &context, size: canvas, time: time, level: level)
            }
        }
        .frame(width: size.width, height: size.height)
        .accessibilityHidden(true)
    }
}

/// The drawing itself, a pure function of the moment so it can be rendered frame by frame.
enum LilyPainter {
    static func draw(in context: inout GraphicsContext, size: CGSize, time: Double, level: Double) {
        let w = size.width, h = size.height
        let voice = min(1, max(0, level))

        // Three waves that never line up, so the breeze does not look like a loop.
        let wind = sin(time * 1.55) * 0.60 + sin(time * 2.70 + 1.3) * 0.25 + sin(time * 0.47 + 0.4) * 0.35
        let lean = wind * (0.75 + 0.25 * voice)
        // The head turns slowly on its stem, showing one side and then the other.
        let turn = sin(time * 0.83) * 0.8 + sin(time * 1.91 + 2.0) * 0.2

        let base = CGPoint(x: w * 0.5, y: h * 0.99)
        let head = CGPoint(x: w * 0.5 + lean * w * 0.11, y: h * 0.52 + abs(lean) * h * 0.025)
        let bend = CGPoint(x: w * 0.5 - lean * w * 0.07, y: h * 0.76)

        var stem = Path()
        stem.move(to: base)
        stem.addQuadCurve(to: head, control: bend)
        context.stroke(stem, with: .linearGradient(Gradient(colors: [color(0x2F6B45), color(0x6FB46B)]), startPoint: base, endPoint: head),
                       style: StrokeStyle(lineWidth: max(1.4, h * 0.065), lineCap: .round))

        // One leaf, a beat behind the flower.
        let joint = point(base, bend, head, 0.36)
        let flutter = sin(time * 1.55 - 0.9) * 0.16
        fill(&context, at: joint, angle: 1.02 + flutter, length: h * 0.30, width: h * 0.12, colors: [color(0x3F8553), color(0x8CC97C)])

        var flower = context
        flower.translateBy(x: head.x, y: head.y + h * 0.07)
        flower.rotate(by: .radians(lean * 0.20))

        let reach = h * 0.47
        let open = 0.78 + 0.30 * voice
        // Outer, then middle, then the pale petals nearest you.
        let rings: [(angles: [Double], length: Double, width: Double, colors: [Color])] = [
            ([-1.38, 1.38], 0.82, 0.34, [color(0xB84C7E), color(0xE57BA3)]),
            ([-0.88, -0.30, 0.30, 0.88], 1.0, 0.38, [color(0xD9628F), color(0xF4A9C4)]),
            ([-0.55, 0.02, 0.55], 0.82, 0.36, [color(0xEC86AB), color(0xFFE0E9)]),
        ]
        for (ring, petals) in rings.enumerated() {
            for (index, angle) in petals.angles.enumerated() {
                let shiver = sin(time * 3.1 + Double(index) * 1.9 + Double(ring)) * 0.035
                // Turning brings one side forward and narrows the other.
                let side = angle == 0 ? 0 : (angle > 0 ? 1.0 : -1.0)
                let facing = 1 - 0.16 * turn * side
                fill(&flower, at: .zero, angle: angle * open * facing + turn * 0.17 + shiver,
                     length: reach * petals.length * (0.96 + 0.04 * facing), width: reach * petals.width * facing, colors: petals.colors)
            }
        }

        let heart = CGPoint(x: turn * reach * 0.09, y: -reach * 0.12)
        for dot in -2...2 {
            let x = heart.x + Double(dot) * reach * 0.075
            let y = heart.y - reach * (0.13 - 0.025 * Double(abs(dot)))
            flower.fill(Path(ellipseIn: CGRect(x: x - reach * 0.045, y: y - reach * 0.045, width: reach * 0.09, height: reach * 0.09)), with: .color(color(0xFFD76A)))
        }
        flower.fill(Path(ellipseIn: CGRect(x: heart.x - reach * 0.19, y: heart.y - reach * 0.10, width: reach * 0.38, height: reach * 0.20)), with: .color(color(0xF5B729)))
    }

    /// A pointed petal or leaf, growing from `origin`; zero degrees is straight up.
    private static func fill(_ context: inout GraphicsContext, at origin: CGPoint, angle: Double, length: Double, width: Double, colors: [Color]) {
        var layer = context
        layer.translateBy(x: origin.x, y: origin.y)
        layer.rotate(by: .radians(angle))
        var path = Path()
        path.move(to: .zero)
        path.addCurve(to: CGPoint(x: 0, y: -length), control1: CGPoint(x: -width * 0.75, y: -length * 0.18), control2: CGPoint(x: -width * 0.55, y: -length * 0.72))
        path.addCurve(to: .zero, control1: CGPoint(x: width * 0.55, y: -length * 0.72), control2: CGPoint(x: width * 0.75, y: -length * 0.18))
        layer.fill(path, with: .linearGradient(Gradient(colors: colors), startPoint: .zero, endPoint: CGPoint(x: 0, y: -length)))
    }

    private static func point(_ a: CGPoint, _ control: CGPoint, _ b: CGPoint, _ t: Double) -> CGPoint {
        let u = 1 - t
        return CGPoint(x: u * u * a.x + 2 * u * t * control.x + t * t * b.x, y: u * u * a.y + 2 * u * t * control.y + t * t * b.y)
    }

    private static func color(_ rgb: UInt32) -> Color {
        Color(.sRGB, red: Double(rgb >> 16 & 0xFF) / 255, green: Double(rgb >> 8 & 0xFF) / 255, blue: Double(rgb & 0xFF) / 255)
    }
}
