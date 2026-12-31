import Foundation
import MLX
import MLXNN

/// NVIDIA Nemotron 3 Diarization ("who spoke when") on MLX.
///
/// A Swift port of mlx-audio's `nemotron_diarization` model, which follows
/// NVIDIA NeMo's streaming Sortformer: log-mels are stacked 8x into a 31-layer
/// RoPE transformer, a sub-pixel conv upsamples back to 10 ms, and an
/// Arrival-Order Speaker Cache (AOSC) plus FIFO keeps speaker identities stable
/// across an unbounded live stream. Up to eight speakers, numbered by arrival.
///
/// Weights: https://huggingface.co/mlx-community/Nemotron-3-Diarization
struct NemotronDiarizationConfig: Decodable, Sendable {
    struct Encoder: Decodable, Sendable {
        var featIn: Int
        var dModel: Int
        var nLayers: Int
        var nHeads: Int
        var subsamplingFactor: Int
        var ffExpansion: Float
        var qkvBias: Bool
        var preBlockNorm: Bool
        var ropeBase: Float
        var rotaryFraction: Float
    }

    struct Modules: Decodable, Sendable {
        var numSpeakers: Int
        var fcDModel: Int
        var tfDModel: Int
        var chunkLen: Int
        var fifoLen: Int
        var spkcacheLen: Int
        var spkcacheUpdatePeriod: Int
        var chunkRightContext: Int
        var spkcacheSilFramesPerSpk: Int
        var predScoreThreshold: Float
        var maxIndex: Int
        var scoresBoostLatest: Float
        var strongBoostRate: Float
        var weakBoostRate: Float
        var minPosScoresRate: Float
    }

    struct Processor: Decodable, Sendable {
        var featureSize: Int
        var samplingRate: Int
        var hopLength: Int
        var nFft: Int
        var winLength: Int
        var preemphasis: Float
        var padTo: Int
    }

    var numSpeakers: Int
    var encoderConfig: Encoder
    var modulesConfig: Modules
    var processorConfig: Processor
}

/// NVIDIA's latency presets. Latency is the input buffer only (chunk plus
/// right context), excluding compute.
enum DiarizationLatency: Sendable {
    /// 30.4 s windows: best accuracy, for whole recordings.
    case offline
    /// 1.04 s: the model card's default streaming setting.
    case low
    /// 0.64 s.
    case veryLow

    fileprivate var parameters: (chunk: Int, right: Int, fifo: Int, period: Int) {
        switch self {
        case .offline: return (340, 40, 40, 300)
        case .low: return (9, 4, 264, 222)
        case .veryLow: return (6, 2, 264, 222)
        }
    }
}

// MARK: - Encoder

private final class DiarAttention: Module {
    let nHeads: Int
    let headDim: Int

    @ModuleInfo(key: "w_qkv") var wQKV: Linear
    @ModuleInfo(key: "out_proj") var outProj: Linear
    let rope: RoPE

    init(_ config: NemotronDiarizationConfig.Encoder) {
        nHeads = config.nHeads
        headDim = config.dModel / config.nHeads
        _wQKV.wrappedValue = Linear(config.dModel, 3 * config.dModel, bias: config.qkvBias)
        _outProj.wrappedValue = Linear(config.dModel, config.dModel)
        rope = RoPE(
            dimensions: Int(Float(headDim) * config.rotaryFraction),
            traditional: false,
            base: config.ropeBase
        )
    }

    func callAsFunction(_ x: MLXArray, mask: MLXArray?) -> MLXArray {
        let (b, t, d) = (x.dim(0), x.dim(1), x.dim(2))
        // (b, t, 3, h, hd) -> (3, b, h, t, hd)
        let qkv = wQKV(x).reshaped(b, t, 3, nHeads, headDim).transposed(2, 0, 3, 1, 4)
        let q = rope(qkv[0])
        let k = rope(qkv[1])
        let out = scaledDotProductAttention(
            queries: q, keys: k, values: qkv[2],
            scale: 1 / Float(headDim).squareRoot(),
            mask: mask
        )
        return outProj(out.transposed(0, 2, 1, 3).reshaped(b, t, d))
    }
}

