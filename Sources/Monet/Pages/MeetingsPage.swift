import SwiftUI

/// "S02" is speaker 2, with a colour that stays theirs everywhere.
enum Speaker {
    static func number(_ id: String) -> Int { max(1, Int(id.drop { !$0.isNumber }) ?? 1) }
    static func name(_ id: String) -> String { id.isEmpty ? "Speaker" : "Speaker \(number(id))" }
    static func color(_ id: String, _ tokens: ThemeTokens) -> Color { tokens.speakers[(number(id) - 1) % tokens.speakers.count] }
}

/// Who spoke when: one lane a person, their turns where they happened.
struct MeetingTimeline: View {
    let segments: [SpeakerSegment]
    let length: TimeInterval
    @Environment(\.tokens) private var tokens

    var body: some View {
        let talked = Dictionary(grouping: segments, by: \.speaker).mapValues { $0.reduce(0) { $0 + max(0, $1.end - $1.start) } }
        let total = max(0.1, talked.values.reduce(0, +))
        VStack(spacing: 9) {
            ForEach(talked.keys.sorted { Speaker.number($0) < Speaker.number($1) }, id: \.self) { speaker in
                HStack(spacing: 10) {
                    Text(Speaker.name(speaker)).font(tokens.ui(11.5, weight: .semibold)).foregroundStyle(tokens.text)
                        .frame(width: 68, alignment: .leading).lineLimit(1)
                    Canvas { context, size in
                        context.fill(Path(roundedRect: CGRect(x: 0, y: size.height / 2 - 0.5, width: size.width, height: 1), cornerRadius: 0), with: .color(tokens.border))
                        for segment in segments where segment.speaker == speaker {
                            let x = size.width * segment.start / max(1, length)
                            let width = max(3, size.width * (segment.end - segment.start) / max(1, length))
                            context.fill(Path(roundedRect: CGRect(x: x, y: 0, width: width, height: size.height), cornerRadius: 3), with: .color(Speaker.color(speaker, tokens)))
                        }
                    }
                    .frame(height: 10)
                    Text("\(Int((talked[speaker]! / total * 100).rounded()))%").font(tokens.ui(11))
                        .foregroundStyle(tokens.secondaryText).frame(width: 34, alignment: .trailing)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(Speaker.name(speaker)) spoke \(Int((talked[speaker]! / total * 100).rounded())) percent of the time")
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: Radius.card, style: .continuous).fill(tokens.surface))
        .overlay(RoundedRectangle(cornerRadius: Radius.card, style: .continuous).strokeBorder(tokens.border))
    }
}

/// The meeting as turns: a name once, then everything they said before someone else did.
struct Transcript: View {
    let segments: [SpeakerSegment]
    var partial: (speaker: String, text: String)?
    var onJump: ((TimeInterval) -> Void)?
    @Environment(\.tokens) private var tokens

    private struct Turn: Identifiable {
        let id: String
        let speaker: String
        let start: Double?
        var text: String
        var isPartial = false
    }

