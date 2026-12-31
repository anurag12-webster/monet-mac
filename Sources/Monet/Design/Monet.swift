import AppKit
import SwiftUI

/// The pond the whole app is painted from. Each painting is made once from the
/// same seed and kept as a bitmap, so it costs nothing to draw again.
@MainActor enum Painting {
    enum Kind: Hashable { case day, dusk, icon }

    private static var cache: [Kind: NSImage] = [:]

    static func image(_ kind: Kind) -> NSImage {
        if let image = cache[kind] { return image }
        let image = paint(kind)
        cache[kind] = image
        return image
    }

    private struct Seeded: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return state ^ (state >> 29)
        }
    }

    private static func paint(_ kind: Kind) -> NSImage {
        let size = kind == .icon ? CGSize(width: 824, height: 824) : CGSize(width: 600, height: 900)
        let pixels = kind == .icon ? size : CGSize(width: size.width * 1.5, height: size.height * 1.5)
        let context = CGContext(data: nil, width: Int(pixels.width), height: Int(pixels.height), bitsPerComponent: 8,
                                bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        // Draw with the origin at the top left.
        context.translateBy(x: 0, y: pixels.height)
        context.scaleBy(x: pixels.width / size.width, y: -pixels.height / size.height)

        var random = Seeded(state: 11)
        func between(_ a: CGFloat, _ b: CGFloat) -> CGFloat { .random(in: a...b, using: &random) }
        func pick(_ list: [UInt32]) -> UInt32 { list.randomElement(using: &random)! }
        func dab(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ rgb: UInt32, _ alpha: CGFloat = 1, _ angle: CGFloat = 0) {
            context.saveGState()
            context.translateBy(x: x, y: y)
            context.rotate(by: angle)
            context.setFillColor(CGColor(srgbRed: CGFloat((rgb >> 16) & 255) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
                                         blue: CGFloat(rgb & 255) / 255, alpha: alpha))
            context.addPath(CGPath(roundedRect: CGRect(x: -w / 2, y: -h / 2, width: w, height: h),
                                   cornerWidth: h / 2, cornerHeight: h / 2, transform: nil))
            context.fillPath()
            context.restoreGState()
        }
        func pad(_ x: CGFloat, _ y: CGFloat, _ rx: CGFloat, _ ry: CGFloat, _ greens: [UInt32]) {
            for _ in 0..<Int(rx * 2.6) {
                let a = between(0, 6.283), d = sqrt(between(0, 1))
                if a > 5.5, a < 6 { continue }
                dab(x + cos(a) * d * rx, y + sin(a) * d * ry, between(rx * 0.12, rx * 0.22), between(rx * 0.06, rx * 0.09), pick(greens), 1, between(-0.2, 0.2))
            }
        }
        func lily(_ x: CGFloat, _ y: CGFloat, _ s: CGFloat) {
            for (count, length, lift, colors) in [(11, 150.0, 0.0, [UInt32(0xF2A9C0), 0xE98BB0]), (8, 112, 22, [0xF8C7D4, 0xFBDDE2]), (5, 68, 44, [0xFFF0EE, 0xFDE7D9])] {
                for i in 0..<count {
                    let a = -CGFloat.pi + CGFloat(i) / CGFloat(count - 1) * .pi
                    for step in 0..<7 {
                        let d = CGFloat(length) * CGFloat(step) / 7 * s
                        dab(x + cos(a) * d, y - CGFloat(lift) * s + sin(a) * d * 0.72, CGFloat(46 - step * 2) * s, CGFloat(32 - step * 3) * s, pick(colors), 1, a)
                    }
                }
            }
            for _ in 0..<60 { dab(x + between(-34, 34) * s, y - 57 * s + between(-20, 12) * s, between(14, 24) * s, between(8, 13) * s, pick([0xFFD24A, 0xFFB52E, 0xFFE58A]), 1, between(-1, 1)) }
        }

        let top: [UInt32], low: [UInt32]
        if kind == .dusk {
            top = [0x2E4468, 0x36507A, 0x473F6E, 0x2C5670, 0x574A78]
            low = [0x14283A, 0x173246, 0x1D3F44, 0x22344F, 0x24463C]
        } else {
            top = [0x9DBFE0, 0x86A9D6, 0xB7C7E8, 0x7FB0B8, 0xC9B8DD]
            low = [0x3E7389, 0x2F5F7A, 0x4F8B7E, 0x55749F, 0x6FA37A]
        }
        if kind == .icon {
            let top: [UInt32] = [0x9DBFE0, 0x86A9D6, 0xB7C7E8, 0x7FB0B8, 0xC9B8DD]
            let low: [UInt32] = [0x3E7389, 0x2F5F7A, 0x4F8B7E, 0x55749F, 0x6FA37A]
            let ground = [CGColor(srgbRed: 0.56, green: 0.71, blue: 0.85, alpha: 1), CGColor(srgbRed: 0.18, green: 0.37, blue: 0.48, alpha: 1)]
            context.drawLinearGradient(CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: ground as CFArray, locations: [0, 1])!,
                                       start: .zero, end: CGPoint(x: 0, y: size.height), options: [])
            for _ in 0..<2600 {
                let y = between(0, 824), x = between(-20, 844)
                dab(x, y, between(34, 80), between(10, 19), pick(y < 330 + between(-90, 90) ? top : low), 0.9, between(-0.12, 0.12))
            }
            // Ripples going out from the flower: the voice.
            for (ring, radius) in [190.0, 280.0, 375.0].enumerated() {
                let count = Int(radius / 4.2)
                for i in 0..<count {
                    let a = CGFloat(i) / CGFloat(count) * 2 * .pi
                    dab(412 + cos(a) * radius, 505 + sin(a) * radius * 0.46, between(26, 46), between(9, 14),
                        pick([0xF4F1E0, 0xDCEAF4, 0xFBE3C8]), 0.95 - CGFloat(ring) * 0.24, atan2(cos(a) * 0.46, -sin(a)))
                }
            }
            for _ in 0..<520 {
                let a = between(0, 6.283), d = sqrt(between(0, 1))
                if a > 5.5, a < 6 { continue }
                dab(412 + cos(a) * d * 200, 540 + sin(a) * d * 92, between(24, 44), between(12, 18), pick([0x3F7F45, 0x5C9A4A, 0x77AE55, 0x2F6A48, 0x93BC5E]), 1, between(-0.2, 0.2))
            }
            lily(412, 505, 1)
            return NSImage(cgImage: context.makeImage()!, size: size)
        }

        let horizon = size.height * 0.4
        let ground: [UInt32] = kind == .dusk ? [0x2E4064, 0x1C3342, 0x16303A] : [0x9DB6D8, 0x548094, 0x417572]
        let colors = ground.map { rgb in
            CGColor(srgbRed: CGFloat((rgb >> 16) & 255) / 255, green: CGFloat((rgb >> 8) & 255) / 255, blue: CGFloat(rgb & 255) / 255, alpha: 1)
        }
        context.drawLinearGradient(CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: colors as CFArray, locations: [0, 0.55, 1])!,
                                   start: .zero, end: CGPoint(x: 0, y: size.height), options: [])
        for _ in 0..<Int(size.width * size.height / 260) {
            let x = between(-20, size.width + 20), y = between(0, size.height)
            dab(x, y, between(34, 80), between(10, 19), pick(y < horizon + between(-110, 110) ? top : low), 0.8, between(-0.22, 0.22))
        }

        let greens: [UInt32] = kind == .dusk ? [0x2F5A41, 0x3D6B45, 0x254B3C, 0x4A7A4C] : [0x3F7F45, 0x5C9A4A, 0x77AE55, 0x2F6A48, 0x93BC5E]
        pad(110, 640, 120, 42, greens)
        pad(470, 560, 90, 30, greens)
        pad(320, 752, 150, 50, greens)
        lily(330, 735, 0.62)
        lily(196, 600, 0.3)
        return NSImage(cgImage: context.makeImage()!, size: size)
    }
}

/// Water behind a part of the app, washed out as much as its text needs.
struct Water: View {
    var dark: Bool
    var anchor: Alignment = .bottom

    var body: some View {
        Color.clear
            .overlay(alignment: anchor) {
                Image(nsImage: Painting.image(dark ? .dusk : .day)).resizable().scaledToFill()
            }
            .clipped()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
