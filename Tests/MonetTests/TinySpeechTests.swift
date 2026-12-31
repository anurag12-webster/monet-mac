import Foundation
import Testing
@testable import Monet

@Suite struct TinySpeechTests {
    @Test func committedWordsStayAndPartialsAreReplaced() {
        var transcript = TinySpeechEngine.Transcript()
        transcript.apply(#"[{"type":"partial","open":[{"text":"Hello","start":0,"end":1}],"tail":[{"text":"wor","start":1,"end":2}]}]"#)
        #expect(transcript.text == "Hello wor")
        transcript.apply(#"[{"type":"commit","words":[{"text":"Hello,","start":0,"end":1},{"text":"world.","start":1,"end":2}]},{"type":"eou","at":2.1,"p":0.93}]"#)
        transcript.apply(#"[{"type":"partial","open":[{"text":"Next","start":3,"end":4}],"tail":[]}]"#)
        #expect(transcript.text == "Hello, world. Next")
        transcript.apply("not json")
        #expect(transcript.text == "Hello, world. Next")
    }

    @Test func joinedWordsHaveNoSpace() {
        var transcript = TinySpeechEngine.Transcript()
        transcript.apply(#"[{"type":"commit","words":[{"text":"你","start":0,"end":1},{"text":"好","start":1,"end":2,"join":true}]}]"#)
        #expect(transcript.text == "你好")
    }

    @Test func picksOneLanguage() {
        let pack = ["en", "ru", "uk"]
        #expect(TinySpeechEngine.language(for: "ru", among: pack, system: ["en-IN"]) == "ru")
        #expect(TinySpeechEngine.language(for: nil, among: pack, system: ["fr-FR", "uk-UA"]) == "uk")
        #expect(TinySpeechEngine.language(for: "en", among: ["hi", "mr", "ur"], system: ["en-IN"]) == "hi")
        #expect(TinySpeechEngine.language(for: "uz", among: ["uz-Latn", "uz-Cyrl"], system: []) == "uz-Latn")
    }

    @Test func unpacksGzip() throws {
        // printf 'tiny model' | gzip -n
        let packed = Data(base64Encoded: "H4sIAAAAAAAAAyvJzKtUyM1PSc0BAOjdYkYKAAAA")!
        #expect(String(decoding: try TinyPack.gunzip(packed), as: UTF8.self) == "tiny model")
        #expect(throws: (any Error).self) { try TinyPack.gunzip(Data("nope".utf8)) }
    }

    @Test func aBrokenModelFailsWithAReason() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for name in [TinyPack.modelFile, TinyPack.voiceFile] { try Data("junk".utf8).write(to: folder.appendingPathComponent(name)) }
        #expect(throws: TinySpeechEngine.Failure.self) { try TinySpeechEngine(directory: folder) }
    }

    @MainActor @Test func everyPickExists() {
        let ids = Set(ModelCatalog.all.map(\.id))
        #expect(ids.count == ModelCatalog.all.count)
        #expect(ModelCatalog.picks.filter { $0 != "apple-speech" }.allSatisfy(ids.contains))
    }
}
