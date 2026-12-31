import AVFoundation
import SwiftUI

extension DictationSession {
    /// Reads as a sentence; meetings lose their timestamps here.
    var preview: String {
        if let segments, !segments.isEmpty { return segments.map(\.text).joined(separator: " ") }
        if !transcript.isEmpty { return transcript }
        return audioFileName == nil ? "Transcript not kept" : "Not transcribed yet"
    }

    var source: String { resolvedKind == .meeting ? "Meeting" : targetApp ?? "Unknown app" }

    /// The people who spoke, in the order they first did.
    var speakerIDs: [String] {
        var seen: [String] = []
        for segment in segments ?? [] where !seen.contains(segment.speaker) { seen.append(segment.speaker) }
        return seen
    }

    /// "Thursday afternoon", which is how people remember a meeting.
    var meetingTitle: String {
        let hour = Calendar.current.component(.hour, from: startedAt)
        let part = hour < 12 ? "morning" : hour < 17 ? "afternoon" : "evening"
        return "\(startedAt.formatted(.dateTime.weekday(.wide))) \(part)"
    }
}

struct HistoryPage: View {
    enum Filter: Hashable { case all, dictations, edits, meetings }

    let context: AppContext
    @ObservedObject private var router: Router
    @ObservedObject private var store = SessionStore.shared
    @State private var filter = Filter.all
    @State private var query = ""
    @State private var confirmsErase = false
    @Environment(\.tokens) private var tokens

    init(context: AppContext) {
        self.context = context
        router = context.router
    }

    var body: some View {
        let shown = filtered
        let open = shown.first { $0.id == router.session } ?? shown.first
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                PaneBar("History", isPage: true) {
                    MoreMenu(title: "Manage history") {
                        Button("Show recordings in Finder") { NSWorkspace.shared.open(store.recordingsDirectory) }
                        Divider()
                        Button("Delete all history…", role: .destructive) { confirmsErase = true }
                    }
                }
                VStack(spacing: 8) {
                    Field(prompt: "Search transcripts and apps", text: $query, icon: .search)
                    Segments(options: [(.all, "All"), (.dictations, "Dictation"), (.edits, "Edits"), (.meetings, "Meetings")], selection: $filter, fills: true)
                }
                .padding(.horizontal, 12).padding(.bottom, 4)
                if shown.isEmpty {
                    EmptyState(icon: store.sessions.isEmpty ? .history : .search, title: store.sessions.isEmpty ? "Nothing here yet" : "No matches",
                               text: store.sessions.isEmpty ? "Everything you dictate is kept here so you can find it again." : "Try another word, or show All.")
                        .frame(maxHeight: .infinity)
                } else {
                    list(shown, open: open)
                }
            }
            .frame(width: Metrics.list)
            VerticalHairline()
            if let open {
                SessionDetail(session: open, dictation: context.dictation).id(open.id)
            } else {
                EmptyState(icon: .words, title: "No recording selected", text: "Pick one from the list to read or replay it.")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .confirmationDialog("Delete all history?", isPresented: $confirmsErase) {
            Button("Delete all history", role: .destructive) { store.deleteAll() }
        } message: {
            Text("This removes every transcript and recording from this Mac. It can’t be undone.")
        }
    }

    private func list(_ shown: [DictationSession], open: DictationSession?) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2, pinnedViews: .sectionHeaders) {
                    ForEach(days(of: shown), id: \.day) { group in
                        Section {
                            ForEach(group.sessions) { session in
                                SessionListRow(session: session, isSelected: session.id == open?.id) { router.session = session.id }.id(session.id)
                            }
                        } header: {
                            Text(label(for: group.day)).font(tokens.ui(11.5, weight: .semibold)).foregroundStyle(tokens.subtleText)
                                .padding(.horizontal, 10).padding(.top, 12).padding(.bottom, 4)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(tokens.background)
                        }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 12)
            }
            .modifier(ArrowKeys(ids: shown.map(\.id), selection: Binding(get: { open?.id }, set: { router.session = $0 })))
            .onAppear { if let id = router.session { proxy.scrollTo(id, anchor: .center) } }
            .onChange(of: router.session) { if let id = router.session { proxy.scrollTo(id) } }
        }
    }

    private var filtered: [DictationSession] {
        let query = query.trimmingCharacters(in: .whitespaces)
        return store.sessions.filter { session in
            switch filter {
            case .all: break
            case .dictations: guard session.resolvedKind == .dictation, session.isVoiceEdit != true else { return false }
            case .edits: guard session.isVoiceEdit == true else { return false }
            case .meetings: guard session.resolvedKind == .meeting else { return false }
            }
            return query.isEmpty || session.preview.localizedCaseInsensitiveContains(query)
                || session.source.localizedCaseInsensitiveContains(query)
        }
    }

    private func days(of sessions: [DictationSession]) -> [(day: Date, sessions: [DictationSession])] {
        Dictionary(grouping: sessions) { Calendar.current.startOfDay(for: $0.startedAt) }
            .sorted { $0.key > $1.key }.map { (day: $0.key, sessions: $0.value) }
    }

    private func label(for day: Date) -> String {
        if Calendar.current.isDateInToday(day) { return "Today" }
        if Calendar.current.isDateInYesterday(day) { return "Yesterday" }
        return day.formatted(.dateTime.weekday(.wide).day().month(.wide))
    }
}

