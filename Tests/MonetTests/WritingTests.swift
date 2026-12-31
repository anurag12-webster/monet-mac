import AppKit
import Foundation
import Testing
@testable import Monet

@Suite struct WritingTests {
    private func clean(_ text: String, _ style: Monet.FormatStyle = .semiFormal) -> String {
        RuleCleanUp.clean(text, style: style, allowLists: true, context: .general)
    }

    @Test func removesHesitations() {
        let text = clean("um so I think uh we should go")
        #expect(!text.lowercased().contains("um "))
        #expect(!text.lowercased().contains("uh"))
        #expect(text.contains("we should go"))
    }

    @Test func keepsTheCorrection() {
        let text = clean("let's meet on tuesday no wait wednesday")
        #expect(text.localizedCaseInsensitiveContains("wednesday"))
        #expect(!text.localizedCaseInsensitiveContains("tuesday"))
    }

    @Test func stylesDiffer() {
        let input = "yeah i'm gonna be there"
        #expect(clean(input, .casual) != clean(input, .formal))
        #expect(clean(input, .formal).contains("I am"))
    }

    @Test func leavesEmptyTextAlone() { #expect(clean("") == "") }

    @Test func replacementsMatchWholeWords() {
        let rules = [Replacement(find: "moss type", replace: "Monet")]
        #expect(TextPolisher.applyReplacements(rules, to: "I use moss type daily") == "I use Monet daily")
        #expect(TextPolisher.applyReplacements(rules, to: "moss types") == "moss types")
    }

    @Test func rejectsRunawayRewrites() {
        #expect(TextPolisher.isPlausibleRewrite("Let’s meet on Wednesday.", of: "let's meet on wednesday"))
        #expect(!TextPolisher.isPlausibleRewrite("", of: "let's meet on wednesday at the office"))
    }
}

@Suite struct ShortcutTests {
    @Test func survivesEncoding() throws {
        let shortcut = Shortcut.modifiers([.rightCommand])
        #expect(try JSONDecoder().decode(Shortcut.self, from: JSONEncoder().encode(shortcut)) == shortcut)
    }

    @Test func editShortcutAvoidsDictation() {
        for shortcut in Shortcut.suggestions { #expect(Shortcut.suggestedEdit(avoiding: shortcut) != shortcut) }
    }
}

@Suite struct StorageTests {
    /// History written by earlier versions must keep opening.
    @Test func readsOldSessions() throws {
        let json = #"[{"characterCount":5,"sentenceCount":1,"wordCount":1,"transcript":"Hello","startedAt":"2026-10-29T05:30:53Z","id":"E6500F37-06D1-46BE-A010-9514CF32326E","targetApp":"Notes","duration":1.5,"modelID":"old","latencyMS":12}]"#
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let session = try #require(try decoder.decode([DictationSession].self, from: Data(json.utf8)).first)
        #expect(session.transcript == "Hello")
        #expect(session.resolvedKind == .dictation)
        #expect(session.rawTranscript == nil)
    }

    @Test func timeoutStopsWaiting() async {
        await #expect(throws: TimeoutError.self) {
            try await withTimeout(seconds: 0.05) { try await Task.sleep(for: .seconds(5)) }
        }
    }

    @Test func checksumsAFile() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("abc".utf8).write(to: url)
        #expect(try FileDownloader.sha256(of: url) == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }
}
