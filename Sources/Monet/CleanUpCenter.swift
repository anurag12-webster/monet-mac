import Foundation

/// Owns the models that rewrite transcripts: the rules, S1-mini, and whichever
/// cloud accounts the user connected.
@MainActor
final class CleanUpCenter: ObservableObject {
    static let shared = CleanUpCenter()

    enum LocalModelState: Equatable {
        case notInstalled
        case downloading(Double)
        case installed
        case failed(String)
    }

    let chatGPT = ChatGPTAccount()
    let claude = APIKeyAccount(provider: .anthropic)
    let gemini = APIKeyAccount(provider: .google)

    @Published private(set) var s1State: LocalModelState = S1MiniFormatter.isInstalled ? .installed : .notInstalled

    private let rules = RuleCleaner()
    private let s1 = S1MiniFormatter()
    private lazy var chatGPTCleaner = ChatGPTCleaner(account: chatGPT)
    private lazy var claudeCleaner = APIKeyCleaner(account: claude) { Preferences.shared.claudeModel }
    private lazy var geminiCleaner = APIKeyCleaner(account: gemini) { Preferences.shared.geminiModel }
    private var download: Task<Void, Never>?

    func cleaner(for engine: CleanUpEngine) -> any TextCleaner {
        switch engine {
        case .instant: rules
        case .s1Mini: s1
        case .chatGPT: chatGPTCleaner
        case .claude: claudeCleaner
        case .gemini: geminiCleaner
        }
    }

    func isReady(_ engine: CleanUpEngine) -> Bool {
        switch engine {
        case .instant: true
        case .s1Mini: s1State == .installed
        case .chatGPT: chatGPT.isSignedIn
        case .claude: claude.hasKey
        case .gemini: gemini.hasKey
        }
    }

    /// The cloud model that follows spoken instructions, if any is connected.
    var voiceEditEngine: CleanUpEngine? {
        let preferences = Preferences.shared
        let candidates = [preferences.editEngine, preferences.cleanUpEngine].compactMap { $0 } + [.claude, .chatGPT, .gemini]
        return candidates.first { $0.supportsVoiceEdits && isReady($0) }
    }

    func keyAccount(for engine: CleanUpEngine) -> APIKeyAccount? {
        switch engine {
        case .claude: claude
        case .gemini: gemini
        default: nil
        }
    }

    /// S1-mini holds about 1.4 GB and reloads in a moment.
    func releaseLocalModel() { s1.unload() }

    func downloadS1() {
        guard download == nil else { return }
        s1State = .downloading(0)
        download = Task {
            defer { download = nil }
            do {
                try await S1MiniFormatter.download { fraction in
                    Task { @MainActor in
                        if case .downloading = CleanUpCenter.shared.s1State { CleanUpCenter.shared.s1State = .downloading(fraction) }
                    }
                }
                s1State = .installed
                Preferences.shared.useCleanUp(.s1Mini)
            } catch {
                s1State = Task.isCancelled ? .notInstalled : .failed(error.localizedDescription)
            }
        }
    }

    func cancelS1Download() {
        download?.cancel()
        s1State = .notInstalled
    }

    func removeS1() {
        s1.unload()
        try? FileManager.default.removeItem(at: StorageLocations.formatterModel)
        s1State = .notInstalled
        if Preferences.shared.cleanUpEngine == .s1Mini { Preferences.shared.cleanUpEngine = .instant }
    }
}