/// One recording in a list: where it went, when, and how it starts.
struct SessionListRow: View {
    let session: DictationSession
    let isSelected: Bool
    var showsDay = false
    let action: () -> Void
    @Environment(\.tokens) private var tokens

    private var isMeeting: Bool { session.resolvedKind == .meeting }

    var body: some View {
        ListRow(isSelected: isSelected, action: action) {
            HStack(alignment: .top, spacing: 10) {
                SessionMark(session: session, size: 26)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(isMeeting ? session.meetingTitle : session.source).font(tokens.ui(12.5, weight: .semibold)).foregroundStyle(tokens.text).lineLimit(1)
                        Spacer(minLength: 4)
                        Text(when).font(tokens.ui(11)).foregroundStyle(tokens.subtleText).fixedSize()
                    }
                    Text(session.preview).font(tokens.ui(12.5)).lineSpacing(1).foregroundStyle(tokens.secondaryText)
                        .lineLimit(isMeeting ? 1 : 2).multilineTextAlignment(.leading)
                    if isMeeting {
                        HStack(spacing: 6) {
                            Text(Formatters.duration(session.duration))
                            let speakers = session.speakerIDs.count
                            if speakers > 0 { Text(speakers == 1 ? "1 speaker" : "\(speakers) speakers").padding(.leading, 8) }
                        }
                        .font(tokens.ui(11)).foregroundStyle(tokens.subtleText)
                        .padding(.top, 2)
                    }
                }
            }
            .padding(.vertical, 9)
        }
    }

    private var when: String {
        session.startedAt.formatted(date: showsDay && !Calendar.current.isDateInToday(session.startedAt) ? .abbreviated : .omitted,
                                    time: showsDay && !Calendar.current.isDateInToday(session.startedAt) ? .omitted : .shortened)
    }
}

/// The app a dictation went into, shown by its own icon.
struct SessionMark: View {
    let session: DictationSession
    var size: CGFloat
    @Environment(\.tokens) private var tokens

    var body: some View {
        if session.resolvedKind == .dictation, let name = session.targetApp, let image = AppIcons.image(named: name) {
            Image(nsImage: image).resizable().interpolation(.high).frame(width: size, height: size).accessibilityHidden(true)
        } else {
            Icon(session.resolvedKind == .meeting ? .meetings : .dictation, size: size * 0.6)
                .foregroundStyle(tokens.accent)
                .frame(width: size, height: size)
                .background(RoundedRectangle(cornerRadius: size * 0.26, style: .continuous).fill(tokens.accentSoft))
        }
    }
}

@MainActor
enum AppIcons {
    private static var cache: [String: NSImage?] = [:]

    static func image(named name: String) -> NSImage? {
        if let cached = cache[name] { return cached }
        let running = NSWorkspace.shared.runningApplications.first { $0.localizedName == name }?.bundleURL
        let path = running?.path ?? ["/Applications", "/System/Applications", "/System/Applications/Utilities", NSHomeDirectory() + "/Applications"]
            .map { "\($0)/\(name).app" }.first { FileManager.default.fileExists(atPath: $0) }
        let image = path.map { NSWorkspace.shared.icon(forFile: $0) }
        cache[name] = image
        return image
    }
}

