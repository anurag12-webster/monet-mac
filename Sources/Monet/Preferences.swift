import AppKit
import Combine
import SwiftUI

enum HUDStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    /// Wraps around the MacBook camera housing, Dynamic Island style.
    case notchIsland
    case pill

    var id: String { rawValue }

    var title: String { self == .notchIsland ? "Island" : "Pill" }

    var subtitle: String { self == .notchIsland ? "Grows out of the notch" : "Floats where you put it" }

    var isNotchAnchored: Bool { self == .notchIsland }
}

enum HUDPosition: String, Codable, CaseIterable, Identifiable, Sendable {
    case topLeft, topCenter, topRight, bottomLeft, bottomCenter, bottomRight

    var id: String { rawValue }

    var title: String {
        switch self {
        case .topLeft: return "Top Left"
        case .topCenter: return "Top Center"
        case .topRight: return "Top Right"
        case .bottomLeft: return "Bottom Left"
        case .bottomCenter: return "Bottom Center"
        case .bottomRight: return "Bottom Right"
        }
    }
}

enum HUDSize: String, Codable, CaseIterable, Identifiable, Sendable {
    case small, medium, large

    var id: String { rawValue }
    var title: String { rawValue.capitalized }

    var scale: CGFloat {
        switch self {
        case .small: return 0.8
        case .medium: return 1.0
        case .large: return 1.25
        }
    }
}

/// A matched set of start, finish and problem sounds.
enum SoundTheme: String, CaseIterable, Identifiable, Sendable {
    case wood, glass, plastic, synth, system

    var id: String { rawValue }

    var title: String {
        switch self {
        case .wood: "Wood"
        case .glass: "Glass"
        case .plastic: "Click"
        case .synth: "Synth"
        case .system: "Classic Mac"
        }
    }

    var detail: String {
        switch self {
        case .wood: "Warm, hollow taps"
        case .glass: "Clear, quiet chimes"
        case .plastic: "Short and crisp"
        case .synth: "Soft electronic tones"
        case .system: "The sounds macOS ships"
        }
    }

    var start: String { self == .system ? "system:Tink" : "builtin:\(rawValue)-start" }
    var stop: String { self == .system ? "system:Pop" : "builtin:\(rawValue)-stop" }
    var error: String { self == .system ? "system:Basso" : "builtin:\(rawValue)-error" }
}

/// UserDefaults-backed settings shared by the HUD, the engines and the main window.
@MainActor
final class Preferences: ObservableObject {
    static let shared = Preferences()

    private let defaults: UserDefaults
    private var isLoading = true