private final class DiarFeedForward: Module {
    @ModuleInfo var linear1: Linear
    @ModuleInfo var linear2: Linear

    init(_ config: NemotronDiarizationConfig.Encoder) {
        let hidden = Int(Float(config.dModel) * config.ffExpansion)
        _linear1.wrappedValue = Linear(config.dModel, hidden)
        _linear2.wrappedValue = Linear(hidden, config.dModel)
    }

    func callAsFunction(_ x: MLXArray) -> MLXArray {
        linear2(gelu(linear1(x)))
    }
}

private final class DiarBlock: Module {
    @ModuleInfo var norm1: LayerNorm
    @ModuleInfo var attn: DiarAttention
    @ModuleInfo var norm2: LayerNorm
    @ModuleInfo var ffn: DiarFeedForward

    init(_ config: NemotronDiarizationConfig.Encoder) {
        _norm1.wrappedValue = LayerNorm(dimensions: config.dModel)
        _attn.wrappedValue = DiarAttention(config)
        _norm2.wrappedValue = LayerNorm(dimensions: config.dModel)
        _ffn.wrappedValue = DiarFeedForward(config)
    }

    func callAsFunction(_ x: MLXArray, mask: MLXArray?) -> MLXArray {
        let h = x + attn(norm1(x), mask: mask)
        return h + ffn(norm2(h))
    }
}

/// Stacks `factor` consecutive 10 ms mel frames into one 80 ms encoder frame.
private final class FeatureStacking: Module {
    let factor: Int
    @ModuleInfo var proj: Linear

    init(_ config: NemotronDiarizationConfig.Encoder) {
        factor = config.subsamplingFactor
        _proj.wrappedValue = Linear(config.featIn * factor, config.dModel, bias: false)
    }

    /// `(1, mels, frames)` -> `(1, ceil(frames / factor), dModel)`.
    func callAsFunction(_ features: MLXArray) -> MLXArray {
        var x = features.transposed(0, 2, 1)
        let (b, t, c) = (x.dim(0), x.dim(1), x.dim(2))
        let pad = (factor - t % factor) % factor
        if pad > 0 {
            x = concatenated([x, MLXArray.zeros([b, pad, c], dtype: x.dtype)], axis: 1)
        }
        return proj(x.reshaped(b, -1, c * factor))
    }
}

private final class DiarEncoder: Module {
    @ModuleInfo(key: "pre_encode") var preEncode: FeatureStacking
    @ModuleInfo(key: "embed_norm") var embedNorm: LayerNorm
    @ModuleInfo var layers: [DiarBlock]
    @ModuleInfo(key: "final_norm") var finalNorm: LayerNorm

    init(_ config: NemotronDiarizationConfig.Encoder) {
        _preEncode.wrappedValue = FeatureStacking(config)
        _embedNorm.wrappedValue = LayerNorm(dimensions: config.dModel)
        _layers.wrappedValue = (0..<config.nLayers).map { _ in DiarBlock(config) }
        _finalNorm.wrappedValue = LayerNorm(dimensions: config.dModel)
    }

    /// Only the first `validLength` frames are attended to.
    func callAsFunction(_ x: MLXArray, validLength: Int) -> MLXArray {
        var mask: MLXArray?
        if validLength < x.dim(1) {
            let valid = MLXArray(0..<Int32(x.dim(1))) .< Int32(validLength)
            mask = valid.reshaped(1, 1, 1, -1)
        }
        var h = embedNorm(x)
        for layer in layers {
            h = layer(h, mask: mask)
        }
        return finalNorm(h)
    }
}