    private var turns: [Turn] {
        var turns: [Turn] = []
        for segment in segments {
            if turns.last?.speaker == segment.speaker {
                turns[turns.count - 1].text += " " + segment.text
            } else {
                turns.append(Turn(id: segment.id, speaker: segment.speaker, start: segment.start, text: segment.text))
            }
        }
        if let partial { turns.append(Turn(id: "partial", speaker: partial.speaker, start: nil, text: partial.text, isPartial: true)) }
        return turns
    }

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 18) {
            ForEach(turns) { turn in
                HStack(alignment: .top, spacing: 12) {
                    Text("\(Speaker.number(turn.speaker))").font(tokens.ui(12, weight: .bold))
                        .foregroundStyle(Speaker.color(turn.speaker, tokens))
                        .frame(width: 28, height: 28)
                        .background(Circle().fill(Speaker.color(turn.speaker, tokens).opacity(0.16)))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            Text(Speaker.name(turn.speaker)).font(tokens.ui(12.5, weight: .semibold)).foregroundStyle(tokens.text)
                            if let start = turn.start {
                                Button(Formatters.clock(start)) { onJump?(start) }
                                    .buttonStyle(.plain).font(tokens.ui(11)).foregroundStyle(tokens.subtleText)
                                    .disabled(onJump == nil)
                                    .help(onJump == nil ? "" : "Play from here")
                            }
                        }
                        Text(turn.text).font(tokens.ui(14)).lineSpacing(5)
                            .foregroundStyle(turn.isPartial ? tokens.subtleText : tokens.prose).textSelection(.enabled)
                    }
                }
                .id(turn.id)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct MeetingsPage: View {
    let context: AppContext
    @ObservedObject private var engine = MeetingEngine.shared
    @ObservedObject private var store = SessionStore.shared
    @ObservedObject private var models = ModelStore.shared
    @ObservedObject private var preferences = Preferences.shared
    @ObservedObject private var dictation: DictationController
    /// The past meeting on screen, or nil for the recorder.
    @State private var selection: UUID?
    @Environment(\.tokens) private var tokens

    init(context: AppContext) {
        self.context = context
        dictation = context.dictation
    }

    private var model: ModelEntry? { ModelCatalog.entry(id: preferences.meetingModelID) }
    private var words: ModelEntry? { ModelCatalog.entry(id: ModelCatalog.meetingTranscriptionModelID) }

    var body: some View {
        let meetings = store.sessions.filter { $0.resolvedKind == .meeting }
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                PaneBar("Meetings", isPage: true) {}
                Button { selection = nil } label: {
                    HStack(spacing: 8) {
                        Icon(engine.isRecording ? .record : .plus, size: 15)
                        Text(engine.isRecording ? "Recording now" : "New recording")
                        Spacer()
                        if engine.isRecording { Text(Formatters.clock(engine.elapsed)) }
                    }
                    .font(tokens.ui(13, weight: .semibold))
                    .foregroundStyle(engine.isRecording ? tokens.danger : tokens.accent)
                    .padding(.horizontal, 12)
                    .frame(height: 36)
                    .background(RoundedRectangle(cornerRadius: Radius.control, style: .continuous).fill(engine.isRecording ? tokens.dangerSoft : tokens.accentSoft))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 12)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(meetings) { session in
                            SessionListRow(session: session, isSelected: selection == session.id, showsDay: true) { selection = session.id }
                        }
                    }
                    .padding(8)
                }
            }
            .frame(width: Metrics.list)
            VerticalHairline()
            if let session = meetings.first(where: { $0.id == selection }) {
                SessionDetail(session: session, dictation: dictation).id(session.id)
            } else {
                recorder
            }
        }
    }

    // MARK: Recorder

    private var isEmpty: Bool { engine.segments.isEmpty && engine.partialText.isEmpty }

    private var recorder: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                if engine.isRecording {
                    Circle().fill(tokens.danger).frame(width: 9, height: 9)
                    Text(Formatters.clock(engine.elapsed)).font(tokens.ui(18, weight: .bold)).foregroundStyle(tokens.text)
                }
                Spacer()
                MoreMenu(title: "Meeting options") {
                    Picker("Speech model", selection: $preferences.meetingModelID) {
                        ForEach(ModelCatalog.entries(for: .meeting).sorted { $0.diarizes && !$1.diarizes }) { entry in
                            Text(entry.diarizes ? "Tell speakers apart" : "Words only, \(entry.shortName)").tag(entry.id)
                        }
                    }
                    .pickerStyle(.inline)
                }
                .disabled(engine.isRecording || engine.status == .loadingModel || engine.status == .transcribing)
            }
            .padding(.horizontal, 18)
            .frame(height: Metrics.bar)
            .background(WindowDragArea())
            if isEmpty, !engine.isRecording {
                invitation
            } else {
                live
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var invitation: some View {
        VStack(spacing: 24) {
            example
            VStack(spacing: 8) {
                Text("Know who said what").font(tokens.titleFont).foregroundStyle(tokens.text).accessibilityAddTraits(.isHeader)
                Text(status).font(tokens.ui(14)).lineSpacing(4).foregroundStyle(failed ? tokens.danger : tokens.secondaryText)
                    .multilineTextAlignment(.center).frame(maxWidth: 360)
            }
            action
            // In a narrow window the three stack instead of pushing the page wider.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 16) { promises }
                VStack(alignment: .leading, spacing: 8) { promises }
            }
        }
        .padding(28)
        .padding(.bottom, Metrics.bar)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder private var promises: some View {
        promise(.lock, "Stays on this Mac")
        promise(.people, "Up to 8 speakers")
        promise(.export, "Exports to Markdown")
    }

    /// What a finished meeting looks like, so the feature explains itself.
    private var example: some View {
        let turns: [(Int, CGFloat, CGFloat)] = [(0, 0, 0.18), (1, 0.2, 0.24), (2, 0.46, 0.2), (0, 0.68, 0.14), (1, 0.84, 0.16)]
        return ZStack(alignment: .topLeading) {
            ForEach(turns.indices, id: \.self) { index in
                let (speaker, start, width) = turns[index]
                RoundedRectangle(cornerRadius: 4).fill(tokens.speakers[speaker])
                    .frame(width: 280 * width, height: 12)
                    .offset(x: 280 * start, y: 20 * CGFloat(speaker))
            }
        }
        // Still: a looping picture would keep the Mac busy while nothing happens.
        .frame(width: 280, height: 52, alignment: .topLeading)
        .padding(16)
        .background(RoundedRectangle(cornerRadius: Radius.card, style: .continuous).fill(tokens.surface))
        .overlay(RoundedRectangle(cornerRadius: Radius.card, style: .continuous).strokeBorder(tokens.border))
        .accessibilityHidden(true)
    }

    private func promise(_ icon: IconName, _ text: String) -> some View {
        HStack(spacing: 5) {
            Icon(icon, size: 13)
            Text(text).font(tokens.ui(11.5, weight: .medium)).fixedSize()
        }
        .foregroundStyle(tokens.subtleText)
    }

    private var live: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        if !engine.segments.isEmpty { MeetingTimeline(segments: engine.segments, length: max(engine.elapsed, 1)) }
                        Transcript(segments: engine.segments, partial: engine.partialText.isEmpty ? nil : (engine.partialSpeaker ?? "", engine.partialText))
                        Color.clear.frame(height: 1).id("end")
                    }
                    .frame(maxWidth: 620)
                    .padding(.horizontal, 24).padding(.bottom, 16)
                    .frame(maxWidth: .infinity)
                }
                .onChange(of: engine.segments.count) { proxy.scrollTo("end", anchor: .bottom) }
                .onChange(of: engine.partialText) { proxy.scrollTo("end", anchor: .bottom) }
            }
            .frame(maxHeight: .infinity)
            Hairline()
            HStack(spacing: 14) {
                Text(status).font(tokens.smallFont).lineSpacing(2).foregroundStyle(failed ? tokens.danger : tokens.secondaryText)
                    .lineLimit(3).frame(maxWidth: .infinity, alignment: .leading)
                action
            }
            .padding(.horizontal, 20)
            .frame(height: 68)
        }
    }

    @ViewBuilder private var action: some View {
        if engine.modelsInstalled {
            Button { engine.toggle() } label: {
                HStack(spacing: 7) {
                    Icon(engine.isRecording ? .stop : .mic, size: 15)
                    Text(engine.isRecording ? "Stop and save" : "Start recording")
                }
            }
            .buttonStyle(BlockButtonStyle(solid: true, large: true, destructive: engine.isRecording))
            .disabled(engine.status == .loadingModel || engine.status == .transcribing || dictation.phase.isActive)
        } else if let progress {
            VStack(spacing: 6) {
                ProgressLine(fraction: progress).frame(width: 220)
                Text("\(Int(progress * 100))%").font(tokens.smallFont).foregroundStyle(tokens.secondaryText)
            }
            .frame(height: 40)
        } else {
            Button("Download models, \(Formatters.bytes(missing.reduce(0) { $0 + ($1.approximateBytes ?? 0) }))") { missing.forEach(models.install) }
                .buttonStyle(BlockButtonStyle(solid: true, large: true))
        }
    }

    /// The diarizer says who; Parakeet writes the words. Both have to be here.
    private var missing: [ModelEntry] {
        [model, model?.diarizes == true ? words : nil].compactMap { $0 }.filter { !models.isInstalled($0) }
    }

    private var progress: Double? {
        let running = missing.compactMap { entry -> ModelStore.DownloadInfo? in
            if case .downloading(let info) = models.state(for: entry) { return info }
            return nil
        }
        guard !running.isEmpty else { return nil }
        let total = running.reduce(0) { $0 + ($1.totalBytes ?? 0) }
        return total > 0 ? Double(running.reduce(0) { $0 + $1.receivedBytes }) / Double(total) : 0
    }

    private var failed: Bool { if case .failed = engine.status { true } else { false } }

    private var status: String {
        switch engine.status {
        case .failed(let message): return message
        case .recording: return engine.lag > 2 ? "The transcript is \(Int(engine.lag)) seconds behind." : "Each line lands as its speaker finishes."
        case .loadingModel: return "Loading the meeting models."
        case .transcribing: return "Writing the last lines."
        case .idle: break
        }
        if progress != nil { return "Downloading the meeting models." }
        if !engine.modelsInstalled { return "Monet labels every speaker as they talk. It downloads its meeting models once." }
        return isEmpty ? "Record the room and get a transcript with every speaker labelled. Let people know you’re recording." : "Saved."
    }
}
