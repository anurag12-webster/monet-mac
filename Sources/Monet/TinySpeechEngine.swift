import Foundation
import TinyASR

/// One TinyASR download: a small model covering a few related languages.
struct TinyPack: Sendable, Equatable {
    /// The file's name on Hugging Face, which lists its languages.
    let id: String
    let bytes: Int64
    /// Languages in the order the pack prefers them.
    let languages: [String]

    static let repository = "TelegramMessenger/TinyASR"

    private init(_ id: String, _ bytes: Int64, _ languages: [String]? = nil) {
        self.id = id
        self.bytes = bytes
        self.languages = languages ?? id.split(separator: "-").map(String.init)
    }

    static let all: [TinyPack] = [
        .init("en-ru-uk", 33_400_935), .init("hi-mr-ur", 31_845_582), .init("en-es-it-pt", 32_201_841), .init("fr-de", 32_274_593),
        .init("zh", 37_248_428), .init("ja", 38_764_152), .init("ko", 37_771_646), .init("ar", 31_288_180), .init("bn", 35_834_382),
        .init("ta-te-kn-ml", 38_749_394), .init("gu-bn-pa-si-or-as", 38_290_793), .init("tr-az", 31_313_496), .init("vi", 36_794_068),
        .init("id-ms", 31_307_736), .init("fa", 35_815_690), .init("en-fa", 30_111_631), .init("pl-cs-sk", 31_813_763),
        .init("nl-sv-no-da-is-af", 38_278_216, ["nl", "sv", "nb", "nn", "da", "is", "af"]), .init("th-lo", 36_804_870), .init("yue", 39_728_127), .init("el", 35_845_004),
        .init("he", 37_799_563), .init("hu-fi-et", 37_774_766), .init("ro-sq", 36_809_390), .init("bg-sr-hr-bs-sl-mk", 36_792_910),
        .init("lt-lv", 36_807_639), .init("be", 36_771_925), .init("ka-hy", 36_813_389), .init("kk-ky", 37_766_858), .init("uz", 34_192_838),
        .init("tt-ba", 37_754_681), .init("tg", 36_742_394), .init("tk", 36_778_359), .init("mn", 36_715_471), .init("ku", 36_787_158),
        .init("am", 36_730_123), .init("my", 35_838_550), .init("en-km", 30_127_841)
    ]

    var languageNames: [String] {
        languages.map { Locale(identifier: "en").localizedString(forLanguageCode: $0) ?? $0 }
    }

    /// Published word error rates worth knowing before choosing (FLEURS test).
    private var note: String {
        switch id {
        case "hi-mr-ur": " Gets 10.4% of Hindi words wrong on the FLEURS test, where Apple Speech gets 26.1%."
        case "ta-te-kn-ml", "gu-bn-pa-si-or-as": " Far more accurate than Apple Speech in these languages."
        default: ""
        }
    }

    var entry: ModelEntry {
        ModelEntry(
            id: "tinyasr-" + id,
            name: "TinyASR " + (languageNames.count > 3 ? languageNames.prefix(2).joined(separator: ", ") + " +\(languageNames.count - 2)" : languageNames.joined(separator: ", ")),
            vendor: "Telegram",
            summary: "A tiny model for \(languageNames.formatted(.list(type: .and))). Types as you talk and adds punctuation." + note,
            backend: .tiny(self),
            roles: [.dictation],
            license: "apache-2.0",
            pageURL: URL(string: "https://huggingface.co/\(Self.repository)")!,
            approximateBytes: bytes + 1_936_861,
            isStreaming: true,
            diarizes: false
        )
    }

    // MARK: Files

    static let modelFile = "model.tzf", voiceFile = "silero_vad.onnx"

    /// Fetches the pack and its voice detector, then unpacks both.
    func download(to directory: URL, progress: @escaping @Sendable (Double, Int64) -> Void) async throws {
        let listed = try await HubAPI.listing(repo: Self.repository, folder: "models")
        let wanted = [("models/\(id).tzf.gz", Self.modelFile), ("models/silero_vad.onnx.gz", Self.voiceFile)]
        let items = try wanted.map { path, name in
            guard let file = listed.first(where: { $0.path == path }) else { throw DownloadError.status(404) }
            return FileDownloader.Item(url: URL(string: "https://huggingface.co/\(Self.repository)/resolve/main/\(path)")!,
                                       fileName: name + ".gz", size: file.size, sha256: file.lfs?.oid)
        }
        let total = items.reduce(0) { $0 + ($1.size ?? 0) }
        try await FileDownloader.download(items, to: directory) { progress($0, total) }
        try await Task.detached {
            // The model goes last: its presence is what counts as installed.
            for name in [Self.voiceFile, Self.modelFile] {
                let packed = directory.appendingPathComponent(name + ".gz")
                try Self.gunzip(try Data(contentsOf: packed)).write(to: directory.appendingPathComponent(name), options: .atomic)
                try FileManager.default.removeItem(at: packed)
            }
        }.value
    }

    /// Strips the gzip wrapper; Foundation inflates the rest.
    static func gunzip(_ data: Data) throws -> Data {
        let bytes = [UInt8](data.prefix(4_096))
        guard bytes.count > 18, bytes[0] == 0x1F, bytes[1] == 0x8B, bytes[2] == 8 else { throw DownloadError.corrupted("The model") }
        var start = 10
        let flags = bytes[3]
        if flags & 4 != 0 { start += 2 + Int(bytes[10]) + Int(bytes[11]) << 8 }
        for flag in [UInt8(8), 16] where flags & flag != 0 {
            guard start < bytes.count, let end = bytes[start...].firstIndex(of: 0) else { throw DownloadError.corrupted("The model") }
            start = end + 1
        }
        if flags & 2 != 0 { start += 2 }
        guard start < data.count - 8 else { throw DownloadError.corrupted("The model") }
        return try (data.dropFirst(start).dropLast(8) as NSData).decompressed(using: .zlib) as Data
    }
}