private final class SpeakerModules: Module {
    @ModuleInfo(key: "encoder_proj") var encoderProj: Linear
    @ModuleInfo(key: "first_hidden_to_hidden") var firstHiddenToHidden: Linear
    @ModuleInfo(key: "single_hidden_to_spks") var singleHiddenToSpks: Linear
    /// Present in the checkpoint, unused at inference.
    @ModuleInfo(key: "hidden_to_spks") var hiddenToSpks: Linear
    @ModuleInfo(key: "subpixel_upsample") var subpixelUpsample: Conv1d
    @ParameterInfo(key: "learnable_sil_emb") var learnableSilEmb: MLXArray

    init(_ config: NemotronDiarizationConfig.Modules, subsampling: Int) {
        _encoderProj.wrappedValue = Linear(config.fcDModel, config.tfDModel)
        _firstHiddenToHidden.wrappedValue = Linear(config.tfDModel, config.tfDModel)
        _singleHiddenToSpks.wrappedValue = Linear(config.tfDModel, config.numSpeakers)
        _hiddenToSpks.wrappedValue = Linear(2 * config.tfDModel, config.numSpeakers)
        _subpixelUpsample.wrappedValue = Conv1d(
            inputChannels: config.tfDModel,
            outputChannels: config.tfDModel * subsampling,
            kernelSize: 3,
            padding: 1
        )
        _learnableSilEmb.wrappedValue = MLXArray.zeros([config.fcDModel])
    }

    /// `(1, T, fcDModel)` -> per-speaker probabilities `(1, T * subsampling, speakers)`.
    func callAsFunction(_ x: MLXArray) -> MLXArray {
        var h = encoderProj(x)
        let (b, hidden) = (h.dim(0), h.dim(2))
        h = subpixelUpsample(h).reshaped(b, -1, hidden)
        h = relu(firstHiddenToHidden(relu(h)))
        return sigmoid(singleHiddenToSpks(h))
    }
}

// MARK: - Model

final class NemotronDiarizer: Module {
    /// Streaming state: AOSC speaker cache and FIFO at 80 ms, plus enough raw
    /// PCM to compute exact STFT frames across chunk boundaries.
    final class Stream {
        fileprivate var spkcache: MLXArray
        fileprivate var spkcachePreds: MLXArray
        fileprivate var fifo: MLXArray
        fileprivate var fifoPreds: MLXArray
        fileprivate var spkcacheCompressed = false
        /// Native 10 ms frames already emitted.
        private(set) var framesProcessed = 0
        fileprivate var samplesReceived = 0
        fileprivate var sampleOffset = 0
        fileprivate var audioBuffer = MLXArray.zeros([0])
        fileprivate var finished = false
        fileprivate let latency: (chunk: Int, right: Int, fifo: Int, period: Int)

        fileprivate init(dModel: Int, speakers: Int, dtype: DType, latency: DiarizationLatency) {
            spkcache = MLXArray.zeros([1, 0, dModel], dtype: dtype)
            spkcachePreds = MLXArray.zeros([1, 0, speakers])
            fifo = MLXArray.zeros([1, 0, dModel], dtype: dtype)
            fifoPreds = MLXArray.zeros([1, 0, speakers])
            self.latency = latency.parameters
        }

        fileprivate func advance(by frames: Int) {
            framesProcessed += frames
        }
    }

    let config: NemotronDiarizationConfig

    @ModuleInfo private var encoder: DiarEncoder
    @ModuleInfo(key: "sortformer_modules") private var sortformerModules: SpeakerModules

    /// Checkpoint buffers for the log-mel front end.
    private var melWindow = MLXArray.zeros([0])
    private var melFilters = MLXArray.zeros([0])

    var numSpeakers: Int { config.numSpeakers }
    var sampleRate: Int { config.processorConfig.samplingRate }

    private var dtype: DType { encoder.preEncode.proj.weight.dtype }

