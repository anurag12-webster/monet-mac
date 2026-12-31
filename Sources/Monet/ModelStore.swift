import Foundation
import MoonshineVoice

/// Tracks which catalogue models are on disk, downloads them, and removes them.
@MainActor
final class ModelStore: ObservableObject {
    static let shared = ModelStore()

    /// What to show while bytes are coming down.
    struct DownloadInfo: Equatable {
        var receivedBytes: Int64 = 0
        /// nil when the server never told us how big the whole thing is.
        var totalBytes: Int64?
        var fileIndex: Int = 0
        var totalFiles: Int = 0

        var fraction: Double? {
            if let totalBytes, totalBytes > 0 {
                return min(1, Double(receivedBytes) / Double(totalBytes))
            }
            guard totalFiles > 0 else { return nil }
            return min(1, Double(max(0, fileIndex - 1)) / Double(totalFiles))
        }
    }

    enum State: Equatable {
        case notInstalled
        case downloading(DownloadInfo)
        case installed(bytes: Int64)
        case failed(String)
    }

    @Published private(set) var states: [String: State] = [:]

    private var tasks: [String: Task<Void, Never>] = [:]
    /// Bytes finished in earlier files of the current Moonshine download.
    private var completedBytes: [String: Int64] = [:]
    private let fileManager = FileManager.default

    private init() {
        refreshAll()
    }

    // MARK: - Locations