/// One recording, in full.
struct SessionDetail: View {
    let session: DictationSession
    @ObservedObject var dictation: DictationController
    @ObservedObject private var store = SessionStore.shared
    @ObservedObject private var meeting = MeetingEngine.shared
    // Held, not observed: only PlayerBar redraws as the recording plays.
    @State private var player = RecordingPlayer()
    @State private var copied = false
    @State private var confirmsDelete = false
    @Environment(\.tokens) private var tokens

    private var isMeeting: Bool { session.resolvedKind == .meeting }
    private var segments: [SpeakerSegment] { session.segments ?? [] }

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    header
                    if let url = store.url(for: session) { PlayerBar(player: player, url: url) }
                    if !segments.isEmpty {
                        MeetingTimeline(segments: segments, length: max(session.duration, segments.map(\.end).max() ?? 0))
                        Transcript(segments: segments) { start in
                            if let url = store.url(for: session) { player.play(url, from: start) }
                        }
                    } else {
                        Text(session.preview).font(tokens.ui(16)).lineSpacing(7)
                            .foregroundStyle(session.transcript.isEmpty ? tokens.subtleText : tokens.text)
                            .textSelection(.enabled)
                    }
                    if let raw = session.rawTranscript, !raw.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(session.isVoiceEdit == true ? "You asked" : "Before clean up").font(tokens.ui(12, weight: .semibold)).foregroundStyle(tokens.subtleText)
                            Text(raw).font(tokens.ui(13)).lineSpacing(4).foregroundStyle(tokens.secondaryText).textSelection(.enabled)
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: Radius.card, style: .continuous).fill(tokens.sunken))
                    }
                }
                .frame(maxWidth: 620, alignment: .leading)
                .padding(.horizontal, 28).padding(.top, 4).padding(.bottom, 32)
                .frame(maxWidth: .infinity)
            }
        }
        .onDisappear { player.stop() }
        .confirmationDialog("Delete this recording?", isPresented: $confirmsDelete) {
            Button("Delete", role: .destructive) { store.delete(session) }
        } message: {
            Text("The transcript and its audio are removed from this Mac. It can’t be undone.")
        }
    }

    private var toolbar: some View {
        HStack(spacing: 4) {
            Spacer(minLength: 8)
            if let url = store.url(for: session) {
                IconButton(.retry, "Transcribe again") {
                    if isMeeting { Task { await meeting.transcribeRecording(session: session) } } else { dictation.retranscribe(session) }
                }
                .disabled(isWorking || dictation.phase.isActive || !canTranscribe)
                IconButton(.folder, "Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            }
            if !segments.isEmpty { IconButton(.export, "Export as Markdown", action: export) }
            IconButton(.trash, "Delete") { confirmsDelete = true }
            Button(action: copy) {
                HStack(spacing: 6) {
                    DoneIcon(icon: .copy, isDone: copied, size: 15)
                    Text(copied ? "Copied" : "Copy")
                }
            }
            .buttonStyle(BlockButtonStyle(solid: true, small: true))
            .keyboardShortcut("c", modifiers: [.command, .shift])
            .disabled(session.transcript.isEmpty)
            .padding(.leading, 6)
        }
        .padding(.horizontal, 16)
        .frame(height: Metrics.bar)
        .background(WindowDragArea())
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            SessionMark(session: session, size: 40)
            VStack(alignment: .leading, spacing: 4) {
                Text(isMeeting ? session.meetingTitle : session.source).font(tokens.ui(20, weight: .bold)).foregroundStyle(tokens.text)
                    .lineLimit(1).accessibilityAddTraits(.isHeader)
                HStack(spacing: 14) {
                    Text(isWorking ? "Transcribing again…" : session.startedAt.formatted(date: .long, time: .shortened))
                    Text("\(session.wordCount.formatted()) words")
                    if session.duration >= 1 { Text(Formatters.duration(session.duration)) }
                    if session.isVoiceEdit == true { Chip(text: "Voice edit", emphasised: true) }
                }
                .font(tokens.smallFont).foregroundStyle(tokens.subtleText).lineLimit(1)
            }
        }
    }

    private func copy() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(session.transcript, forType: .string)
        withAnimation(Motion.quick) { copied = true }
        Task { try? await Task.sleep(for: .seconds(1.4)); withAnimation(Motion.quick) { copied = false } }
    }

    private func export() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(session.meetingTitle) meeting.md"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let lines = segments.map { "**\(Speaker.name($0.speaker))** (\(Formatters.clock($0.start))): \($0.text)" }
        let text = "# \(session.meetingTitle) meeting\n\n\(session.startedAt.formatted(date: .long, time: .shortened))\n\n" + lines.joined(separator: "\n\n") + "\n"
        do { try text.write(to: url, atomically: true, encoding: .utf8) } catch {
            AppLogger.log("export failed: \(error.localizedDescription)")
            NSSound.beep()
        }
    }

    private var canTranscribe: Bool {
        isMeeting ? meeting.modelsInstalled && !meeting.isRecording : dictation.readiness == .ready
    }

    private var isWorking: Bool {
        dictation.retranscribing == session.id || (isMeeting && meeting.status == .transcribing)
    }
}

