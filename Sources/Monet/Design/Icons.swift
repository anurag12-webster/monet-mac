import AppKit
import SwiftUI

/// Monet's own icon set. Every icon is drawn here on a 20-point grid with one
/// line weight, round ends and the same corner radius, so they sit together.
enum IconName: String, CaseIterable {
    case brand
    case home, history, meetings, writing, models, settings, sidebar
    case dictation, indicator, sounds, privacy, about
    case mic, stop, play, pause, record, copy, more, search, check
    case chevronDown, chevronRight, choose, plus, close, alert
    case trash, folder, download, retry, export, waveform, globe, clock, words, people, sparkle, lock, info, link

    /// The lines of an icon, the parts that are filled, and the parts that pick
    /// up a soft fill when the icon stands for where you are.
    struct Drawing {
        var lines = Path()
        var solid = Path()
        var tint = Path()
    }

    /// The set's rules, on a 20-point grid: one line weight with round ends and
    /// joins, `outer` corners on anything that holds something, `inner` corners on
    /// details, and circles of one size. Nothing has a sharp corner.
    private static let outer: CGFloat = 3
    private static let inner: CGFloat = 1.5
    private static let ring: CGFloat = 7.25

    var drawing: Drawing {
        var d = Drawing()
        let outer = Self.outer, inner = Self.inner, ring = Self.ring
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
        func line(_ from: CGPoint, _ to: CGPoint) { d.lines.addLines([from, to]) }
        /// An open line that turns corners.
        func bend(_ radius: CGFloat, _ points: CGPoint...) {
            d.lines.move(to: points[0])
            for index in 1..<points.count - 1 {
                d.lines.addArc(tangent1End: points[index], tangent2End: points[index + 1], radius: radius)
            }
            d.lines.addLine(to: points[points.count - 1])
        }
        func circle(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) -> Path { Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)) }
        // Circular corners throughout, so boxes match the drawn shapes.
        func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat) -> Path {
            Path(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerRadius: r, style: .circular)
        }
        /// A closed outline with its corners rounded.
        func shape(_ radius: CGFloat, _ points: [CGPoint]) -> Path {
            var path = Path()
            let last = points[points.count - 1]
            path.move(to: p((last.x + points[0].x) / 2, (last.y + points[0].y) / 2))
            for (index, corner) in points.enumerated() {
                path.addArc(tangent1End: corner, tangent2End: points[(index + 1) % points.count], radius: radius)
            }
            path.closeSubpath()
            return path
        }
        func arc(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ from: Double, _ to: Double) {
            d.lines.move(to: p(x + r * cos(from * .pi / 180), y + r * sin(from * .pi / 180)))
            d.lines.addArc(center: p(x, y), radius: r, startAngle: .degrees(from), endAngle: .degrees(to), clockwise: false)
        }
        /// Adds an outline that is also the icon's soft fill.
        func body(_ path: Path) { d.lines.addPath(path); d.tint.addPath(path) }
        /// A dot the width of a heavy line.
        func dot(_ x: CGFloat, _ y: CGFloat) { d.solid.addPath(circle(x, y, 1.15)) }

        switch self {
        case .brand:
            // Three lily petals over two ripples.
            let petal = Petal().path(in: CGRect(x: -2.5, y: -10.5, width: 5, height: 10.5))
            for (angle, scale) in [(-56.0, 0.88), (56, 0.88), (0, 1.0)] {
                let turn = CGAffineTransform(translationX: 10, y: 13).rotated(by: angle * .pi / 180).scaledBy(x: scale, y: scale)
                d.solid.addPath(petal.applying(turn))
            }
            d.solid.addPath(box(2, 13.9, 16, 2, 1)); d.solid.addPath(box(6, 17.2, 8, 2, 1))
        case .waveform:
            for (x, half) in [(3.5, 1.5), (6.75, 4.5), (10, 7), (13.25, 3.5), (16.5, 1.5)] as [(CGFloat, CGFloat)] { line(p(x, 10 - half), p(x, 10 + half)) }
        case .home:
            body(shape(outer, [p(3, 8), p(10, 2.25), p(17, 8), p(17, 17), p(3, 17)]))
            line(p(10, 17), p(10, 13))
        case .history:
            d.tint.addPath(circle(10, 10, ring))
            arc(10, 10, ring, -160, 160)
            bend(inner, p(2.25, 6), p(3.2, 7.95), p(5.6, 7.2))
            bend(inner, p(10, 6), p(10, 10), p(13, 12))
        case .meetings, .people:
            body(circle(7.5, 6.25, 3))
            body(shape(outer, [p(2.5, 17), p(2.5, 12), p(12.5, 12), p(12.5, 17)]))
            arc(12.75, 6.25, 3, -75, 75)
            bend(outer, p(14.75, 12), p(17.5, 12), p(17.5, 17))
        case .writing:
            body(shape(inner, [p(3, 17), p(3.75, 12.75), p(13.5, 3), p(17, 6.5), p(7.25, 16.25)]))
            line(p(11.25, 5.25), p(14.75, 8.75))
            line(p(11.5, 17), p(17, 17))
        case .models:
            body(shape(outer, [p(10, 2.25), p(17, 6), p(17, 14), p(10, 17.75), p(3, 14), p(3, 6)]))
            bend(inner, p(3.75, 6.6), p(10, 10), p(16.25, 6.6))
            line(p(10, 10), p(10, 17))
        case .settings:
            line(p(3, 6.25), p(9.5, 6.25)); line(p(15.5, 6.25), p(17, 6.25))
            line(p(3, 13.75), p(4.5, 13.75)); line(p(10.5, 13.75), p(17, 13.75))
            body(circle(12.5, 6.25, 2.5)); body(circle(7.5, 13.75, 2.5))
        case .sidebar:
            body(box(3, 3, 14, 14, outer))
            line(p(8, 3), p(8, 17))
        case .dictation, .mic:
            body(box(7, 2.5, 6, 10, 3))
            arc(10, 9.5, 5.5, 0, 180)
            line(p(10, 15), p(10, 17.25))
        case .indicator:
            body(box(3, 3, 14, 14, outer))
            d.solid.addPath(box(6.5, 6, 7, 2.5, 1.25))
        case .sounds:
            body(shape(inner, [p(3, 7), p(6, 7), p(10.25, 3.25), p(10.25, 16.75), p(6, 13), p(3, 13)]))
            arc(10.5, 10, 3, -50, 50); arc(10.5, 10, 6.25, -50, 50)
        case .privacy:
            var shield = Path()
            shield.move(to: p(8.95, 2.9))
            shield.addQuadCurve(to: p(11.05, 2.9), control: p(10, 2.5))
            shield.addLine(to: p(15.4, 4.55))
            shield.addQuadCurve(to: p(16.5, 6.1), control: p(16.5, 4.95))
            shield.addLine(to: p(16.5, 9.5))
            shield.addCurve(to: p(10, 17.5), control1: p(16.5, 13.75), control2: p(13.5, 16.4))
            shield.addCurve(to: p(3.5, 9.5), control1: p(6.5, 16.4), control2: p(3.5, 13.75))
            shield.addLine(to: p(3.5, 6.1))
            shield.addQuadCurve(to: p(4.6, 4.55), control: p(3.5, 4.95))
            shield.closeSubpath()
            body(shield)
            bend(inner, p(7, 9.75), p(9.25, 12), p(13, 8))
        case .about, .info, .alert:
            body(circle(10, 10, ring))
            if self == .alert { line(p(10, 6.5), p(10, 10.5)); dot(10, 13.5) }
            else { line(p(10, 9.5), p(10, 13.5)); dot(10, 6.5) }
        case .stop: d.solid.addPath(box(4.5, 4.5, 11, 11, outer))
        case .play: d.solid.addPath(shape(inner, [p(5.5, 3.25), p(17, 10), p(5.5, 16.75)]))
        case .pause: d.solid.addPath(box(5, 4, 3.5, 12, inner)); d.solid.addPath(box(11.5, 4, 3.5, 12, inner))
        case .record: d.lines.addPath(circle(10, 10, ring)); d.solid.addPath(circle(10, 10, 3.25))
        case .copy:
            body(box(7.5, 7.5, 9.5, 9.5, outer))
            bend(outer, p(12.5, 4.5), p(12.5, 3), p(3, 3), p(3, 12.5), p(4.5, 12.5))
        case .more: for x in [4.5, 10, 15.5] as [CGFloat] { dot(x, 10) }
        case .search: d.lines.addPath(circle(8.75, 8.75, 5.75)); line(p(13, 13), p(17, 17))
        case .check: bend(inner, p(3.75, 10.5), p(8, 14.75), p(16.25, 5.75))
        case .chevronDown: bend(inner, p(5, 7.5), p(10, 12.5), p(15, 7.5))
        case .chevronRight: bend(inner, p(7.5, 5), p(12.5, 10), p(7.5, 15))
        case .choose: bend(inner, p(6, 7.75), p(10, 3.75), p(14, 7.75)); bend(inner, p(6, 12.25), p(10, 16.25), p(14, 12.25))
        case .plus: line(p(10, 4), p(10, 16)); line(p(4, 10), p(16, 10))
        case .close: line(p(5.25, 5.25), p(14.75, 14.75)); line(p(14.75, 5.25), p(5.25, 14.75))
        case .trash:
            line(p(3, 5.5), p(17, 5.5))
            bend(inner, p(7.25, 5.5), p(7.25, 2.75), p(12.75, 2.75), p(12.75, 5.5))
            bend(outer, p(4.75, 5.5), p(5.5, 17.25), p(14.5, 17.25), p(15.25, 5.5))
            line(p(8.25, 9), p(8.25, 13.5)); line(p(11.75, 9), p(11.75, 13.5))
        case .folder: body(shape(outer, [p(2.75, 3.5), p(8.5, 3.5), p(10.75, 6), p(17.25, 6), p(17.25, 16.5), p(2.75, 16.5)]))
        case .download:
            line(p(10, 3), p(10, 12.5)); bend(inner, p(5.75, 8.5), p(10, 12.75), p(14.25, 8.5))
            line(p(4, 17), p(16, 17))
        case .retry:
            arc(10, 10.5, 6.75, -40, 270)
            bend(inner, p(9.25, 1.75), p(11.75, 3.75), p(9.25, 6))
        case .export:
            line(p(10, 12), p(10, 2.75)); bend(inner, p(6.25, 6.25), p(10, 2.5), p(13.75, 6.25))
            bend(outer, p(7, 8.5), p(3.5, 8.5), p(3.5, 17), p(16.5, 17), p(16.5, 8.5), p(13, 8.5))
        case .globe:
            body(circle(10, 10, ring))
            d.lines.addEllipse(in: CGRect(x: 6.75, y: 10 - ring, width: 6.5, height: ring * 2))
            line(p(10 - ring, 10), p(10 + ring, 10))
        case .clock: body(circle(10, 10, ring)); bend(inner, p(10, 5.75), p(10, 10), p(13, 12))
        case .words:
            line(p(3, 5), p(17, 5)); line(p(3, 10), p(17, 10)); line(p(3, 15), p(12, 15))
        case .sparkle:
            body(shape(0.8, [p(8.75, 2.5), p(10.75, 7.25), p(15.5, 9.25), p(10.75, 11.25), p(8.75, 16), p(6.75, 11.25), p(2, 9.25), p(6.75, 7.25)]))
            line(p(15.5, 13.5), p(15.5, 17.5)); line(p(13.5, 15.5), p(17.5, 15.5))
        case .lock:
            body(box(4, 8.5, 12, 9, outer))
            line(p(7, 8.5), p(7, 6)); arc(10, 6, 3, 180, 360); line(p(13, 6), p(13, 8.5))
        case .link:
            line(p(8.5, 11.5), p(16.25, 3.75)); bend(inner, p(11, 3.25), p(16.75, 3.25), p(16.75, 9))
            bend(outer, p(8, 5), p(3.5, 5), p(3.5, 16.5), p(15, 16.5), p(15, 12))
        }
        return d
    }

    /// The menu bar's lily, in its own colours, which read on a light bar and
    /// a dark one. While Monet listens or writes it sits on the water.
    @MainActor static func menuImage(size: CGFloat, busy: Bool) -> NSImage {
        let image = NSImage(size: NSSize(width: size, height: size), flipped: true) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            func fill(_ path: CGPath, _ rgb: UInt32) {
                context.addPath(path)
                context.setFillColor(CGColor(srgbRed: CGFloat((rgb >> 16) & 255) / 255, green: CGFloat((rgb >> 8) & 255) / 255, blue: CGFloat(rgb & 255) / 255, alpha: 1))
                context.fillPath()
            }
            if busy { fill(CGPath(roundedRect: rect.insetBy(dx: 0, dy: 0.5), cornerWidth: size * 0.28, cornerHeight: size * 0.28, transform: nil), 0x24506B) }
            let inset = busy ? size * 0.09 : 0
            context.translateBy(x: inset, y: inset)
            context.scaleBy(x: (size - inset * 2) / 20, y: (size - inset * 2) / 20)
            let petal = Petal().path(in: CGRect(x: -2.9, y: -11.5, width: 5.8, height: 11.5))
            for (angle, scale, rgb) in [(-64.0, 0.86, UInt32(0xE0608F)), (64, 0.86, 0xE0608F), (-33, 0.94, 0xF08CB0), (33, 0.94, 0xF08CB0), (0, 1.0, 0xF7B4CB)] {
                let turn = CGAffineTransform(translationX: 10, y: 13.4).rotated(by: angle * .pi / 180).scaledBy(x: scale, y: scale)
                fill(petal.applying(turn).cgPath, rgb)
            }
            fill(CGPath(ellipseIn: CGRect(x: 7.8, y: 10.3, width: 4.4, height: 3.4), transform: nil), 0xF5B729)
            fill(CGPath(roundedRect: CGRect(x: 1.5, y: 14.2, width: 17, height: 2.1), cornerWidth: 1.05, cornerHeight: 1.05, transform: nil), busy ? 0x9DCBEA : 0x4F93BF)
            fill(CGPath(roundedRect: CGRect(x: 5.5, y: 17.4, width: 9, height: 1.9), cornerWidth: 0.95, cornerHeight: 0.95, transform: nil), busy ? 0x7FB2D6 : 0x74AFD3)
            return true
        }
        image.isTemplate = false
        return image
    }
}