    @Published var appearance: Appearance = .system { didSet { persist(appearance.rawValue, "appearance") } }
    @Published var hudEnabled: Bool = true { didSet { persist(hudEnabled, "hudEnabled") } }
    @Published var hudStyle: HUDStyle = .notchIsland { didSet { persist(hudStyle.rawValue, "hudStyle") } }
    @Published var hudShowsTranscript: Bool = true { didSet { persist(hudShowsTranscript, "hudShowsTranscript") } }
    /// Off unless asked for: what you said shouldn't be on show to whoever is looking.
    @Published var menuShowsRecent: Bool = false { didSet { persist(menuShowsRecent, "menuShowsRecent") } }
    @Published var hudPosition: HUDPosition = .bottomCenter { didSet { persist(hudPosition.rawValue, "hudPosition") } }
    @Published var hudSize: HUDSize = .medium { didSet { persist(hudSize.rawValue, "hudSize") } }
    @Published var hudAccentHex: String = "#788C5D" { didSet { persist(hudAccentHex, "hudAccentHex") } }
    /// Tint the HUD with the app’s own green instead of a hand-picked colour.
    @Published var hudUsesThemeAccent: Bool = true { didSet { persist(hudUsesThemeAccent, "hudUsesThemeAccent") } }
    @Published var hudNotchGlow: Bool = true { didSet { persist(hudNotchGlow, "hudNotchGlow") } }
    @Published var soundsEnabled: Bool = true { didSet { persist(soundsEnabled, "soundsEnabled") } }
    @Published var soundVolume: Double = 0.6 { didSet { persist(soundVolume, "soundVolume") } }
    @Published var startSoundID: String = "builtin:wood-start" { didSet { persist(startSoundID, "startSoundID") } }
    @Published var stopSoundID: String = "builtin:wood-stop" { didSet { persist(stopSoundID, "stopSoundID") } }
    @Published var errorSoundID: String = "builtin:wood-error" { didSet { persist(errorSoundID, "errorSoundID") } }
    @Published var hotkey: Shortcut = .modifiers([.fn, .leftControl]) { didSet { persist(try? JSONEncoder().encode(hotkey), "hotkey") } }
    /// The voice edit shortcut, or nil while voice edits are off.
    @Published var editShortcut: Shortcut? = nil { didSet { persist(editShortcut.flatMap { try? JSONEncoder().encode($0) }, "editShortcut") } }
    @Published var activationMode: ActivationMode = .automatic { didSet { persist(activationMode.rawValue, "activationMode") } }
    @Published var escapeToCancel: Bool = true { didSet { persist(escapeToCancel, "escapeToCancel") } }
    @Published var dictationModelID: String = ModelCatalog.defaultDictationModelID { didSet { persist(dictationModelID, "dictationModelID") } }
    @Published var meetingModelID: String = ModelCatalog.defaultMeetingModelID { didSet { persist(meetingModelID, "meetingModelID") } }
    /// How often a model without live streaming commits text, in seconds.
    @Published var chunkCommitSeconds: Double = 4 { didSet { persist(chunkCommitSeconds, "chunkCommitSeconds") } }
    /// Spoken language as a BCP-47 code; nil lets the model decide.
    @Published var language: String? = nil { didSet { persist(language, "language") } }
    /// Types words while you talk. Clean Up needs the whole thought, so it waits until you finish.
    @Published var typeAsYouSpeak: Bool = true { didSet { persist(typeAsYouSpeak, "typeAsYouSpeak") } }
    @Published var restoreClipboard: Bool = true { didSet { persist(restoreClipboard, "restoreClipboard") } }
    @Published var addTrailingSpace: Bool = true { didSet { persist(addTrailingSpace, "addTrailingSpace") } }
    @Published var formattingEnabled: Bool = false { didSet { persist(formattingEnabled, "formattingEnabled") } }
    @Published var cleanUpEngine: CleanUpEngine = .instant { didSet { persist(cleanUpEngine.rawValue, "cleanUpEngine") } }
    @Published var formatStyle: FormatStyle = .semiFormal { didSet { persist(formatStyle.rawValue, "formatStyle") } }
    @Published var allowLists: Bool = true { didSet { persist(allowLists, "allowLists") } }
    @Published var emailInMailApps: Bool = true { didSet { persist(emailInMailApps, "emailInMailApps") } }
    @Published var appStyles: [AppStyleRule] = [] { didSet { persist(try? JSONEncoder().encode(appStyles), "appStyles") } }
    /// Cloud model for voice edits; nil picks whichever is set up.
    @Published var editEngine: CleanUpEngine? = nil { didSet { persist(editEngine?.rawValue, "editEngine") } }
    @Published var chatGPTModel: String? = nil { didSet { persist(chatGPTModel, "chatGPTModel") } }
    @Published var chatGPTReasoning: String? = nil { didSet { persist(chatGPTReasoning, "chatGPTReasoning") } }
    @Published var claudeModel: String? = nil { didSet { persist(claudeModel, "claudeModel") } }
    @Published var geminiModel: String? = nil { didSet { persist(geminiModel, "geminiModel") } }
    /// nil follows the system’s default microphone.
    @Published var inputDeviceUID: String? = nil { didSet { persist(inputDeviceUID, "inputDeviceUID") } }
    @Published var recordingEnabled: Bool = true { didSet { persist(recordingEnabled, "recordingEnabled") } }
    /// 0 keeps recordings forever.
    @Published var recordingRetentionDays: Int = 30 { didSet { persist(recordingRetentionDays, "recordingRetentionDays") } }
    @Published var keepTranscripts: Bool = true { didSet { persist(keepTranscripts, "keepTranscripts") } }
    @Published var showsInDock: Bool = true { didSet { persist(showsInDock, "showsInDock") } }
    @Published var hasCompletedOnboarding: Bool = false { didSet { persist(hasCompletedOnboarding, "hasCompletedOnboarding") } }
    @Published var sidebarCollapsed: Bool = false { didSet { persist(sidebarCollapsed, "sidebarCollapsed") } }

