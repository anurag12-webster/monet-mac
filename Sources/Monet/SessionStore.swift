import AppKit
import Foundation

/// One labelled stretch of speech from a Meet Mode transcription.
struct SpeakerSegment: Codable, Hashable, Sendable, Identifiable {
    var start: Double
    var end: Double
    var speaker: String
    var text: String

    var id: String { "\(speaker)-\(start)-\(end)" }
}

/// Dictation types as you speak; a meeting is recorded then transcribed.
enum SessionKind: String, Codable, Sendable {
    case dictation
    case meeting
}

/// One completed dictation, plus the recording that produced it.
struct DictationSession: Codable, Identifiable, Hashable, Sendable {
    var id: UUID
    var startedAt: Date
    var duration: TimeInterval
    var wordCount: Int
    var characterCount: Int
    var sentenceCount: Int
    var transcript: String
    var audioFileName: String?
    var targetApp: String?
    /// Absent in files written before Meet Mode existed — treated as dictation.
    var kind: SessionKind?
    var segments: [SpeakerSegment]?
    /// What the model heard, when Clean Up or a voice edit changed it.
    var rawTranscript: String?
    var modelName: String?
    var isVoiceEdit: Bool?

    var resolvedKind: SessionKind { kind ?? .dictation }

    init(
        id: UUID = UUID(),
        startedAt: Date,
        duration: TimeInterval,
        transcript: String,
        audioFileName: String?,
        targetApp: String?
    ) {
        self.id = id
        self.startedAt = startedAt
        self.duration = duration
        self.transcript = transcript
        self.audioFileName = audioFileName
        self.targetApp = targetApp
        self.wordCount = DictationSession.countWords(in: transcript)
        self.characterCount = transcript.count
        self.sentenceCount = DictationSession.countSentences(in: transcript)
    }

    static func countWords(in text: String) -> Int {
        text.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).count
    }

    static func countSentences(in text: String) -> Int {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return 0 }
        var count = 0
        var previousWasTerminator = false
        for character in trimmed {
            let isTerminator = character == "." || character == "!" || character == "?"
            if isTerminator && !previousWasTerminator { count += 1 }
            previousWasTerminator = isTerminator
        }
        // Text that never reached a terminator still counts as one sentence.
        return max(count, 1)
    }
}

struct StatsSummary: Sendable {
    var sessions: Int = 0
    var words: Int = 0
    var characters: Int = 0
    var sentences: Int = 0
    var duration: TimeInterval = 0
}

/// Persists dictation history (stats + recordings) under Application Support.
@MainActor
final class SessionStore: ObservableObject {
    static let shared = SessionStore()

    @Published private(set) var sessions: [DictationSession] = []

    private let fileManager = FileManager.default

    private init() {
        load()
    }

    // MARK: - Locations

    var rootDirectory: URL { StorageLocations.root }