    private init(config: NemotronDiarizationConfig) {
        self.config = config
        _encoder.wrappedValue = DiarEncoder(config.encoderConfig)
        _sortformerModules.wrappedValue = SpeakerModules(
            config.modulesConfig,
            subsampling: config.encoderConfig.subsamplingFactor
        )
    }

    static func load(directory: URL) throws -> NemotronDiarizer {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let config = try decoder.decode(
            NemotronDiarizationConfig.self,
            from: Data(contentsOf: directory.appendingPathComponent("config.json"))
        )
        let model = NemotronDiarizer(config: config)

        var weights: [String: MLXArray] = [:]
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        for file in files where file.pathExtension == "safetensors" {
            weights.merge(try loadArrays(url: file)) { _, new in new }
        }
        guard let window = weights.removeValue(forKey: "preprocessor.window"),
              let filters = weights.removeValue(forKey: "preprocessor.fb") else {
            throw NSError(
                domain: "com.oss.monet.diarizer",
                code: -1,
                userInfo: [NSLocalizedDescriptionKey: "Diarization checkpoint is missing its mel filterbank."]
            )
        }
        // The activity head is a training-time auxiliary.
        weights = weights.filter { !$0.key.contains("activity_head") }

        try model.update(parameters: ModuleParameters.unflattened(weights), verify: .noUnusedKeys)
        model.melWindow = window.asType(.float32)
        model.melFilters = filters[0].asType(.float32)
        eval(model.parameters(), model.melWindow, model.melFilters)
        return model
    }

    func makeStream(latency: DiarizationLatency) -> Stream {
        Stream(
            dModel: config.encoderConfig.dModel,
            speakers: numSpeakers,
            dtype: dtype,
            latency: latency
        )
    }

    // MARK: Front end

    /// NeMo log-mels for global frames `start ..< start + count`, computed from
    /// a retained suffix of the stream that begins at `sampleOffset`.
    private func melFeatures(
        audio: MLXArray, start: Int, count: Int, sampleOffset: Int, totalSamples: Int
    ) -> MLXArray {
        let proc = config.processorConfig
        let validFrames = totalSamples / proc.hopLength
        guard count > 0, audio.dim(0) > 0 else {
            return MLXArray.zeros([1, proc.featureSize, 0])
        }
        let frameIDs = MLXArray(Int32(start)..<Int32(start + count))
        let positions = frameIDs.reshaped(-1, 1) * Int32(proc.hopLength)
            + MLXArray(Int32(0)..<Int32(proc.nFft)).reshaped(1, -1)
            - Int32(proc.nFft / 2)
        let inRange = (positions .>= Int32(0)) .&& (positions .< Int32(totalSamples))

        // Pre-emphasis uses the sample before each window position too.
        func gather(_ indices: MLXArray) -> MLXArray {
            let local = clip(indices - Int32(sampleOffset), min: 0, max: max(0, audio.dim(0) - 1))
            let values = take(audio, local)
            let valid = (indices .>= Int32(0)) .&& (indices .< Int32(totalSamples))
            return MLX.where(valid, values, MLXArray(Float(0)))
        }

        var frames = gather(positions) - proc.preemphasis * gather(positions - Int32(1))
        frames = MLX.where(inRange, frames, MLXArray(Float(0)))

        let pad = proc.nFft - proc.winLength
        let window = concatenated([
            MLXArray.zeros([pad / 2]),
            melWindow,
            MLXArray.zeros([pad - pad / 2])
        ])
        let power = square(abs(rfft(frames * window, axis: -1)))
        var features = log(matmul(power, melFilters.transposed()) + Float(pow(2.0, -24.0)))
        features = MLX.where(frameIDs.reshaped(-1, 1) .< Int32(validFrames), features, MLXArray(Float(0)))
        return features.transposed().expandedDimensions(axis: 0)
    }

    // MARK: Streaming