    /// Setting an engine up is the opt-in, so it takes over and Clean Up turns on.
    func useCleanUp(_ engine: CleanUpEngine) {
        cleanUpEngine = engine
        formattingEnabled = true
    }

    func apply(_ theme: SoundTheme) {
        startSoundID = theme.start
        stopSoundID = theme.stop
        errorSoundID = theme.error
    }

    /// The set in use, or nil once cues have been picked one by one.
    var soundTheme: SoundTheme? {
        SoundTheme.allCases.first { $0.start == startSoundID && $0.stop == stopSoundID && $0.error == errorSoundID }
    }

    var tokens: ThemeTokens { ThemeTokens(isDark: appearance.isDark) }

    /// The colour the HUD paints itself with.
    var accentColor: Color { Color(nsColor: accentNSColor) }

    var accentNSColor: NSColor {
        if hudUsesThemeAccent { return NSColor(hex: "#F6B9CB")! }
        return NSColor(hex: hudAccentHex) ?? .systemGreen
    }

    private init() {
        // A test run names its own suite so it can't disturb real settings.
        let suite = ProcessInfo.processInfo.environment["MONET_DEFAULTS"].flatMap { $0.isEmpty ? nil : $0 }
        defaults = suite.flatMap(UserDefaults.init(suiteName:)) ?? .standard
        load()
        isLoading = false
    }

    private func key(_ name: String) -> String { "Monet." + name }

    private func persist(_ value: Any?, _ name: String) {
        guard !isLoading else { return }
        if let value {
            defaults.set(value, forKey: key(name))
        } else {
            defaults.removeObject(forKey: key(name))
        }
    }