/// Runs TinyASR's native library. It isn't thread safe, so every call goes
/// through one queue, which also keeps the work off the audio thread.
final class TinySpeechEngine: @unchecked Sendable {
    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    /// Words the model has settled on, plus the ones it may still change.
    struct Transcript {
        struct Word: Decodable {
            var text: String
            /// Written without a space before it, as in Chinese.
            var join: Bool?
        }
        private struct Event: Decodable {
            var type: String
            var words: [Word]?
            var open: [Word]?
            var tail: [Word]?
        }

        private var committed: [Word] = []
        private var pending: [Word] = []

        mutating func apply(_ json: String) {
            guard let events = try? JSONDecoder().decode([Event].self, from: Data(json.utf8)) else { return }
            for event in events {
                switch event.type {
                case "commit":
                    committed += event.words ?? []
                    pending = []
                case "replace":
                    committed = event.words ?? []
                    pending = []
                case "partial":
                    pending = (event.open ?? []) + (event.tail ?? [])
                default: break
                }
            }
        }

        var text: String { Self.join(committed + pending) }

        static func join(_ words: [Word]) -> String {
            words.reduce(into: "") { text, word in
                if !text.isEmpty, word.join != true { text += " " }
                text += word.text
            }
        }
    }

    private let queue = DispatchQueue(label: "com.oss.monet.tinyasr", qos: .userInitiated)
    private var models: OpaquePointer?
    private var session: OpaquePointer?
    private var transcript = Transcript()
    private var onText: (@Sendable (String) -> Void)?

    init(directory: URL) throws {
        var message = [CChar](repeating: 0, count: 512)
        models = tinyasr_load_file(directory.appendingPathComponent(TinyPack.modelFile).path,
                                   directory.appendingPathComponent(TinyPack.voiceFile).path, &message, message.count)
        guard let models else { throw Failure(message: Self.text(message)) }
        // Its steps wait for the slowest thread, so use the fast cores alone.
        var cores: Int32 = 0
        var size = MemoryLayout<Int32>.size
        sysctlbyname("hw.perflevel0.physicalcpu", &cores, &size, nil, 0)
        tinyasr_set_threads(models, UInt32(min(max(cores, 1), 4)))
    }

    deinit {
        tinyasr_session_free(session)
        tinyasr_free(models)
    }

    private static func text(_ message: [CChar]) -> String {
        let text = String(decoding: message.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)
        return text.isEmpty ? "TinyASR couldn’t start." : text
    }

    /// The pack takes exactly one language, so settle on one: the setting,
    /// then the Mac's languages, then the pack's own first.
    static func language(for requested: String?, among available: [String], system: [String] = Locale.preferredLanguages) -> String? {
        for wanted in [requested].compactMap({ $0 }) + system {
            let base = wanted.split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map { $0.lowercased() } ?? ""
            if let exact = available.first(where: { $0.lowercased() == wanted.lowercased() }) { return exact }
            if let match = available.first(where: { $0.lowercased() == base || $0.lowercased().hasPrefix(base + "-") }) { return match }
        }
        return available.first
    }

    private func code(for requested: String?) -> String? {
        let available = (0..<tinyasr_lang_count(models)).compactMap { tinyasr_lang(models, $0).map { String(cString: $0) } }
        return Self.language(for: requested, among: available)
    }

    func start(language: String?, onText: @escaping @Sendable (String) -> Void) throws {
        try queue.sync {
            tinyasr_session_free(session)
            transcript = Transcript()
            self.onText = onText
            var message = [CChar](repeating: 0, count: 512)
            session = tinyasr_session_new(models, code(for: language), nil, 0, 0, &message, message.count)
            if session == nil { throw Failure(message: Self.text(message)) }
        }
    }

    func append(_ samples: [Float]) {
        queue.async { [self] in
            guard let session, let events = tinyasr_session_push(session, samples, samples.count) else { return }
            let before = transcript.text
            transcript.apply(String(cString: events))
            let text = transcript.text
            if text != before { onText?(text) }
        }
    }

    func finish() async throws -> String {
        await withCheckedContinuation { continuation in
            queue.async { [self] in
                if let session, let events = tinyasr_session_finish(session) { transcript.apply(String(cString: events)) }
                endSession()
                continuation.resume(returning: transcript.text)
            }
        }
    }

    func cancel() { queue.async { [self] in endSession() } }

    private func endSession() {
        tinyasr_session_free(session)
        session = nil
        onText = nil
    }

    /// A finished recording, using the slower and more accurate pass.
    func transcribe(_ samples: [Float], language: String?) throws -> String {
        try queue.sync {
            var message = [CChar](repeating: 0, count: 512)
            guard let file = tinyasr_file_new(models, code(for: language), 0, &message, message.count) else { throw Failure(message: Self.text(message)) }
            defer { tinyasr_file_free(file) }
            var words: [Transcript.Word] = []
            func drain() {
                while let piece = tinyasr_file_next(file) {
                    words += (try? JSONDecoder().decode([Transcript.Word].self, from: Data(String(cString: piece).utf8))) ?? []
                }
            }
            for start in stride(from: 0, to: samples.count, by: 160_000) {
                let slice = Array(samples[start..<min(start + 160_000, samples.count)])
                tinyasr_file_push(file, slice, slice.count)
                drain()
            }
            tinyasr_file_finish(file)
            drain()
            return Transcript.join(words)
        }
    }
}