    /// One window through the encoder. Context predictions never enter the FIFO.
    private func step(
        features: MLXArray, stream: Stream, centralFrames: Int, featureLength: Int
    ) -> MLXArray {
        let cfg = config.modulesConfig
        let factor = config.encoderConfig.subsamplingFactor
        let chunk = encoder.preEncode(features.asType(dtype))
        let chunkLength = (featureLength + factor - 1) / factor

        let cacheLen = stream.spkcache.dim(1)
        let fifoLen = stream.fifo.dim(1)
        let start = cacheLen + fifoLen
        let combined = concatenated([stream.spkcache, stream.fifo, chunk], axis: 1)
        let validLength = chunkLength + start

        var high = sortformerModules(encoder(combined, validLength: validLength))
        if validLength * factor < high.dim(1) {
            let valid = MLXArray(0..<Int32(high.dim(1))) .< Int32(validLength * factor)
            high = high * valid.reshaped(1, -1, 1).asType(high.dtype)
        }
        // Cache scoring runs at encoder resolution on mean probabilities.
        let low = high.asType(.float32)
            .reshaped(1, -1, factor, numSpeakers)
            .mean(axis: 2)

        let n = (centralFrames + factor - 1) / factor
        let result = high[0, (start * factor)..<(start * factor + centralFrames)].asType(.float32)

        stream.fifo = concatenated([stream.fifo, chunk[0..., ..<n]], axis: 1)
        stream.fifoPreds = concatenated([low[0..., cacheLen..<start], low[0..., start..<(start + n)]], axis: 1)

        let fifoCapacity = stream.latency.fifo
        if stream.fifo.dim(1) > fifoCapacity {
            let current = stream.fifo.dim(1)
            let pop = min(current, max(stream.latency.period, current - fifoCapacity))
            stream.spkcache = concatenated([stream.spkcache, stream.fifo[0..., ..<pop]], axis: 1)
            let previous = stream.spkcacheCompressed ? stream.spkcachePreds : low[0..., ..<cacheLen]
            stream.spkcachePreds = concatenated([previous, stream.fifoPreds[0..., ..<pop]], axis: 1)
            stream.fifo = stream.fifo[0..., pop...]
            stream.fifoPreds = stream.fifoPreds[0..., pop...]
            if stream.spkcache.dim(1) > cfg.spkcacheLen {
                (stream.spkcache, stream.spkcachePreds) = AOSC.compress(
                    embs: stream.spkcache,
                    preds: stream.spkcachePreds,
                    meanSilEmb: sortformerModules.learnableSilEmb.expandedDimensions(axis: 0),
                    config: cfg
                )
                stream.spkcacheCompressed = true
            }
        }
        stream.advance(by: centralFrames)
        eval(result, stream.spkcache, stream.spkcachePreds, stream.fifo, stream.fifoPreds)
        return result
    }

