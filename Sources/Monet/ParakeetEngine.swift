import Foundation
import HuggingFace
import MLXAudioCore
import MLXAudioSTT

/// Carries the non-Sendable MLX model into detached work. Access is serialised
/// by the caller (one chunk at a time).
private struct ParakeetBox: @unchecked Sendable {
    let model: ParakeetModel
}

/// NVIDIA Parakeet (TDT) running on MLX.
///
/// Parakeet is an English ASR model with no diarization, but it is far faster
/// than real time. Loaded here so dictation and Meet Mode share the weights.
@MainActor
final class ParakeetEngine {
    static let shared = ParakeetEngine()

    /// Every Parakeet loaded this run, so dictation and Meet Mode can use
    /// different checkpoints without reloading each other's.
    private var loaded: [String: ParakeetModel] = [:]

    /// Downloads and loads a checkpoint without making it the dictation model.
    func load(
        repository: String,
        onProgress: (@MainActor @Sendable (Double) -> Void)? = nil
    ) async throws -> ParakeetModel {
        if let cached = loaded[repository] { return cached }
        AppLogger.log("parakeet: loading \(repository)")

        // fromPretrained downloads through the same cache the catalogue reads,
        // so resolve first to report progress, then load from disk.
        guard let repoID = Repo.ID(rawValue: repository) else {
            throw NSError(
                domain: "com.oss.monet.parakeet",
                code: -1,
                userInfo: [NSLocalizedDescriptionKey: "\(repository) is not a valid Hugging Face repo id."]
            )
        }
        _ = try await ModelUtils.resolveOrDownloadModel(
            client: HubClient(cache: .default),
            cache: .default,
            repoID: repoID,
            requiredExtension: "safetensors",
            progressHandler: { progress in
                onProgress?(progress.fractionCompleted)
            }
        )

        // A newer load may have finished while this one waited.
        if let cached = loaded[repository] { return cached }
        let box = try await ModelLoadGate.shared.run {
            try await Task.detached(priority: .userInitiated) {
                ParakeetBox(model: try await ParakeetModel.fromPretrained(repository))
            }.value
        }
        loaded[repository] = box.model
        AppLogger.log("parakeet: model ready")
        return box.model
    }

    /// Drops a checkpoint unless Meet Mode still holds it.
    func release(repository: String) {
        loaded[repository] = nil
    }
}
