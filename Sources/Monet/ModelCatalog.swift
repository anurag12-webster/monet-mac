import Foundation
import MoonshineVoice

/// How a model actually runs.
enum ModelBackend: Sendable, Equatable {
    /// Moonshine's C++ runtime, streaming, drives live dictation.
    case moonshine(ModelArch)
    /// NVIDIA Nemotron 3 Diarization on MLX, paired with Parakeet for words.
    case mlxNemotronDiarization(repository: String)
    /// NVIDIA Parakeet on MLX, via mlx-audio-swift's STT models.
    case mlxParakeet(repository: String)
    /// Any other speech model from the Hugging Face catalogue, on MLX.
    case mlxSpeech(repository: String, family: SpeechFamily)
    /// Telegram's TinyASR, streaming on the CPU.
    case tiny(TinyPack)
    /// The system's own SpeechAnalyzer, macOS 26 and later.
    case appleSpeech
}

/// What a model is good for. A model can serve more than one role.
enum ModelRole: String, Sendable, CaseIterable, Identifiable {
    /// Types into the focused app as you speak.
    case dictation
    /// Records a meeting, then transcribes it with speaker labels.
    case meeting

    var id: String { rawValue }

    var title: String {
        switch self {
        case .dictation: return "Dictation"
        case .meeting: return "Meet Mode"
        }
    }

    var caption: String {
        switch self {
        case .dictation: return "Streams words into whatever app is focused."
        case .meeting: return "Transcribes the room live and labels who said what."
        }
    }
}

struct ModelEntry: Identifiable, Sendable, Equatable {
    let id: String
    let name: String
    let vendor: String
    let summary: String
    let backend: ModelBackend
    let roles: [ModelRole]
    let license: String
    let pageURL: URL
    /// Download size when it is known up front; nil means "reported while fetching".
    let approximateBytes: Int64?
    /// Real-time streaming vs. transcribe-after-the-fact.
    let isStreaming: Bool
    let diarizes: Bool

    var mlxRepository: String? {
        switch backend {
        case .mlxNemotronDiarization(let repository), .mlxParakeet(let repository), .mlxSpeech(let repository, _): return repository
        case .moonshine, .appleSpeech, .tiny: return nil
        }
    }
}

/// The models Monet knows by heart. Everything else comes live from
/// Hugging Face through `HubCatalog`.
@MainActor
enum ModelCatalog {
    static let all: [ModelEntry] = appleSpeech + TinyPack.all.map(\.entry) + [
        moonshine(
            id: "moonshine-medium-streaming",
            name: "Moonshine Streaming Medium",
            arch: .mediumStreaming,
            summary: "The default. Best accuracy of the streaming set, still real time on Apple silicon.",
            bytes: nil
        ),
        moonshine(
            id: "moonshine-small-streaming",
            name: "Moonshine Streaming Small",
            arch: .smallStreaming,
            summary: "Lighter than medium with most of the accuracy. A good middle setting.",
            bytes: nil
        ),
        moonshine(
            id: "moonshine-base-streaming",
            name: "Moonshine Streaming Base",
            arch: .baseStreaming,
            summary: "Fast and small. Handles clear speech well, struggles with noise.",
            bytes: nil
        ),
        moonshine(
            id: "moonshine-tiny-streaming",
            name: "Moonshine Streaming Tiny",
            arch: .tinyStreaming,
            summary: "The lightest streaming model. Lowest latency, lowest accuracy.",
            bytes: nil
        ),
        ModelEntry(
            id: "parakeet-tdt-0.6b-v2",
            name: "NVIDIA Parakeet TDT 0.6B v2",
            vendor: "NVIDIA",
            summary: "English ASR that runs many times faster than real time with punctuation and timestamps. No speaker labels. Dictation commits in short chunks rather than word by word.",
            backend: .mlxParakeet(repository: "mlx-community/parakeet-tdt-0.6b-v2"),
            roles: [.dictation, .meeting],
            license: "CC-BY-4.0",
            pageURL: URL(string: "https://huggingface.co/nvidia/parakeet-tdt-0.6b-v2")!,
            approximateBytes: 2_471_559_904,
            isStreaming: false,
            diarizes: false
        ),
        ModelEntry(
            id: "parakeet-tdt-0.6b-v3",
            name: "NVIDIA Parakeet TDT 0.6B v3",
            vendor: "NVIDIA",
            summary: "The multilingual sibling of v2: 25 European languages with automatic language detection, same speed and timestamps. No speaker labels.",
            backend: .mlxParakeet(repository: "mlx-community/parakeet-tdt-0.6b-v3"),
            roles: [.dictation, .meeting],
            license: "CC-BY-4.0",
            pageURL: URL(string: "https://huggingface.co/nvidia/parakeet-tdt-0.6b-v3")!,
            approximateBytes: 2_484_000_000,
            isStreaming: false,
            diarizes: false
        ),
        ModelEntry(
            id: "nemotron-3-diarization",
            name: "NVIDIA Nemotron 3 Diarization",
            vendor: "NVIDIA",
            summary: "The default for Meet Mode. Streams \"who spoke when\" for up to eight speakers about a second behind live, and Parakeet TDT v2 writes each speaker's turn as it ends.",
            backend: .mlxNemotronDiarization(repository: "mlx-community/Nemotron-3-Diarization"),
            roles: [.meeting],
            license: "OpenMDW-1.1",
            pageURL: URL(string: "https://huggingface.co/nvidia/Nemotron-3-Diarization")!,
            approximateBytes: 198_632_220,
            isStreaming: true,
            diarizes: true
        )
    ]

