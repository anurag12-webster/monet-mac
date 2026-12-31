import Foundation

/// Speech architectures Monet has a runtime for. Raw values are the names
/// mlx-audio-swift's loader understands.
enum SpeechFamily: String, Codable, CaseIterable, Sendable {
    case whisper
    case qwen3ASR = "qwen3_asr"
    case parakeet
    case nemotronASR = "nemotron_asr"
    case cohere = "cohere_asr"
    case canary
    case voxtral = "voxtral_realtime"
    case glm = "glmasr"
    case senseVoice = "sensevoice"
    case moss = "moss_transcribe_diarize"
    case granite = "granite_speech"
    case moonshine
    case fireRed = "fireredasr2"

    var title: String {
        switch self {
        case .whisper: "Whisper"
        case .qwen3ASR: "Qwen3 ASR"
        case .parakeet: "Parakeet"
        case .nemotronASR: "Nemotron ASR"
        case .cohere: "Cohere Transcribe"
        case .canary: "Canary"
        case .voxtral: "Voxtral Realtime"
        case .glm: "GLM ASR"
        case .senseVoice: "SenseVoice"
        case .moss: "MOSS Transcribe"
        case .granite: "Granite Speech"
        case .moonshine: "Moonshine"
        case .fireRed: "FireRed ASR"
        }
    }

    /// Whether the loader also reads weights as Transformers publishes them,
    /// which opens up the original repos and their fine-tunes.
    var loadsTransformersWeights: Bool { self == .whisper }

    /// Matches a `model_type` exactly: near misses such as `cohere_asr_v2` or
    /// `voxtral` are different architectures that would fail to load.
    init?(modelType: String) {
        switch modelType.lowercased() {
        case "whisper": self = .whisper
        case "qwen3_asr": self = .qwen3ASR
        case "parakeet", "parakeet_tdt", "parakeet_ctc", "parakeet_rnnt": self = .parakeet
        case "nemotron_asr": self = .nemotronASR
        case "cohere_asr": self = .cohere
        case "canary": self = .canary
        case "voxtral_realtime": self = .voxtral
        case "glmasr", "glm_asr": self = .glm
        case "sensevoice": self = .senseVoice
        case "moss_transcribe_diarize": self = .moss
        case "granite_speech": self = .granite
        case "moonshine": self = .moonshine
        case "fireredasr2": self = .fireRed
        default: return nil
        }
    }
}

/// One speech model on Hugging Face, trimmed to what the catalogue shows.
struct HubModel: Codable, Identifiable, Hashable, Sendable {
    let id: String
    var family: SpeechFamily?
    var modelType: String?
    var downloads: Int
    var likes: Int
    var trending: Double
    var lastModified: Date?
    var languages: [String]
    var license: String?
    var parameters: Int64?
    /// Weight bytes as published; nil until the file list has been read.
    var bytes: Int64?
    var gated: Bool
    /// Converted for Apple's MLX, as opposed to standard PyTorch weights.
    var isMLX: Bool
    /// Why this model can't run here, or nil when it can.
    var blocker: String?

    var author: String { String(id.split(separator: "/").first ?? "") }
    var name: String { String(id.split(separator: "/").last ?? "") }
    var isRunnable: Bool { blocker == nil }
    var pageURL: URL { URL(string: "https://huggingface.co/\(id)") ?? URL(string: "https://huggingface.co")! }

    /// "parakeet-tdt-0.6b-v3" → "Parakeet TDT 0.6B v3".
    var displayName: String {
        var words = name.split(whereSeparator: { $0 == "-" || $0 == "_" }).map(String.init)
        words.removeAll { $0.lowercased() == "mlx" }
        return words.map(Self.prettyWord).joined(separator: " ")
    }

    private static let acronyms: Set<String> = ["tdt", "ctc", "asr", "rnnt", "glm", "moss", "stt", "fp16", "bf16", "fp32"]

