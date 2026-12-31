import Foundation
import Testing
@testable import Monet

@Suite struct HubCatalogTests {
    @Test func standardWhisperRunsButOtherPyTorchModelsWait() throws {
        let models = try parse("""
        [{"id":"openai/whisper-small","config":{"model_type":"whisper"},"library_name":"transformers",\(weights)},
         {"id":"Qwen/Qwen3-ASR-0.6B","config":{"model_type":"qwen3_asr"},\(weights)},
         {"id":"a/lora","config":{"model_type":"whisper"},"siblings":[{"rfilename":"adapter_model.safetensors"}]}]
        """)
        #expect(models.map(\.isRunnable) == [true, false, false])
        #expect(models[1].blocker?.contains("MLX version") == true)
    }

    @Test func takesOneCopyOfTheWeights() {
        let names = ["config.json", "model.safetensors", "model.fp32-00001-of-00002.safetensors", "model.safetensors.index.fp32.json",
                     "checkpoint-500/model.safetensors", "adapter.hin.safetensors"]
        let kept = HubAPI.needed(names.map { .init(type: "file", path: $0, size: 1, lfs: nil) }).map(\.path)
        #expect(kept == ["config.json", "model.safetensors"])
        let shards = ["model-00001-of-00002.safetensors", "model-00002-of-00002.safetensors", "model.safetensors.index.json"]
        #expect(HubAPI.needed(shards.map { .init(type: "file", path: $0, size: 1, lfs: nil) }).count == 3)
    }

    private func parse(_ json: String) throws -> [HubModel] { try HubModel.parseList(Data(json.utf8)) }
    private let weights = #""siblings":[{"rfilename":"model.safetensors"}]"#

    @Test func readsARunnableModel() throws {
        let model = try #require(try parse("""
        [{"id":"mlx-community/whisper-large-v3-turbo-asr-fp16","config":{"model_type":"whisper"},"downloads":1200,"likes":4,
          "tags":["mlx","en","hi","stt","license:mit"],"safetensors":{"total":808000000,"totalFileSize":1610000000},
          "gated":false,"lastModified":"2026-03-01T10:00:00.000Z",\(weights)}]
        """).first)
        #expect(model.isRunnable)
        #expect(model.family == .whisper)
        #expect(model.languages == ["en", "hi"])
        #expect(model.license == "mit")
        #expect(model.bytes == 1_610_000_000)
        #expect(model.lastModified != nil)
        #expect(!model.gated)
        #expect(model.displayName == "Whisper Large v3 Turbo ASR FP16")
    }

    @Test func explainsWhatCannotRun() throws {
        let models = try parse("""
        [{"id":"a/new-arch","tags":["mlx"],"config":{"model_type":"cohere_asr_v2"},\(weights)},
         {"id":"a/whisper-npz","config":{"model_type":"whisper"},"siblings":[{"rfilename":"weights.npz"}]},
         {"id":"a/mystery",\(weights)}]
        """)
        #expect(models.count == 3)
        #expect(models.allSatisfy { !$0.isRunnable })
        #expect(models[0].blocker?.contains("cohere_asr_v2") == true)
    }

    @Test func infersParakeetFromItsName() throws {
        let model = try #require(try parse(#"[{"id":"mlx-community/parakeet-tdt-0.6b-v3","tags":["mlx"],"config":{},\#(weights)}]"#).first)
        #expect(model.family == .parakeet)
        #expect(model.displayName == "Parakeet TDT 0.6B v3")
    }

    @Test func skipsAlignersUnsafeIDsAndBrokenEntries() throws {
        let models = try parse("""
        [{"id":"a/Qwen3-ForcedAligner","config":{"model_type":"qwen3_asr"},\(weights)},
         {"id":"../../etc/passwd",\(weights)},
         {"nonsense":true},
         {"id":"a/fine","config":{"model_type":"whisper"},\(weights)}]
        """)
        #expect(models.map(\.id) == ["a/fine"])
    }

    @Test func gatedStringsCountAsGated() throws {
        #expect(try parse(#"[{"id":"a/b","gated":"auto"}]"#).first?.gated == true)
    }

    @Test func downloadsOnlySafeUsefulFiles() {
        func file(_ path: String, type: String = "file") -> HubAPI.File { .init(type: type, path: path, size: 1, lfs: nil) }
        #expect(HubAPI.isNeeded(file("model.safetensors")))
        #expect(HubAPI.isNeeded(file("tokenizer/vocab.json")))
        #expect(!HubAPI.isNeeded(file("../escape.json")))
        #expect(!HubAPI.isNeeded(file("a/../../escape.json")))
        #expect(!HubAPI.isNeeded(file("/etc/hosts.json")))
        #expect(!HubAPI.isNeeded(file(".gitattributes")))
        #expect(!HubAPI.isNeeded(file("sample.wav")))
        #expect(!HubAPI.isNeeded(file("weights", type: "directory")))
    }

    @Test func listURLAsksForBothFilters() {
        let url = HubAPI.listURL(filters: ["mlx", "stt"], pipeline: nil, search: "hindi & more").absoluteString
        #expect(url.contains("filter=mlx&filter=stt"))
        #expect(url.contains("search=hindi%20%26%20more"))
    }

    @MainActor @Test func hubModelsBecomeEntries() throws {
        let model = try #require(try parse(#"[{"id":"a/whisper-x","config":{"model_type":"whisper"},\#(weights)}]"#).first)
        let entry = try #require(ModelCatalog.entry(for: model))
        #expect(entry.id == "hf:a/whisper-x")
        #expect(entry.mlxRepository == "a/whisper-x")
        let blocked = try #require(try parse(#"[{"id":"a/x","config":{"model_type":"nope"},\#(weights)}]"#).first)
        #expect(ModelCatalog.entry(for: blocked) == nil)
    }

    @MainActor @Test func qwenGetsLanguageNames() {
        #expect(STTEngine.languageValue("hi", for: .qwen3ASR) == "Hindi")
        #expect(STTEngine.languageValue("en-GB", for: .whisper) == "en")
        #expect(STTEngine.languageValue(nil, for: .whisper) == nil)
    }
}
