import AVFoundation
import AppKit

/// A sound that can be assigned to a cue: a macOS system alert, a file the
/// user imported, or nothing at all.
struct SoundAsset: Identifiable, Hashable, Sendable {
    enum Kind: String, Sendable {
        case none, builtin, system, custom
    }

    let kind: Kind
    /// System sound name, or the file name inside the app's Sounds folder.
    let name: String

    var id: String {
        switch kind {
        case .none: return "none"
        case .builtin: return "builtin:\(name)"
        case .system: return "system:\(name)"
        case .custom: return "custom:\(name)"
        }
    }

    var displayName: String {
        switch kind {
        case .none: return "None"
        case .builtin:
            let parts = name.split(separator: "-")
            return parts.map { $0.capitalized }.joined(separator: " ")
        case .system: return name
        case .custom: return SoundAsset.prettify(name)
        }
    }

    static let none = SoundAsset(kind: .none, name: "")

    static func builtin(_ name: String) -> SoundAsset { SoundAsset(kind: .builtin, name: name) }
    static func system(_ name: String) -> SoundAsset { SoundAsset(kind: .system, name: name) }
    static func custom(_ fileName: String) -> SoundAsset { SoundAsset(kind: .custom, name: fileName) }

    /// Parses the persisted `"custom:my-sound.mp3"` form.
    static func parse(_ identifier: String) -> SoundAsset {
        if identifier.hasPrefix("builtin:") {
            return .builtin(String(identifier.dropFirst("builtin:".count)))
        }
        if identifier.hasPrefix("system:") {
            return .system(String(identifier.dropFirst("system:".count)))
        }
        if identifier.hasPrefix("custom:") {
            return .custom(String(identifier.dropFirst("custom:".count)))
        }
        return .none
    }

    /// "soundshelfstudio-deep-ui-chime-585839.mp3" → "Deep Ui Chime".
    private static func prettify(_ fileName: String) -> String {
        var stem = (fileName as NSString).deletingPathExtension
        stem = stem.replacingOccurrences(of: "_", with: "-")
        var words = stem.split(separator: "-").map(String.init)
        // Freesound-style names carry a numeric id and an author prefix.
        if let last = words.last, last.allSatisfy(\.isNumber) { words.removeLast() }
        if words.count > 2, words[0].count > 6 { words.removeFirst() }
        let cleaned = words.filter { !$0.isEmpty }.map { $0.capitalized }
        return cleaned.isEmpty ? stem : cleaned.joined(separator: " ")
    }
}

/// System sounds worth offering, plus everything the user has imported.
@MainActor
final class SoundLibrary: ObservableObject {
    static let shared = SoundLibrary()

    static let systemSoundNames = [
        "Tink", "Pop", "Bottle", "Submarine", "Glass", "Hero",
        "Morse", "Ping", "Purr", "Blow", "Frog", "Funk", "Basso", "Sosumi"
    ]

    @Published private(set) var customSounds: [SoundAsset] = []

    private var players: [AVAudioPlayer] = []
    private let fileManager = FileManager.default

    private init() {
        reload()
    }

    var soundsDirectory: URL {
        let directory = SessionStore.shared.rootDirectory.appendingPathComponent("Sounds", isDirectory: true)
        try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    var allAssets: [SoundAsset] {
        [.none] + SoundTheme.allCases.filter { $0 != .system }.flatMap { [$0.start, $0.stop, $0.error].map(SoundAsset.parse) }
            + SoundLibrary.systemSoundNames.map { .system($0) } + customSounds
    }

    func reload() {
        let contents = (try? fileManager.contentsOfDirectory(
            at: soundsDirectory,
            includingPropertiesForKeys: nil
        )) ?? []
        customSounds = contents
            .filter { SoundLibrary.supportedExtensions.contains($0.pathExtension.lowercased()) }
            .map { SoundAsset.custom($0.lastPathComponent) }
            .sorted { $0.displayName < $1.displayName }
    }

    static let supportedExtensions: Set<String> = ["mp3", "wav", "aiff", "aif", "m4a", "caf"]

    // MARK: - Import

    @discardableResult
    func importSound(from url: URL) -> SoundAsset? {
        guard SoundLibrary.supportedExtensions.contains(url.pathExtension.lowercased()) else { return nil }
        var destination = soundsDirectory.appendingPathComponent(url.lastPathComponent)
        var attempt = 1
        while fileManager.fileExists(atPath: destination.path) {
            let stem = (url.lastPathComponent as NSString).deletingPathExtension
            destination = soundsDirectory.appendingPathComponent("\(stem)-\(attempt).\(url.pathExtension)")
            attempt += 1
        }
        do {
            try fileManager.copyItem(at: url, to: destination)
            reload()
            AppLogger.log("imported sound \(destination.lastPathComponent)")
            return .custom(destination.lastPathComponent)
        } catch {
            AppLogger.log("sound import failed: \(error.localizedDescription)")
            return nil
        }
    }

    func delete(_ asset: SoundAsset) {
        guard asset.kind == .custom else { return }
        try? fileManager.removeItem(at: soundsDirectory.appendingPathComponent(asset.name))
        reload()
    }

    // MARK: - Playback

    func play(_ asset: SoundAsset, volume: Float) {
        switch asset.kind {
        case .none:
            return
        case .builtin:
            guard let url = Bundle.main.url(forResource: asset.name, withExtension: "wav", subdirectory: "Sounds") else { return }
            play(fileURL: url, volume: volume)
        case .system:
            guard let sound = NSSound(named: NSSound.Name(asset.name)) else { return }
            if sound.isPlaying { sound.stop() }
            sound.volume = max(0, min(1, volume))
            sound.play()
        case .custom:
            play(fileURL: soundsDirectory.appendingPathComponent(asset.name), volume: volume)
        }
    }

    func play(fileURL: URL, volume: Float) {
        do {
            let player = try AVAudioPlayer(contentsOf: fileURL)
            player.volume = max(0, min(1, volume))
            player.play()
            players.append(player)
            // Keep only what is still sounding, so players are released promptly.
            players.removeAll { !$0.isPlaying && $0 !== player }
        } catch {
            AppLogger.log("custom sound playback failed: \(error.localizedDescription)")
        }
    }
}