    var modelsDirectory: URL {
        let directory = SessionStore.shared.rootDirectory.appendingPathComponent("Models", isDirectory: true)
        try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    /// Where a Moonshine model's files live. The medium model keeps its original
    /// location so existing installs are not re-downloaded.
    func directory(for entry: ModelEntry) -> URL {
        if entry.id == ModelCatalog.defaultDictationModelID {
            return SessionStore.shared.rootDirectory
                .appendingPathComponent("moonshine-streaming-medium", isDirectory: true)
        }
        return modelsDirectory.appendingPathComponent(entry.id, isDirectory: true)
    }

    // MARK: - State

    func state(for entry: ModelEntry) -> State {
        states[entry.id] ?? .notInstalled
    }

    func isInstalled(_ entry: ModelEntry) -> Bool {
        if case .installed = state(for: entry) { return true }
        return false
    }

    /// What the model menus offer.
    var installedDictationModels: [ModelEntry] {
        var seen = Set<String>()
        return (ModelCatalog.all.filter { $0.roles.contains(.dictation) } + HubCatalog.shared.installed.values.compactMap(ModelCatalog.entry(for:)).sorted { $0.name < $1.name })
            .filter { isInstalled($0) && seen.insert($0.id).inserted }
    }

    func refreshAll() {
        let hub = HubCatalog.shared
        // The list runs to thousands, so only look closely at what has a folder.
        let cache = MeetingEngine.cacheDirectory(for: "a/b").deletingLastPathComponent()
        let folders = Set((try? fileManager.contentsOfDirectory(atPath: cache.path)) ?? [])
        let listed = (hub.models + hub.searchResults + hub.installed.values)
            .filter { folders.contains($0.id.replacingOccurrences(of: "/", with: "_")) || states[ModelCatalog.hubPrefix + $0.id] != nil }
            .compactMap(ModelCatalog.entry(for:))
        for entry in ModelCatalog.all + listed {
            // Leave in-flight downloads alone.
            if case .downloading = states[entry.id] { continue }
            states[entry.id] = detectState(for: entry)
        }
    }

    private func detectState(for entry: ModelEntry) -> State {
        switch entry.backend {
        case .moonshine:
            let directory = directory(for: entry)
            let contents = (try? fileManager.contentsOfDirectory(atPath: directory.path)) ?? []
            let weights = contents.filter { !$0.hasPrefix(".") }
            guard !weights.isEmpty else { return .notInstalled }
            return .installed(bytes: size(of: directory))
        case .appleSpeech:
            return .installed(bytes: 0)
        case .tiny:
            let directory = directory(for: entry)
            guard fileManager.fileExists(atPath: directory.appendingPathComponent(TinyPack.modelFile).path) else { return .notInstalled }
            return .installed(bytes: size(of: directory))
        case .mlxNemotronDiarization(let repository), .mlxParakeet(let repository), .mlxSpeech(let repository, _):
            guard let snapshot = huggingFaceSnapshot(for: repository) else { return .notInstalled }
            // A partial download leaves the folder without weights.
            let contents = (try? fileManager.contentsOfDirectory(atPath: snapshot.path)) ?? []
            guard contents.contains(where: { $0.hasSuffix(".safetensors") }) else { return .notInstalled }
            return .installed(bytes: size(of: snapshot))
        }
    }

    /// mlx-audio stores snapshots at <hf cache>/mlx-audio/<owner>_<repo>.
    func huggingFaceSnapshot(for repository: String) -> URL? {
        let candidates = [
            MeetingEngine.cacheDirectory(for: repository),
            fileManager.homeDirectoryForCurrentUser
                .appendingPathComponent(".cache/huggingface/hub/mlx-audio")
                .appendingPathComponent(repository.replacingOccurrences(of: "/", with: "_"))
        ]
        return candidates.first { fileManager.fileExists(atPath: $0.path) }
    }

    private func size(of directory: URL) -> Int64 {
        guard let enumerator = fileManager.enumerator(
            at: directory,
            includingPropertiesForKeys: [.fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else { return 0 }
        var total: Int64 = 0
        for case let url as URL in enumerator {
            total += Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        return total
    }

    // MARK: - Install / remove

    func install(_ entry: ModelEntry) {
        guard tasks[entry.id] == nil else { return }
        completedBytes[entry.id] = 0
        states[entry.id] = .downloading(DownloadInfo(totalBytes: entry.approximateBytes))
        AppLogger.log("model download started: \(entry.id)")

        let task = Task { [weak self] in
            guard let self else { return }
            do {
                switch entry.backend {
                case .moonshine(let arch):
                    try await self.downloadMoonshine(entry: entry, arch: arch)
                case .appleSpeech:
                    break
                case .tiny(let pack):
                    try await pack.download(to: self.directory(for: entry)) { fraction, total in
                        Task { @MainActor in ModelStore.shared.report(fraction: fraction, total: total, for: entry) }
                    }
                case .mlxNemotronDiarization(let repository), .mlxParakeet(let repository), .mlxSpeech(let repository, _):
                    // Files land in a side folder and move into place only when
                    // all of them are there and match their checksums.
                    try await HubAPI.download(repo: repository, to: MeetingEngine.cacheDirectory(for: repository)) { fraction, total in
                        Task { @MainActor in ModelStore.shared.report(fraction: fraction, total: total, for: entry) }
                    }
                    if let model = HubCatalog.shared.model(repo: repository) { HubCatalog.shared.remember(model) }
                }
                self.states[entry.id] = self.detectState(for: entry)
                AppLogger.log("model download finished: \(entry.id)")
            } catch {
                // Cancelling already put the row back and may have started anew.
                guard !Task.isCancelled else { return }
                self.states[entry.id] = .failed(error.localizedDescription)
                AppLogger.log("model download failed: \(entry.id) — \(error.localizedDescription)")
            }
            self.tasks[entry.id] = nil
            self.completedBytes[entry.id] = nil
        }
        tasks[entry.id] = task
    }

    func cancel(_ entry: ModelEntry) {
        tasks[entry.id]?.cancel()
        tasks[entry.id] = nil
        states[entry.id] = detectState(for: entry)
    }

    func remove(_ entry: ModelEntry) {
        switch entry.backend {
        case .moonshine, .tiny:
            try? fileManager.removeItem(at: directory(for: entry))
        case .appleSpeech:
            return
        case .mlxNemotronDiarization(let repository), .mlxParakeet(let repository), .mlxSpeech(let repository, _):
            if let snapshot = huggingFaceSnapshot(for: repository) {
                try? fileManager.removeItem(at: snapshot)
            }
            HubCatalog.shared.forget(repo: repository)
        }
        states[entry.id] = detectState(for: entry)
        AppLogger.log("model removed: \(entry.id)")
    }

    private func downloadMoonshine(entry: ModelEntry, arch: ModelArch) async throws {
        let root = directory(for: entry)
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        let downloader = AssetDownloader(allowsCellularAccess: true, timeout: 300)
        try await downloader.ensureModelPresent(
            root: root,
            spec: .stt(language: "en", modelArch: arch)
        ) { [weak self] progress in
            // Progress is per file, so carry finished files forward to show a
            // running total rather than a bar that restarts on every file.
            Task { @MainActor in
                guard let self else { return }
                var info = DownloadInfo()
                info.fileIndex = progress.fileIndex
                info.totalFiles = progress.totalFiles
                let carried = self.completedBytes[entry.id] ?? 0
                info.receivedBytes = carried + max(0, progress.bytesDownloaded)
                if progress.bytesTotal > 0, progress.bytesDownloaded >= progress.bytesTotal {
                    self.completedBytes[entry.id] = carried + progress.bytesTotal
                }
                self.states[entry.id] = .downloading(info)
            }
        }
    }

    fileprivate func report(fraction: Double, total: Int64, for entry: ModelEntry) {
        // Late callbacks from a cancelled download must not revive the row.
        guard case .downloading = states[entry.id], tasks[entry.id] != nil else { return }
        states[entry.id] = .downloading(DownloadInfo(
            receivedBytes: Int64(Double(total) * max(0, min(1, fraction))),
            totalBytes: total
        ))
    }
}