    var recordingsDirectory: URL {
        let directory = rootDirectory.appendingPathComponent("Recordings", isDirectory: true)
        try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private var sessionsFile: URL {
        rootDirectory.appendingPathComponent("sessions.json")
    }

    func url(for session: DictationSession) -> URL? {
        guard let name = session.audioFileName else { return nil }
        let url = recordingsDirectory.appendingPathComponent(name)
        return fileManager.fileExists(atPath: url.path) ? url : nil
    }

    /// Reserves a file name for a recording that is about to be captured.
    func newRecordingURL(startedAt: Date) -> (url: URL, fileName: String) {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd-HHmmss"
        let name = "Monet-\(formatter.string(from: startedAt))-\(UUID().uuidString.prefix(4)).wav"
        return (recordingsDirectory.appendingPathComponent(name), name)
    }

    // MARK: - Mutation

    func add(_ session: DictationSession) {
        sessions.insert(session, at: 0)
        save()
    }

    /// Replaces a dictation's text after running its recording again.
    func update(sessionID: UUID, transcript: String, rawTranscript: String?, modelName: String) {
        guard let index = sessions.firstIndex(where: { $0.id == sessionID }) else { return }
        var session = sessions[index]
        session.transcript = Preferences.shared.keepTranscripts ? transcript : ""
        session.rawTranscript = Preferences.shared.keepTranscripts ? rawTranscript : nil
        session.modelName = modelName
        session.wordCount = DictationSession.countWords(in: transcript)
        session.characterCount = transcript.count
        session.sentenceCount = DictationSession.countSentences(in: transcript)
        sessions[index] = session
        save()
    }

    /// Minutes saved against typing the same words at 40 a minute.
    var secondsSaved: TimeInterval {
        // Meetings are left out: nobody would have typed them.
        let dictated = sessions.filter { $0.resolvedKind == .dictation }
        let words = dictated.reduce(0) { $0 + $1.wordCount }
        return max(0, Double(words) / 40 * 60 - dictated.reduce(0) { $0 + $1.duration })
    }

    func delete(_ session: DictationSession) {
        if let url = url(for: session) {
            try? fileManager.removeItem(at: url)
        }
        sessions.removeAll { $0.id == session.id }
        save()
    }

    /// Replaces a session's text after a (re)transcription.
    func update(sessionID: UUID, transcript: String, segments: [SpeakerSegment]) {
        guard let index = sessions.firstIndex(where: { $0.id == sessionID }) else { return }
        sessions[index].transcript = Preferences.shared.keepTranscripts ? transcript : ""
        sessions[index].segments = segments
        sessions[index].wordCount = DictationSession.countWords(in: transcript)
        sessions[index].characterCount = transcript.count
        sessions[index].sentenceCount = DictationSession.countSentences(in: transcript)
        save()
    }

    /// Recordings can outlive their session — a crash or a quit mid-transcription
    /// leaves audio with nothing pointing at it. Give those a row so they can be
    /// played and transcribed instead of sitting invisible on disk.
    func adoptOrphanRecordings() {
        let known = Set(sessions.compactMap(\.audioFileName))
        let files = (try? fileManager.contentsOfDirectory(
            at: recordingsDirectory,
            includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey]
        )) ?? []

        var adopted = 0
        for url in files where url.pathExtension.lowercased() == "wav" {
            let name = url.lastPathComponent
            guard !known.contains(name) else { continue }
            let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            let bytes = values?.fileSize ?? 0
            // 16 kHz mono 16-bit: two bytes a frame, minus the 44-byte header.
            let duration = max(0, Double(bytes - 44) / (16_000 * 2))
            guard duration >= 1 else { continue }
            let started = values?.contentModificationDate ?? Date()
            var session = DictationSession(
                startedAt: started.addingTimeInterval(-duration),
                duration: duration,
                transcript: "",
                audioFileName: name,
                targetApp: nil
            )
            session.kind = .meeting
            sessions.append(session)
            adopted += 1
        }

        guard adopted > 0 else { return }
        sessions.sort { $0.startedAt > $1.startedAt }
        AppLogger.log("adopted \(adopted) orphaned recording(s)")
        save()
    }

    func deleteAll() {
        for session in sessions {
            if let url = url(for: session) { try? fileManager.removeItem(at: url) }
        }
        sessions.removeAll()
        save()
    }

    /// Drops recordings (not stats) older than the retention window. 0 keeps everything.
    func pruneRecordings(olderThanDays days: Int) {
        guard days > 0 else { return }
        let cutoff = Date().addingTimeInterval(-Double(days) * 86_400)
        var changed = false
        for index in sessions.indices where sessions[index].startedAt < cutoff {
            guard let name = sessions[index].audioFileName else { continue }
            try? fileManager.removeItem(at: recordingsDirectory.appendingPathComponent(name))
            sessions[index].audioFileName = nil
            changed = true
        }
        if changed {
            AppLogger.log("pruned recordings older than \(days) days")
            save()
        }
    }

    // MARK: - Aggregates

    func summary(since date: Date?) -> StatsSummary {
        var summary = StatsSummary()
        for session in sessions where date == nil || session.startedAt >= date! {
            summary.sessions += 1
            summary.words += session.wordCount
            summary.characters += session.characterCount
            summary.sentences += session.sentenceCount
            summary.duration += session.duration
        }
        return summary
    }

    var today: StatsSummary { summary(since: Calendar.current.startOfDay(for: Date())) }

    // MARK: - Persistence

    private func load() {
        guard let data = try? Data(contentsOf: sessionsFile) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        do {
            sessions = try decoder.decode([DictationSession].self, from: data)
                .sorted { $0.startedAt > $1.startedAt }
        } catch {
            AppLogger.log("session history could not be read: \(error.localizedDescription)")
        }
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted]
        do {
            let data = try encoder.encode(sessions)
            try data.write(to: sessionsFile, options: .atomic)
        } catch {
            AppLogger.log("session history could not be saved: \(error.localizedDescription)")
        }
    }
}