    static let hubPrefix = "hf:"

    static func entry(id: String) -> ModelEntry? {
        if let known = all.first(where: { $0.id == id }) { return known }
        guard id.hasPrefix(hubPrefix) else { return nil }
        return HubCatalog.shared.model(repo: String(id.dropFirst(hubPrefix.count))).flatMap(entry(for:))
    }

    /// The runnable entry for a Hub model, or nil when there's no runtime for it.
    static func entry(for model: HubModel) -> ModelEntry? {
        if let known = all.first(where: { $0.mlxRepository == model.id }) { return known }
        guard model.isRunnable, let family = model.family else { return nil }
        return ModelEntry(
            id: hubPrefix + model.id,
            name: model.displayName,
            vendor: model.author,
            summary: model.summary,
            backend: family == .parakeet ? .mlxParakeet(repository: model.id) : .mlxSpeech(repository: model.id, family: family),
            roles: [.dictation],
            license: model.license ?? "Not stated",
            pageURL: model.pageURL,
            approximateBytes: model.bytes,
            isStreaming: false,
            diarizes: false
        )
    }

    private static let appleSpeech: [ModelEntry] = {
        guard #available(macOS 26.0, *), AppleSpeechEngine.isSupported else { return [] }
        return [ModelEntry(
            id: "apple-speech",
            name: "Apple Speech",
            vendor: "Apple",
            summary: "Built into macOS. Types as you speak and uses your vocabulary; macOS fetches the language itself.",
            backend: .appleSpeech,
            roles: [.dictation],
            license: "Part of macOS",
            pageURL: URL(string: "https://developer.apple.com/documentation/speech/speechanalyzer")!,
            approximateBytes: nil,
            isStreaming: true,
            diarizes: false
        )]
    }()

    /// The short list: small, current models that run well on a laptop.
    static let picks: [String] = [
        "apple-speech", "tinyasr-en-ru-uk", "tinyasr-hi-mr-ur",
        "moonshine-tiny-streaming", "moonshine-small-streaming", "moonshine-medium-streaming", "parakeet-tdt-0.6b-v2"
    ]

    /// The rest of the short list, whose details come live from Hugging Face.
    static let hubPicks: [String] = [
        "mlx-community/whisper-large-v3-turbo-asr-8bit", "mlx-community/Qwen3-ASR-0.6B-8bit",
        "selcukkubur/parakeet-ultra-mlx", "mlx-community/Qwen3-ASR-1.7B-8bit"
    ]

    /// Average word error rate for English on the Open ASR Leaderboard,
    /// 31 December 2026, for the original model behind each entry.
    static func errorRate(of id: String) -> Double? {
        switch id {
        case "tinyasr-en-ru-uk": 15.07
        case "parakeet-tdt-0.6b-v2": 6.93
        case "parakeet-tdt-0.6b-v3": 7.04
        case "hf:mlx-community/whisper-large-v3-turbo-asr-8bit": 8.75
        case "hf:mlx-community/Qwen3-ASR-0.6B-8bit": 7.07
        case "hf:mlx-community/Qwen3-ASR-1.7B-8bit": 6.15
        case "hf:selcukkubur/parakeet-ultra-mlx": 6.56
        default: nil
        }
    }

    static func entries(for role: ModelRole) -> [ModelEntry] {
        all.filter { $0.roles.contains(role) }
    }

    static let defaultDictationModelID = "moonshine-medium-streaming"
    static let defaultMeetingModelID = "nemotron-3-diarization"
    /// Writes the words for diarized meetings.
    static let meetingTranscriptionModelID = "parakeet-tdt-0.6b-v2"

    private static func moonshine(
        id: String,
        name: String,
        arch: ModelArch,
        summary: String,
        bytes: Int64?
    ) -> ModelEntry {
        ModelEntry(
            id: id,
            name: name,
            vendor: "Moonshine AI",
            summary: summary,
            backend: .moonshine(arch),
            roles: [.dictation],
            license: "MIT",
            pageURL: URL(string: "https://huggingface.co/UsefulSensors")!,
            approximateBytes: bytes,
            isStreaming: true,
            diarizes: false
        )
    }
}