/// Takes its colour from the foreground style around it.
struct Icon: View {
    let name: IconName
    var size: CGFloat
    /// Fills the body of the icon softly, to say "you are here".
    var tinted: Bool

    init(_ name: IconName, size: CGFloat = 16, tinted: Bool = false) {
        self.name = name
        self.size = size
        self.tinted = tinted
    }

    var body: some View {
        let scale = CGAffineTransform(scaleX: size / 20, y: size / 20)
        let drawing = name.drawing
        // One weight for every icon, never thinner than reads on screen.
        let width = max(1.25, size * 1.6 / 20)
        ZStack {
            if tinted { drawing.tint.applying(scale).fill().opacity(0.18) }
            drawing.lines.applying(scale).stroke(style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
            drawing.solid.applying(scale).fill()
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// An icon that turns into a tick for a moment after the thing is done.
struct DoneIcon: View {
    let icon: IconName
    let isDone: Bool
    var size: CGFloat = 16
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Icon(icon, size: size)
                .scaleEffect(isDone ? 0.4 : 1).opacity(isDone ? 0 : 1)
            Icon(.check, size: size)
                .scaleEffect(isDone ? 1 : 0.4).opacity(isDone ? 1 : 0)
        }
        .animation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.65), value: isDone)
    }
}

/// The mark: a water lily with your voice rippling out beneath it, on a 24-point grid.
struct BrandMark: View {
    var size: CGFloat
    var voice: Color
    var cursor: Color