    private static func prettyWord(_ word: String) -> String {
        let lower = word.lowercased()
        if acronyms.contains(lower) { return lower.uppercased() }
        if lower.range(of: #"^\d+(\.\d+)?[bm]$"#, options: .regularExpression) != nil { return lower.uppercased() }
        if lower.range(of: #"^(v\d.*|\d+bit|q\d+)$"#, options: .regularExpression) != nil { return lower }
        guard let first = word.first, first.isLowercase else { return word }
        return first.uppercased() + word.dropFirst()
    }

    /// One plain sentence built from what the repo publishes.
    var summary: String {
        var parts: [String] = []
        if languages.count > 6 {
            parts.append("\(languages.count) languages")
        } else if !languages.isEmpty {
            let names = languages.compactMap { Locale(identifier: "en").localizedString(forLanguageCode: $0) }
            parts.append(names.formatted(.list(type: .and)))
        }
        if let parameters { parts.append("\(Self.compact(parameters)) parameters") }
        if parts.isEmpty { return "By \(author)" }
        return parts.joined(separator: ", ") + ", by \(author)"
    }

    static func compact(_ value: Int64) -> String {
        switch value {
        case 1_000_000_000...: String(format: "%.1fB", Double(value) / 1e9)
        case 1_000_000...: "\(Int((Double(value) / 1e6).rounded()))M"
        case 1_000...: "\(Int((Double(value) / 1e3).rounded()))K"
        default: "\(value)"
        }
    }
}

// MARK: - Parsing

extension HubModel {
    /// The slice of the Hub's model JSON this app reads.
    private struct Payload: Decodable {
        struct Config: Decodable { var model_type: String? }
        struct Tensors: Decodable {
            var total: Int64?
            var totalFileSize: Int64?
        }
        struct File: Decodable { var rfilename: String }
        enum Gate: Decodable {
            case open, closed
            init(from decoder: Decoder) throws {
                let value = try decoder.singleValueContainer()
                // `false`, or the string "auto" / "manual".
                self = ((try? value.decode(Bool.self)) == false) ? .open : .closed
            }
        }

        var id: String
        var config: Config?
        var downloads: Int?
        var likes: Int?
        var trendingScore: Double?
        var lastModified: String?
        var tags: [String]?
        var safetensors: Tensors?
        var siblings: [File]?
        var gated: Gate?
        var pipeline_tag: String?
        var library_name: String?
    }

    /// Skips entries it can't read instead of failing the whole page.
    private struct Lossy: Decodable {
        var payload: Payload?
        init(from decoder: Decoder) throws { payload = try? Payload(from: decoder) }
    }

    static func parseList(_ data: Data) throws -> [HubModel] {
        try JSONDecoder().decode([Lossy].self, from: data).compactMap { $0.payload.flatMap(HubModel.init) }
    }

    private init?(_ payload: Payload) {
        // The id becomes a folder name and part of a URL.
        guard payload.id.range(of: #"^[A-Za-z0-9][\w.-]*/[A-Za-z0-9][\w.-]*$"#, options: .regularExpression) != nil,
              !payload.id.contains("..") else { return nil }
        let tags = payload.tags ?? []
        let lower = payload.id.lowercased()
        // Aligners and draft models share an architecture but don't transcribe.
        guard !["align", "-draft", "diariz", "-tts", "vad"].contains(where: { lower.contains($0) && !lower.contains("transcribe-diarize") }) else { return nil }

        id = payload.id
        modelType = payload.config?.model_type
        // Parakeet's NeMo config names no type, so its repo name has to do.
        family = modelType.map { SpeechFamily(modelType: $0) } ?? (lower.contains("parakeet") ? .parakeet : nil)
        downloads = payload.downloads ?? 0
        likes = payload.likes ?? 0
        trending = payload.trendingScore ?? 0
        lastModified = payload.lastModified.flatMap(HubModel.date)
        languages = tags.filter { $0.range(of: "^[a-z]{2,3}$", options: .regularExpression) != nil && !["mlx", "asr", "stt", "tts", "tdt", "ctc", "vad", "sts"].contains($0) }
        license = tags.first { $0.hasPrefix("license:") }.map { String($0.dropFirst(8)) }
        parameters = payload.safetensors?.total
        bytes = payload.safetensors?.totalFileSize
        gated = payload.gated == .closed

        isMLX = tags.contains("mlx") || payload.library_name?.hasPrefix("mlx") == true
        let hasWeights = (payload.siblings ?? []).contains { HubAPI.isWeights($0.rfilename) }
        if family == nil {
            blocker = modelType.map { "Monet can’t run the “\($0)” architecture yet." } ?? "The repo doesn’t say which architecture it uses."
        } else if !hasWeights {
            blocker = "Its weights aren’t published as safetensors."
        } else if !isMLX, let family, !family.loadsTransformersWeights {
            blocker = "This is the PyTorch version. Look for an MLX version of it."
        } else {
            blocker = nil
        }
    }

    private static func date(_ text: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: text)
    }
}

// MARK: - API

/// Talks to huggingface.co. Requests carry nothing about the user beyond the
/// token they chose to add.
enum HubAPI {
    struct File: Decodable, Sendable {
        struct LFS: Decodable, Sendable { var oid: String }
        var type: String
        var path: String
        var size: Int64
        var lfs: LFS?
    }

    static let tokenService = "com.oss.monet.huggingface"
    static var token: String? { APIKeyKeychain.load(service: tokenService) }

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 20
        return URLSession(configuration: configuration)
    }()

    static func listURL(filters: [String], pipeline: String?, search: String) -> URL {
        var components = URLComponents(string: "https://huggingface.co/api/models")!
        var items = filters.map { URLQueryItem(name: "filter", value: $0) }
        if let pipeline { items.append(URLQueryItem(name: "pipeline_tag", value: pipeline)) }
        if !search.isEmpty { items.append(URLQueryItem(name: "search", value: search)) }
        items += [URLQueryItem(name: "sort", value: "downloads"), URLQueryItem(name: "limit", value: "200")]
        items += expansions
        components.queryItems = items
        return components.url!
    }

    private static let expansions = ["config", "downloads", "likes", "trendingScore", "lastModified", "tags", "safetensors", "siblings", "gated", "pipeline_tag", "library_name"]
        .map { URLQueryItem(name: "expand", value: $0) }

    /// What Hugging Face says right now about one repo.
    static func model(repo: String) async throws -> HubModel? {
        var components = URLComponents(string: "https://huggingface.co/api/models/\(repo)")!
        components.queryItems = expansions
        let data = try await get(components.url!)
        return try HubModel.parseList(Data("[".utf8) + data + Data("]".utf8)).first
    }

    /// Models matching a search that can run here: MLX conversions, which often
    /// carry an `stt` tag but no pipeline tag, and standard Whisper repos.
    static func search(_ query: String) async throws -> [HubModel] {
        async let tagged = get(listURL(filters: ["mlx"], pipeline: "automatic-speech-recognition", search: query))
        async let loose = get(listURL(filters: ["mlx", "stt"], pipeline: nil, search: query))
        async let whisper = get(listURL(filters: ["whisper"], pipeline: "automatic-speech-recognition", search: query))
        var known = Set<String>()
        return try await [tagged, loose, whisper].flatMap(HubModel.parseList).filter { $0.isRunnable && known.insert($0.id).inserted }
    }

    /// Weights a loader would pick up: at the top level, and not an adapter.
    static func isWeights(_ path: String) -> Bool {
        path.hasSuffix(".safetensors") && !path.contains("/") && !path.hasPrefix("adapter")
    }

    /// The files worth downloading: weights, configs and tokenizers.
    static func files(repo: String) async throws -> [File] {
        needed(try await listing(repo: repo, folder: ""))
    }

    static func listing(repo: String, folder: String) async throws -> [File] {
        let url = URL(string: "https://huggingface.co/api/models/\(repo)/tree/main/\(folder)?recursive=true")!
        return try JSONDecoder().decode([File].self, from: try await get(url))
    }

    /// Repos often carry the same weights twice, so take one copy.
    static func needed(_ files: [File]) -> [File] {
        let files = files.filter(isNeeded)
        let hasMain = files.contains { $0.path == "model.safetensors" }
        return files.filter { file in
            guard file.path.hasSuffix(".safetensors") else { return !file.path.contains("fp32") }
            return isWeights(file.path) && !(hasMain && file.path.hasPrefix("model.") && file.path != "model.safetensors")
        }
    }

    private static let wanted: Set<String> = ["safetensors", "json", "txt", "model", "jinja", "tiktoken", "mvn", "vocab", "yaml"]

    static func isNeeded(_ file: File) -> Bool {
        // Paths become file names on disk, so nothing may climb out.
        guard file.type == "file", !file.path.hasPrefix("/"),
              !file.path.split(separator: "/").contains(where: { $0 == ".." || $0.hasPrefix(".") }) else { return false }
        return wanted.contains((file.path as NSString).pathExtension.lowercased())
    }

    static func download(repo: String, to directory: URL, progress: @escaping @Sendable (Double, Int64) -> Void) async throws {
        let files = try await files(repo: repo)
        guard files.contains(where: { $0.path.hasSuffix(".safetensors") }) else { throw DownloadError.status(404) }
        let total = files.reduce(0) { $0 + $1.size }
        let token = token
        let base = URL(string: "https://huggingface.co/\(repo)/resolve/main/")!
        try await FileDownloader.download(
            files.map { .init(url: base.appendingPathComponent($0.path), fileName: $0.path, size: $0.size, sha256: $0.lfs?.oid, bearerToken: token) },
            to: directory
        ) { progress($0, total) }
    }

    private static func get(_ url: URL) async throws -> Data {
        var request = URLRequest(url: url)
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        let (data, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        guard response.statusCode == 200 else { throw DownloadError.status(response.statusCode) }
        return data
    }
}

/// The live list: fetched from Hugging Face, cached for offline use, and
/// refreshed whenever the page opens on a stale copy.
@MainActor
final class HubCatalog: ObservableObject {
    static let shared = HubCatalog()

    @Published private(set) var models: [HubModel] = []
    @Published private(set) var searchResults: [HubModel] = []
    @Published private(set) var isLoading = false
    @Published private(set) var refreshedAt: Date?
    @Published private(set) var error: String?

    /// Models the user installed, kept so they still resolve offline or after
    /// they drop off the list.
    @Published private(set) var installed: [String: HubModel] = [:]

    private struct Snapshot: Codable {
        var date: Date
        var models: [HubModel]
    }

    private static let staleAfter: TimeInterval = 30 * 60
    private var searchTask: Task<Void, Never>?

    private init() {
        if let data = try? Data(contentsOf: StorageLocations.hubCatalog),
           let snapshot = try? JSONDecoder().decode(Snapshot.self, from: data) {
            models = snapshot.models
            refreshedAt = snapshot.date
        }
        if let data = try? Data(contentsOf: StorageLocations.hubInstalled),
           let saved = try? JSONDecoder().decode([String: HubModel].self, from: data) {
            installed = saved
        }
    }

    func refreshIfStale() {
        if let refreshedAt, !models.isEmpty, Date().timeIntervalSince(refreshedAt) < Self.staleAfter { return }
        refresh()
    }

    func refresh() {
        guard !isLoading else { return }
        isLoading = true
        error = nil
        Task {
            defer { isLoading = false }
            do {
                let fresh = try await withThrowingTaskGroup(of: HubModel?.self) { group in
                    for repo in ModelCatalog.hubPicks { group.addTask { try await HubAPI.model(repo: repo) } }
                    var found: [HubModel] = []
                    for try await model in group { if let model { found.append(model) } }
                    return found
                }
                models = fresh
                refreshedAt = Date()
                ModelStore.shared.refreshAll()
                if let data = try? JSONEncoder().encode(Snapshot(date: Date(), models: fresh)) {
                    try? data.write(to: StorageLocations.hubCatalog, options: .atomic)
                }
                AppLogger.log("hub catalogue refreshed; \(fresh.count) models, \(fresh.filter(\.isRunnable).count) runnable")
            } catch {
                self.error = models.isEmpty
                    ? "Couldn’t reach Hugging Face. \(error.localizedDescription)"
                    : "Showing the saved list. \(error.localizedDescription)"
                AppLogger.log("hub catalogue refresh failed: \(error.localizedDescription)")
            }
        }
    }

    /// Asks the Hub itself once typing pauses, so search isn't limited to the
    /// most downloaded models.
    func search(_ query: String) {
        searchTask?.cancel()
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard query.count >= 2 else {
            searchResults = []
            return
        }
        searchTask = Task {
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            do {
                let found = try await HubAPI.search(query)
                guard !Task.isCancelled else { return }
                searchResults = found
                error = nil
            } catch {
                guard !Task.isCancelled else { return }
                self.error = "Couldn’t search Hugging Face. \(error.localizedDescription)"
            }
            ModelStore.shared.refreshAll()
        }
    }

    func model(repo: String) -> HubModel? {
        installed[repo] ?? models.first { $0.id == repo } ?? searchResults.first { $0.id == repo }
    }

    func remember(_ model: HubModel) {
        installed[model.id] = model
        saveInstalled()
    }

    func forget(repo: String) {
        installed[repo] = nil
        saveInstalled()
    }

    private func saveInstalled() {
        guard let data = try? JSONEncoder().encode(installed) else { return }
        try? data.write(to: StorageLocations.hubInstalled, options: .atomic)
    }
}