    private func load() {
        if let value = defaults.string(forKey: key("appearance")).flatMap(Appearance.init(rawValue:)) { appearance = value }
        if let value = defaults.object(forKey: key("hudEnabled")) as? Bool { hudEnabled = value }
        if let value = defaults.string(forKey: key("hudStyle")).flatMap(HUDStyle.init(rawValue:)) { hudStyle = value }
        if let value = defaults.object(forKey: key("hudShowsTranscript")) as? Bool { hudShowsTranscript = value }
        if let value = defaults.object(forKey: key("menuShowsRecent")) as? Bool { menuShowsRecent = value }
        if let value = defaults.string(forKey: key("hudPosition")).flatMap(HUDPosition.init(rawValue:)) { hudPosition = value }
        if let value = defaults.string(forKey: key("hudSize")).flatMap(HUDSize.init(rawValue:)) { hudSize = value }
        if let value = defaults.string(forKey: key("hudAccentHex")) { hudAccentHex = value }
        if let value = defaults.object(forKey: key("hudUsesThemeAccent")) as? Bool { hudUsesThemeAccent = value }
        if let value = defaults.object(forKey: key("hudNotchGlow")) as? Bool { hudNotchGlow = value }
        if let value = defaults.object(forKey: key("soundsEnabled")) as? Bool { soundsEnabled = value }
        if let value = defaults.object(forKey: key("soundVolume")) as? Double { soundVolume = value }
        if let value = defaults.string(forKey: key("startSoundID")) { startSoundID = value }
        if let value = defaults.string(forKey: key("stopSoundID")) { stopSoundID = value }
        if let value = defaults.string(forKey: key("errorSoundID")) { errorSoundID = value }
        if let value = defaults.data(forKey: key("hotkey")).flatMap({ try? JSONDecoder().decode(Shortcut.self, from: $0) }) { hotkey = value }
        if let value = defaults.data(forKey: key("editShortcut")).flatMap({ try? JSONDecoder().decode(Shortcut.self, from: $0) }) { editShortcut = value }
        if let value = defaults.string(forKey: key("activationMode")).flatMap(ActivationMode.init(rawValue:)) { activationMode = value }
        if let value = defaults.object(forKey: key("escapeToCancel")) as? Bool { escapeToCancel = value }
        if let value = defaults.string(forKey: key("dictationModelID")), ModelCatalog.entry(id: value) != nil { dictationModelID = value }
        if let value = defaults.string(forKey: key("meetingModelID")), ModelCatalog.entry(id: value) != nil { meetingModelID = value }
        if let value = defaults.object(forKey: key("chunkCommitSeconds")) as? Double { chunkCommitSeconds = value }
        if let value = defaults.string(forKey: key("language")) { language = value }
        if let value = defaults.object(forKey: key("typeAsYouSpeak")) as? Bool { typeAsYouSpeak = value }
        if let value = defaults.object(forKey: key("restoreClipboard")) as? Bool { restoreClipboard = value }
        if let value = defaults.object(forKey: key("addTrailingSpace")) as? Bool { addTrailingSpace = value }
        if let value = defaults.object(forKey: key("formattingEnabled")) as? Bool { formattingEnabled = value }
        if let value = defaults.string(forKey: key("cleanUpEngine")).flatMap(CleanUpEngine.init(rawValue:)) { cleanUpEngine = value }
        if let value = defaults.string(forKey: key("formatStyle")).flatMap(FormatStyle.init(rawValue:)) { formatStyle = value }
        if let value = defaults.object(forKey: key("allowLists")) as? Bool { allowLists = value }
        if let value = defaults.object(forKey: key("emailInMailApps")) as? Bool { emailInMailApps = value }
        if let value = defaults.data(forKey: key("appStyles")).flatMap({ try? JSONDecoder().decode([AppStyleRule].self, from: $0) }) { appStyles = value }
        if let value = defaults.string(forKey: key("editEngine")).flatMap(CleanUpEngine.init(rawValue:)) { editEngine = value }
        if let value = defaults.string(forKey: key("chatGPTModel")) { chatGPTModel = value }
        if let value = defaults.string(forKey: key("chatGPTReasoning")) { chatGPTReasoning = value }
        if let value = defaults.string(forKey: key("claudeModel")) { claudeModel = value }
        if let value = defaults.string(forKey: key("geminiModel")) { geminiModel = value }
        if let value = defaults.string(forKey: key("inputDeviceUID")) { inputDeviceUID = value }
        if let value = defaults.object(forKey: key("recordingEnabled")) as? Bool { recordingEnabled = value }
        if let value = defaults.object(forKey: key("recordingRetentionDays")) as? Int { recordingRetentionDays = value }
        if let value = defaults.object(forKey: key("keepTranscripts")) as? Bool { keepTranscripts = value }
        if let value = defaults.object(forKey: key("showsInDock")) as? Bool { showsInDock = value }
        if let value = defaults.object(forKey: key("hasCompletedOnboarding")) as? Bool { hasCompletedOnboarding = value }
        if let value = defaults.object(forKey: key("sidebarCollapsed")) as? Bool { sidebarCollapsed = value }
        chunkCommitSeconds = max(2, chunkCommitSeconds)
    }
}

extension NSColor {
    /// Parses "#RRGGBB" / "RRGGBB"; returns nil for anything else.
    convenience init?(hex: String) {
        var text = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("#") { text.removeFirst() }
        guard text.count == 6, let value = UInt32(text, radix: 16) else { return nil }
        self.init(
            srgbRed: CGFloat((value >> 16) & 0xFF) / 255,
            green: CGFloat((value >> 8) & 0xFF) / 255,
            blue: CGFloat(value & 0xFF) / 255,
            alpha: 1
        )
    }

    var hexString: String {
        guard let converted = usingColorSpace(.sRGB) else { return "#788C5D" }
        let red = Int((converted.redComponent * 255).rounded())
        let green = Int((converted.greenComponent * 255).rounded())
        let blue = Int((converted.blueComponent * 255).rounded())
        return String(format: "#%02X%02X%02X", red, green, blue)
    }
}
