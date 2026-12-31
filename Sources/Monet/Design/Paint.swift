import AppKit
import SwiftUI

/// The paint that marks what can be acted on. Paper holds what is read.
/// Each tone is painted once and kept, so a painted control costs one image.
@MainActor enum Swatch: Hashable {
    case water, waterHover, waterDown, lily, lilyHover, lilyDown, leaf, sky

    private var colors: (base: UInt32, strokes: [UInt32]) {
        switch self {
        case .water: (0x3E5596, [0x40599C, 0x4C64A6, 0x5B5E9E, 0x3F6F8C, 0x354C8A])
        case .waterHover: (0x4C65A8, [0x536CB0, 0x6078B8, 0x6E70AE, 0x4E829C, 0x47609E])
        case .waterDown: (0x2F427A, [0x2B3D72, 0x384C86, 0x46487E, 0x2D566E])
        case .lily: (0xF4B6C8, [0xF2A9C0, 0xF8C7D4, 0xEC9AB8, 0xFBDDE2, 0xF6C0B0])
        case .lilyHover: (0xF8C6D5, [0xF6BCCD, 0xFBD6E0, 0xF2AEC6, 0xFDE8EC, 0xF9CFC2])
        case .lilyDown: (0xE89AB5, [0xE48CAB, 0xEFAAC1, 0xDB80A2, 0xEDA99A])
        case .leaf: (0x417A41, [0x3A7340, 0x4C8C4A, 0x5C9049, 0x2F6A48])
        case .sky: (0xBCC3EA, [0xAFC2EA, 0xC6C9F0, 0xD6C3E6, 0x9FB4E0, 0xE6E0F4])
        }
    }

    private static var cache: [Swatch: NSImage] = [:]

    var image: NSImage {
        if let image = Self.cache[self] { return image }
        let size = CGSize(width: 180, height: 44), scale: CGFloat = 3
        let context = CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8,
                                bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.scaleBy(x: scale, y: scale)
        func color(_ rgb: UInt32, _ alpha: CGFloat) -> CGColor {
            CGColor(srgbRed: CGFloat((rgb >> 16) & 255) / 255, green: CGFloat((rgb >> 8) & 255) / 255, blue: CGFloat(rgb & 255) / 255, alpha: alpha)
        }
        context.setFillColor(color(colors.base, 1))
        context.fill(CGRect(origin: .zero, size: size))
        // The same strokes every time, so hover changes colour and nothing jumps.
        var seed: UInt64 = 3
        func between(_ a: CGFloat, _ b: CGFloat) -> CGFloat {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return a + (b - a) * CGFloat(seed >> 40) / CGFloat(1 << 24)
        }
        for _ in 0..<110 {
            context.saveGState()
            context.translateBy(x: between(0, size.width), y: between(0, size.height))
            context.rotate(by: between(-0.3, 0.3))
            let w = between(18, 34), h = between(5.5, 9)
            context.setFillColor(color(colors.strokes[Int(between(0, CGFloat(colors.strokes.count) - 0.01))], 0.75))
            context.addPath(CGPath(roundedRect: CGRect(x: -w / 2, y: -h / 2, width: w, height: h), cornerWidth: h / 2, cornerHeight: h / 2, transform: nil))
            context.fillPath()
            context.restoreGState()
        }
        let image = NSImage(cgImage: context.makeImage()!, size: size)
        Self.cache[self] = image
        return image
    }
}

/// A swatch filling whatever shape it is clipped to.
struct Paint: View {
    let swatch: Swatch
    init(_ swatch: Swatch) { self.swatch = swatch }

    var body: some View {
        Color.clear
            .overlay { Image(nsImage: swatch.image).resizable().scaledToFill() }
            .clipped()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// The little flower that marks where you are, in its own colours at any size.
struct Lily: View {
    var size: CGFloat

    var body: some View {
        ZStack {
            ForEach([-66.0, 66, -36, 36, 0], id: \.self) { angle in
                Petal()
                    .fill(Color(rgb: abs(angle) > 50 ? 0xE57BA3 : (angle == 0 ? 0xF7C3D2 : 0xEF9AB9)))
                    .frame(width: size * 0.3, height: size * (angle == 0 ? 0.68 : 0.58))
                    .rotationEffect(.degrees(angle), anchor: .bottom)
                    .offset(y: angle == 0 ? -size * 0.02 : size * 0.03)
            }
            Circle().fill(Color(rgb: 0xFFC53D)).frame(width: size * 0.2, height: size * 0.2).offset(y: size * 0.24)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

extension ThemeTokens {
    /// Pond water by day, the lily by night.
    @MainActor func primaryPaint(hovering: Bool = false, pressed: Bool = false) -> Swatch {
        if isDark { return pressed ? .lilyDown : (hovering ? .lilyHover : .lily) }
        return pressed ? .waterDown : (hovering ? .waterHover : .water)
    }
    var onPaint: Color { isDark ? Color(rgb: 0x3A1626) : .white }
    var paintShadow: Color { isDark ? .clear : .black.opacity(0.35) }
}