    /// Feeds 16 kHz mono PCM of any length. Returns the newly decided frames as
    /// row-major `[frame][speaker]` probabilities, starting at the stream's
    /// previous `framesProcessed`. Pass `final: true` once to flush lookahead.
    func feed(_ samples: [Float], stream: Stream, final: Bool = false) -> [Float] {
        guard !stream.finished else { return [] }
        let proc = config.processorConfig
        let factor = config.encoderConfig.subsamplingFactor

        if !samples.isEmpty {
            stream.audioBuffer = concatenated([stream.audioBuffer, MLXArray(samples)])
            stream.samplesReceived += samples.count
        }

        let central = stream.latency.chunk * factor
        let right = stream.latency.right * factor
        var outputs: [MLXArray] = []

        while true {
            let available = stream.samplesReceived / proc.hopLength - stream.framesProcessed
            let needed = (stream.framesProcessed + central + right - 1) * proc.hopLength + proc.nFft / 2
            if available <= 0 || (!final && stream.samplesReceived < needed) { break }

            let n = min(central, available)
            let windowFrames: Int
            if final {
                // NeMo masks the extra centred STFT frame, then pads to pad_to.
                var totalFrames = stream.samplesReceived / proc.hopLength + 1
                if proc.padTo > 0 {
                    totalFrames += (proc.padTo - totalFrames % proc.padTo) % proc.padTo
                }
                windowFrames = min(central + right, totalFrames - stream.framesProcessed)
            } else {
                windowFrames = central + right
            }

            let features = melFeatures(
                audio: stream.audioBuffer,
                start: stream.framesProcessed,
                count: windowFrames,
                sampleOffset: stream.sampleOffset,
                totalSamples: stream.samplesReceived
            )
            outputs.append(step(
                features: features,
                stream: stream,
                centralFrames: n,
                featureLength: min(windowFrames, available)
            ))

            let keepFrom = max(0, stream.framesProcessed * proc.hopLength - proc.nFft / 2 - 1)
            stream.audioBuffer = stream.audioBuffer[(keepFrom - stream.sampleOffset)...]
            stream.sampleOffset = keepFrom
            eval(stream.audioBuffer)
        }

        if final {
            stream.finished = true
            stream.audioBuffer = MLXArray.zeros([0])
        }
        guard !outputs.isEmpty else { return [] }
        return concatenated(outputs, axis: 0).reshaped(-1).asArray(Float.self)
    }
}

// MARK: - AOSC

/// Arrival-Order Speaker Cache compression: when the cache overflows, keep the
/// frames that best represent each speaker (and some silence). Mirrors NeMo and
/// mlx-audio-swift's Sortformer, whose helpers are private to that package.
private enum AOSC {
    static func compress(
        embs: MLXArray, preds: MLXArray, meanSilEmb: MLXArray,
        config: NemotronDiarizationConfig.Modules
    ) -> (MLXArray, MLXArray) {
        let nSpk = config.numSpeakers
        let spkcacheLen = config.spkcacheLen
        let silPerSpk = config.spkcacheSilFramesPerSpk
        let perSpk = spkcacheLen / nSpk - silPerSpk
        let strongBoost = Int(floor(Float(perSpk) * config.strongBoostRate))
        let weakBoost = Int(floor(Float(perSpk) * config.weakBoostRate))
        let minPos = Int(floor(Float(perSpk) * config.minPosScoresRate))

        var scores = logPredScores(preds, threshold: config.predScoreThreshold)
        scores = disableLowScores(preds: preds, scores: scores, minPosScoresPerSpk: minPos)

        if config.scoresBoostLatest > 0 && scores.dim(1) > spkcacheLen {
            let boost = concatenated([
                MLXArray.zeros([scores.dim(0), spkcacheLen, nSpk]),
                MLXArray.full(
                    [scores.dim(0), scores.dim(1) - spkcacheLen, nSpk],
                    values: MLXArray(config.scoresBoostLatest)
                )
            ], axis: 1)
            scores = scores + boost
        }

        scores = boostTopk(scores, count: strongBoost, scale: 2.0)
        scores = boostTopk(scores, count: weakBoost, scale: 1.0)

        if silPerSpk > 0 {
            let pad = MLXArray.full([scores.dim(0), silPerSpk, nSpk], values: MLXArray(Float.infinity))
            scores = concatenated([scores, pad], axis: 1)
        }

        let (indices, disabled) = topkIndices(
            scores, spkcacheLen: spkcacheLen, silFrames: silPerSpk, maxIndex: config.maxIndex
        )
        let result = gather(
            embs: embs, preds: preds, indices: indices, disabled: disabled,
            meanSilEmb: meanSilEmb, spkcacheLen: spkcacheLen
        )
        eval(result.0, result.1)
        return result
    }

    private static func logPredScores(_ preds: MLXArray, threshold: Float) -> MLXArray {
        let logProbs = log(clip(preds, min: threshold))
        let log1Probs = log(clip(1.0 - preds, min: threshold))
        let log1Sum = broadcast(log1Probs.sum(axis: 2, keepDims: true), to: preds.shape)
        return logProbs - log1Probs + log1Sum - Float(log(0.5))
    }

