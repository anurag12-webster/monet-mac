import Foundation
import MLX
import MLXAudioCore
import MLXAudioSTT

/// Carries the non-Sendable model into detached work; `STTEngine` runs one
/// transcription at a time.
private struct STTBox: @unchecked Sendable {
    let model: any STTGenerationModel
}

/// Runs whichever MLX speech model is selected. One model at a time, since two
/// of these can fill an 8 GB Mac.
@MainActor
final class STTEngine {
    static let shared = STTEngine()

    private var box: STTBox?
    private var family: SpeechFamily?
    private(set) var loadedRepository: String?
    private var last: Task<String, Never>?

    func prepare(_ entry: ModelEntry) async throws {
        guard let repository = entry.mlxRepository else { throw SpeechEngineError.notLoaded }
        if loadedRepository == repository, box != nil { return }
        unload()
        AppLogger.log("mlx speech: loading \(repository)")

        switch entry.backend {
        case .mlxParakeet:
            // Shared with Meet Mode, so the weights aren't held twice.
            box = STTBox(model: try await ParakeetEngine.shared.load(repository: repository))
            family = .parakeet
        case .mlxSpeech(_, let kind):
            box = try await ModelLoadGate.shared.run {
                try await Task.detached(priority: .userInitiated) {
                    STTBox(model: try await STT.loadModel(modelRepo: repository, modelType: kind.rawValue))
                }.value
            }
            family = kind
        default:
            throw SpeechEngineError.notLoaded
        }
        loadedRepository = repository
        AppLogger.log("mlx speech: ready \(repository)")
    }

    func unload() {
        if family == .parakeet, let loadedRepository { ParakeetEngine.shared.release(repository: loadedRepository) }
        box = nil
        family = nil
        loadedRepository = nil
        MLX.Memory.clearCache()
    }

    /// Transcribes 16 kHz mono samples. Calls queue behind each other.
    func transcribe(_ samples: [Float], language: String?) async throws -> String {
        guard let box else { throw SpeechEngineError.notLoaded }
        guard !samples.isEmpty else { return "" }
        let language = Self.languageValue(language, for: family)
        let previous = last
        let task = Task.detached(priority: .userInitiated) { () -> String in
            _ = await previous?.value
            let base = box.model.defaultGenerationParameters
            let parameters = STTGenerateParameters(
                maxTokens: base.maxTokens, temperature: base.temperature, topP: base.topP, topK: base.topK,
                verbose: false, language: language ?? base.language,
                chunkDuration: base.chunkDuration, minChunkDuration: base.minChunkDuration,
                repetitionPenalty: base.repetitionPenalty, repetitionContextSize: base.repetitionContextSize,
                kvBits: base.kvBits, kvGroupSize: base.kvGroupSize, quantizedKVStart: base.quantizedKVStart
            )
            return box.model.generate(audio: MLXArray(samples), generationParameters: parameters).text
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        last = task
        return await task.value
    }

    /// Most models take a code; Qwen was trained on language names.
    static func languageValue(_ code: String?, for family: SpeechFamily?) -> String? {
        guard let code else { return nil }
        let base = String(code.split(separator: "-").first ?? "")
        return family == .qwen3ASR ? Locale(identifier: "en").localizedString(forLanguageCode: base) : base
    }
}
