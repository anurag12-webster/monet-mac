import AppKit
import CoreText
import SwiftUI

enum Appearance: String, CaseIterable, Identifiable, Sendable {
    case system, light, dark

    var id: String { rawValue }
    var title: String { rawValue.capitalized }

    var nsAppearance: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }

    @MainActor var isDark: Bool {
        switch self {
        case .light: false
        case .dark: true
        case .system: NSApplication.shared.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        }
    }
}

/// Colours taken from a lily pond: morning light by day, evening water by night.
struct ThemeTokens: Equatable, Sendable {
    let isDark: Bool

    private func pick(_ light: UInt32, _ dark: UInt32) -> Color { Color(rgb: isDark ? dark : light) }

    // Canvas and ink: lilac mist by day, the indigo pond by night.
    var background: Color { pick(0xF8F6FB, 0x131427) }
    var sidebar: Color { pick(0xEDEDF8, 0x171931) }
    var surface: Color { pick(0xFFFFFF, 0x1D1F3A) }
    var sunken: Color { pick(0xF1EFF8, 0x181A31) }
    var active: Color { pick(0xE2E2F3, 0x2E3158) }
    var hover: Color { pick(0xEBEAF6, 0x25284A) }
    var text: Color { pick(0x1E2142, 0xF4F2FC) }
    var prose: Color { pick(0x2F3356, 0xE3E1F3) }
    var secondaryText: Color { pick(0x535880, 0xB6B5D8) }
    var subtleText: Color { pick(0x676C91, 0x9796BD) }
    var border: Color { pick(0xE5E3F1, 0x2D2F52) }
    var strongBorder: Color { pick(0xC8C7E0, 0x464979) }

    // Cobalt water by day, periwinkle by night.
    var accent: Color { pick(0x40599C, 0xB2C1F6) }
    var accentSoft: Color { pick(0xE5E8F9, 0x2B3060) }
    var onAccent: Color { pick(0xFFFFFF, 0x171B36) }
    var danger: Color { pick(0xA83E48, 0xF0969E) }
    var dangerSoft: Color { pick(0xF9E3E5, 0x40263A) }

    /// Stable colours for the people in a meeting.
    var speakers: [Color] {
        [pick(0x3F77AD, 0x7FB0DC), pick(0xB85A36, 0xE39372), pick(0x4D7D4A, 0x9CC995), pick(0x6E62B8, 0xA99EE6),
         pick(0xA07A14, 0xE5C366), pick(0xA8456A, 0xDE8AA9), pick(0x2F807A, 0x80C6BF), pick(0x7A6E5A, 0xC9BFAE)]
    }

    // One type scale for the whole app.
    var titleFont: Font { ui(24, weight: .bold) }
    var headingFont: Font { ui(14, weight: .semibold) }
    var bodyFont: Font { ui(13.5) }
    var smallFont: Font { ui(12) }

    func ui(_ size: CGFloat, weight: Font.Weight = .regular) -> Font { Self.font("Schibsted Grotesk", size, weight) }

    private static func font(_ family: String, _ size: CGFloat, _ weight: Font.Weight) -> Font {
        let value: NSFont.Weight = switch weight {
        case .medium: .medium
        case .semibold: .semibold
        case .bold: .bold
        case .heavy, .black: .heavy
        default: .regular
        }
        let descriptor = NSFontDescriptor(fontAttributes: [
            .family: family,
            .traits: [NSFontDescriptor.TraitKey.weight: value.rawValue],
        ])
        return Font(NSFont(descriptor: descriptor, size: size) ?? .systemFont(ofSize: size, weight: value))
    }
}

/// Every animation in the app is one of these, so things move alike:
/// soft to start and settling once, like something on water.
enum Motion {
    /// Hover, press, small state changes.
    static let quick = Animation.spring(response: 0.28, dampingFraction: 0.86)
    /// Selections sliding, panes changing, rows appearing.
    static let standard = Animation.spring(response: 0.44, dampingFraction: 0.78)
    /// Buttons giving way and springing back.
    static let press = Animation.spring(response: 0.34, dampingFraction: 0.62)
    /// The indicator arriving and leaving.
    static let lively = Animation.spring(response: 0.52, dampingFraction: 0.74)
}

/// Corners get rounder as things get bigger.
enum Radius {
    static let chip: CGFloat = 6
    static let control: CGFloat = 8
    static let card: CGFloat = 12
}

enum AppFonts {
    /// Fonts ship inside the app; nothing is installed on the Mac.
    static func register() {
        let folder = Bundle.main.resourceURL?.appendingPathComponent("Fonts")
        let files = folder.flatMap { try? FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil) } ?? []
        for url in files where url.pathExtension == "ttf" {
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
    }
}

extension Color {
    init(rgb: UInt32) {
        self.init(.sRGB, red: Double(rgb >> 16 & 0xFF) / 255, green: Double(rgb >> 8 & 0xFF) / 255, blue: Double(rgb & 0xFF) / 255)
    }
}

private struct ThemeTokensKey: EnvironmentKey {
    static let defaultValue = ThemeTokens(isDark: true)
}

extension EnvironmentValues {
    // Spelled out because the @Entry macro needs a full Xcode install.
    var tokens: ThemeTokens {
        get { self[ThemeTokensKey.self] }
        set { self[ThemeTokensKey.self] = newValue }
    }
}

enum Metrics {
    static let sidebar: CGFloat = 224
    /// Icons only; still wide enough for the window's buttons above.
    static let sidebarCollapsed: CGFloat = 76
    /// The list in a two-pane screen.
    static let list: CGFloat = 296
    /// Height of the strip that lines up with the window's buttons.
    static let bar: CGFloat = 56
    static let column: CGFloat = 680
}