    var body: some View {
        let unit = size / 24
        ZStack {
            // Three petals.
            ForEach([-52.0, 52.0, 0], id: \.self) { angle in
                Petal()
                    .frame(width: (angle == 0 ? 7 : 6) * unit, height: (angle == 0 ? 13 : 11) * unit)
                    .rotationEffect(.degrees(angle), anchor: .bottom)
                    .position(x: 12 * unit, y: (angle == 0 ? 8.5 : 9.5) * unit)
                    .foregroundStyle(cursor.opacity(angle == 0 ? 1 : 0.8))
            }
            Capsule(style: .circular).frame(width: 20 * unit, height: 2.4 * unit).position(x: 12 * unit, y: 17.5 * unit).foregroundStyle(voice)
            Capsule(style: .circular).frame(width: 11 * unit, height: 2.4 * unit).position(x: 12 * unit, y: 21.6 * unit).foregroundStyle(voice.opacity(0.7))
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

struct Petal: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let base = CGPoint(x: rect.midX, y: rect.maxY), tip = CGPoint(x: rect.midX, y: rect.minY)
        let w = rect.width, h = rect.height
        path.move(to: base)
        path.addCurve(to: tip, control1: CGPoint(x: rect.minX - w * 0.2, y: rect.maxY - h * 0.3), control2: CGPoint(x: rect.minX + w * 0.1, y: rect.minY))
        path.addCurve(to: base, control1: CGPoint(x: rect.maxX - w * 0.1, y: rect.minY), control2: CGPoint(x: rect.maxX + w * 0.2, y: rect.maxY - h * 0.3))
        path.closeSubpath()
        return path
    }
}

/// The app icon: a water lily on a painted pond, drawn to macOS's icon grid.
struct AppIconView: View {
    var body: some View {
        let tile = RoundedRectangle(cornerRadius: 186, style: .continuous)
        Image(nsImage: Painting.image(.icon))
            .resizable()
            .interpolation(.high)
            .frame(width: 824, height: 824)
            .clipShape(tile)
            .overlay(tile.strokeBorder(LinearGradient(colors: [Color.white.opacity(0.55), Color.white.opacity(0.05)], startPoint: .top, endPoint: .bottom), lineWidth: 6))
            .shadow(color: .black.opacity(0.28), radius: 22, y: 16)
            .frame(width: 1024, height: 1024)
    }
}