// MARK: - Playback

/// The recording as its own waveform; click or drag anywhere to jump there.
struct PlayerBar: View {
    @ObservedObject var player: RecordingPlayer
    let url: URL
    @State private var shape: (levels: [Float], duration: TimeInterval) = ([], 0)
    @Environment(\.tokens) private var tokens

    var body: some View {
        HStack(spacing: 12) {
            Button { player.toggle(url) } label: {
                Icon(player.isPlaying ? .pause : .play, size: 15)
                    .foregroundStyle(tokens.onAccent)
                    .frame(width: 32, height: 32)
                    .background(Paint(tokens.primaryPaint()).clipShape(Circle()))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(player.isPlaying ? "Pause" : "Play the recording")
            GeometryReader { proxy in
                Waveform(levels: shape.levels, color: tokens.accent, rest: tokens.strongBorder, progress: player.progress)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onChanged { player.seek(url, to: $0.location.x / max(1, proxy.size.width)) })
            }
            .frame(height: 32)
            Text(Formatters.clock(player.progress > 0 ? player.progress * shape.duration : shape.duration))
                .font(tokens.ui(11.5, weight: .medium)).foregroundStyle(tokens.secondaryText)
                .frame(minWidth: 34, alignment: .trailing)
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: Radius.card, style: .continuous).fill(tokens.surface))
        .overlay(RoundedRectangle(cornerRadius: Radius.card, style: .continuous).strokeBorder(tokens.border))
        .task(id: url) { shape = await RecordingShape.load(url) }
    }
}

@MainActor
final class RecordingPlayer: NSObject, ObservableObject, AVAudioPlayerDelegate {
    @Published private(set) var isPlaying = false
    /// 0...1 through the recording.
    @Published private(set) var progress: Double = 0
    private var player: AVAudioPlayer?
    private var timer: Timer?

    private func open(_ url: URL) -> AVAudioPlayer? {
        if let player, player.url == url { return player }
        do {
            let player = try AVAudioPlayer(contentsOf: url)
            player.delegate = self
            self.player = player
            return player
        } catch {
            AppLogger.log("playback failed: \(error.localizedDescription)")
            NSSound.beep()
            return nil
        }
    }

    func toggle(_ url: URL) {
        if isPlaying {
            player?.pause()
            pause()
        } else if let player = open(url) {
            start(player)
        }
    }

    func play(_ url: URL, from time: TimeInterval) {
        guard let player = open(url) else { return }
        player.currentTime = min(max(0, time), player.duration)
        start(player)
    }

    func seek(_ url: URL, to fraction: Double) {
        guard let player = open(url) else { return }
        progress = min(max(0, fraction), 1)
        player.currentTime = progress * player.duration
    }

    private func start(_ player: AVAudioPlayer) {
        player.play()
        isPlaying = true
        timer?.invalidate()
        let timer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let player = self.player, player.duration > 0 else { return }
                self.progress = player.currentTime / player.duration
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func pause() {
        isPlaying = false
        timer?.invalidate()
        timer = nil
    }

    func stop() {
        player?.stop()
        player = nil
        progress = 0
        pause()
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in
            self.progress = 0
            self.pause()
        }
    }
}

enum Formatters {
    static func duration(_ seconds: TimeInterval) -> String {
        let total = Int(seconds.rounded())
        if total < 60 { return "\(total)s" }
        if total >= 3600 { return "\(total / 3600)h \(total % 3600 / 60)m" }
        return "\(total / 60)m \(total % 60)s"
    }

    /// 0:00 or 1:04:22, for transcript timestamps.
    static func clock(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds))
        if total >= 3600 { return String(format: "%d:%02d:%02d", total / 3600, total % 3600 / 60, total % 60) }
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    static func bytes(_ count: Int64) -> String { ByteCountFormatter.string(fromByteCount: count, countStyle: .file) }
}