    private static func disableLowScores(
        preds: MLXArray, scores: MLXArray, minPosScoresPerSpk: Int
    ) -> MLXArray {
        let negInf = MLXArray(-Float.infinity)
        let isSpeech = preds .> 0.5
        var result = MLX.where(isSpeech, scores, negInf)
        let isPos = result .> 0
        let posCount = isPos.asType(.float32).sum(axis: 1, keepDims: true)
        let hasEnough = posCount .>= Float(minPosScoresPerSpk)
        result = MLX.where((.!isPos) .&& isSpeech .&& hasEnough, negInf, result)
        return result
    }

    private static func boostTopk(_ scores: MLXArray, count: Int, scale: Float) -> MLXArray {
        guard count > 0 else { return scores }
        let nFrames = scores.dim(1)
        let k = min(count, nFrames)
        let boost = -scale * Float(log(0.5))
        var columns: [MLXArray] = []
        for spk in 0..<scores.dim(2) {
            let flat = scores[0..., 0..., spk]
            let top = argPartition(-flat, kth: k - 1, axis: 1)[0..., ..<k]
            let isFinite = flat .> -Float.infinity
            let rows = broadcast(MLXArray(0..<Int32(scores.dim(0))).reshaped(-1, 1), to: top.shape)
            let mask = MLXArray.zeros(like: flat).at[rows, top].add(MLXArray.ones(like: top).asType(.float32))
            columns.append(flat + mask * boost * isFinite.asType(.float32))
        }
        return stacked(columns, axis: -1)
    }

    private static func topkIndices(
        _ scores: MLXArray, spkcacheLen: Int, silFrames: Int, maxIndex: Int
    ) -> (MLXArray, MLXArray) {
        let (batch, nFrames) = (scores.dim(0), scores.dim(1))
        let nFramesNoSil = nFrames - silFrames
        let flat = scores.transposed(0, 2, 1).reshaped(batch, -1)
        let k = min(spkcacheLen, flat.dim(1))
        var top = argPartition(-flat, kth: k - 1, axis: 1)[0..., ..<k]
        let values = takeAlong(flat, top, axis: 1)
        top = MLX.where(values .> -Float.infinity, top, MLXArray(Int32(maxIndex)))
        var sortedTop = sorted(top, axis: 1)
        var disabled = sortedTop .== Int32(maxIndex)
        sortedTop = sortedTop % Int32(nFrames)
        disabled = disabled .|| (sortedTop .>= Int32(nFramesNoSil))
        sortedTop = MLX.where(disabled, MLXArray(Int32(0)), sortedTop)
        return (sortedTop, disabled)
    }

    private static func gather(
        embs: MLXArray, preds: MLXArray, indices: MLXArray, disabled: MLXArray,
        meanSilEmb: MLXArray, spkcacheLen: Int
    ) -> (MLXArray, MLXArray) {
        let embDim = embs.dim(2)
        let nSpk = preds.dim(2)
        let rows = indices.dim(0)
        let mask = disabled.expandedDimensions(axis: -1)

        var gatheredEmbs = takeAlong(
            embs, broadcast(indices.expandedDimensions(axis: -1), to: [rows, indices.dim(1), embDim]), axis: 1
        )
        let silence = broadcast(meanSilEmb.expandedDimensions(axis: 1), to: [rows, spkcacheLen, embDim])
        gatheredEmbs = MLX.where(mask, silence, gatheredEmbs)

        var gatheredPreds = takeAlong(
            preds, broadcast(indices.expandedDimensions(axis: -1), to: [rows, indices.dim(1), nSpk]), axis: 1
        )
        gatheredPreds = MLX.where(mask, MLXArray(Float(0)), gatheredPreds)
        return (gatheredEmbs, gatheredPreds)
    }
}
