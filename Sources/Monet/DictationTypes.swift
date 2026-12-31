import Foundation

/// How the shortcut starts and ends a dictation.
enum ActivationMode: String, CaseIterable, Identifiable, Codable, Sendable {
    /// Hold to talk, or tap to keep listening until the next tap.
    case automatic
    case hold
    case toggle

    var id: String { rawValue }

    var title: String {
        switch self {
        case .automatic: "Hold or tap"
        case .hold: "Hold"
        case .toggle: "Tap"
        }
    }

    var detail: String {
        switch self {
        case .automatic: "Hold to talk and let go to finish, or tap once and tap again when you’re done."
        case .hold: "Listens only while you hold the shortcut."
        case .toggle: "Tap to start, tap again to finish."
        }
    }
}

/// How formal Clean Up makes the text. Raw values are S1-mini's own
/// `Styling` control values.
enum FormatStyle: String, CaseIterable, Identifiable, Codable, Sendable {
    case casual
    case semiCasual = "semi-casual"
    case semiFormal = "semi-formal"
    case formal

    var id: String { rawValue }

    var title: String {
        switch self {
        case .casual: "Casual"
        case .semiCasual: "Relaxed"
        case .semiFormal: "Standard"
        case .formal: "Formal"
        }
    }
}

/// "S1-mini" by "Superwhisper". Its licence asks for that exact naming.
enum FormatterModel {
    static let name = "S1-mini"
    static let author = "Superwhisper"
    static let repo = "superwhisper/s1-mini"
    /// Pinned so the weights and the prompt they expect can't drift apart.
    static let revision = "88f6b15896c73bbb13a3b596e0afe8ea0d5150b4"
    static let files = [
        "config.json", "generation_config.json", "tokenizer.json", "tokenizer_config.json",
        "vocab.json", "merges.txt", "model.safetensors", "LICENSE", "NOTICE",
    ]
    static let downloadSize = "1.5 GB"
}

/// Where Monet keeps its files. `MONET_HOME` points a test run at a
/// scratch folder so it can't touch real history.
enum StorageLocations {
    static let root: URL = {
        let url: URL
        if let override = ProcessInfo.processInfo.environment["MONET_HOME"], !override.isEmpty {
            url = URL(fileURLWithPath: override, isDirectory: true)
        } else {
            let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            let folder = support.appendingPathComponent("Monet", isDirectory: true)
            // Builds from before the app had its name kept recordings here.
            let earlier = support.appendingPathComponent("MossType", isDirectory: true)
            let files = FileManager.default
            url = !files.fileExists(atPath: folder.path) && files.fileExists(atPath: earlier.path) ? earlier : folder
        }
        return ensure(url)
    }()

    /// Serial, so quick successive saves land in order.
    static let writes = DispatchQueue(label: "com.oss.monet.storage", qos: .utility)

    static var formatterModel: URL { root.appendingPathComponent("S1-mini", isDirectory: true) }
    static var vocabulary: URL { root.appendingPathComponent("vocabulary.json") }
    static var hubCatalog: URL { root.appendingPathComponent("hub-catalog.json") }
    static var hubInstalled: URL { root.appendingPathComponent("hub-installed.json") }

    @discardableResult
    static func ensure(_ url: URL) -> URL {
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}

/// Per-session inputs that shape recognition.
struct RecognitionOptions: Sendable {
    var vocabulary: [String] = []
    /// BCP-47 code, or `nil` to follow the system or let the model decide.
    var language: String?
}

enum SpeechEngineError: LocalizedError {
    case unsupportedLanguage
    case unavailableOnThisMac
    case notLoaded

    var errorDescription: String? {
        switch self {
        case .unsupportedLanguage: "Apple Speech doesn’t support this language."
        case .unavailableOnThisMac: "Apple Speech needs macOS 26 on a supported Mac."
        case .notLoaded: "The speech model isn’t loaded yet."
        }
    }
}

struct TimeoutError: Error {}

/// Runs `operation`, throwing `TimeoutError` once `seconds` pass, even when the
/// operation is stuck in native code and ignores cancellation.
func withTimeout<T: Sendable>(seconds: Double, _ operation: @escaping @Sendable () async throws -> T) async throws -> T {
    let (results, continuation) = AsyncThrowingStream.makeStream(of: T.self)
    let work = Task.detached(priority: .userInitiated) {
        do {
            continuation.yield(try await operation())
            continuation.finish()
        } catch {
            continuation.finish(throwing: error)
        }
    }
    let timer = Task.detached {
        try await Task.sleep(for: .seconds(seconds))
        continuation.finish(throwing: TimeoutError())
    }
    defer {
        work.cancel()
        timer.cancel()
    }
    for try await result in results { return result }
    throw CancellationError()
}
