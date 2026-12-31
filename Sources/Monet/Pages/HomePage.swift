import SwiftUI

struct HomePage: View {
    let context: AppContext
    @ObservedObject private var dictation: DictationController
    @ObservedObject private var store = SessionStore.shared
    @ObservedObject private var preferences = Preferences.shared
    @ObservedObject private var models = ModelStore.shared
    @Environment(\.tokens) private var tokens

    init(context: AppContext) {
        self.context = context
        dictation = context.dictation
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(greeting).font(tokens.ui(28, weight: .bold)).foregroundStyle(tokens.text).accessibilityAddTraits(.isHeader)
                if let worth {
                    Text(worth).font(tokens.bodyFont).foregroundStyle(tokens.secondaryText).padding(.top, 6)
                }
                VStack(spacing: 10) { notices }.padding(.top, 24)
                composer.padding(.top, 12)
                recent.padding(.top, 36)
            }
            .frame(maxWidth: 640)
            .padding(.horizontal, 40)
            .padding(.top, 72)
            .padding(.bottom, 40)
            .frame(maxWidth: .infinity)
        }
        .overlay(alignment: .top) { WindowDragArea().frame(height: 36) }
    }

    private var greeting: String {
        let hour = Calendar.current.component(.hour, from: Date())
        return hour < 5 ? "Working late" : hour < 12 ? "Good morning" : hour < 17 ? "Good afternoon" : "Good evening"
    }

    /// What talking has been worth so far, once there is something to say.
    private var worth: String? {
        let words = store.sessions.filter { $0.resolvedKind == .dictation }.reduce(0) { $0 + $1.wordCount }
        guard words > 0 else { return nil }
        let said = "You’ve dictated \(words.formatted()) \(words == 1 ? "word" : "words")"
        return store.secondsSaved > 60 ? "\(said) and saved \(Formatters.duration(store.secondsSaved)) of typing." : "\(said) so far."
    }

    @ViewBuilder private var notices: some View {
        if !context.permissions.accessibility {
            Notice(text: "Monet needs Accessibility access to hear the shortcut and type into other apps.") {
                Button("Open System Settings") {
                    AVPermissions.promptForAccessibility()
                    AVPermissions.openAccessibilitySettings()
                }.buttonStyle(BlockButtonStyle(small: true))
            }
        }
        if let lost = dictation.recoverable {
            Notice(text: "A \(Formatters.duration(lost.duration)) recording never became text.") {
                Button("Recover it") { dictation.recover() }.buttonStyle(BlockButtonStyle(small: true))
            }
        }
        if let problem = dictation.problem { Notice(text: problem) { EmptyView() } }
    }

    // MARK: Dictating

    /// A blank line waiting for your voice: what you say shows up in it, and the
    /// strip below says how to start.
    private var composer: some View {
        let listening = dictation.phase.isListening
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text(headline).font(tokens.ui(17, weight: .semibold)).foregroundStyle(tokens.text)
                Text(caption).font(tokens.ui(14)).lineSpacing(4)
                    .foregroundStyle(dictation.liveText.isEmpty ? tokens.secondaryText : tokens.prose)
                    .lineLimit(3).truncationMode(.head)
            }
            .frame(maxWidth: .infinity, minHeight: 64, alignment: .topLeading)
            .padding(20)
            HStack(spacing: 10) {
                if listening {
                    LiveMeter(meter: dictation.meter, color: tokens.accent).frame(width: 180, height: 24)
                } else {
                    keys
                }
                Spacer(minLength: 0)
                action
            }
            .frame(height: 36)
            .padding(.leading, 20)
            .padding([.trailing, .bottom], 12)
        }
        .padding(.top, 14)
        .background(shape.fill(tokens.surface).shadow(color: .black.opacity(tokens.isDark ? 0.25 : 0.06), radius: 12, y: 4))
        .overlay(alignment: .top) { Paint(listening ? .lily : .water).frame(height: 14) }
        .clipShape(shape)
        .overlay(shape.strokeBorder(listening ? tokens.accent : tokens.border, lineWidth: listening ? 1.5 : 1))
        .animation(Motion.standard, value: listening)
    }

    private var keys: some View {
        HStack(spacing: 4) {
            ForEach(preferences.hotkey.keyCaps, id: \.self) { cap in
                Text(BigKey.name(of: cap)).font(tokens.ui(12, weight: .medium)).foregroundStyle(tokens.secondaryText)
                    .padding(.horizontal, 8)
                    .frame(height: 24)
                    .background(RoundedRectangle(cornerRadius: Radius.chip, style: .continuous).fill(tokens.sunken))
                    .overlay(RoundedRectangle(cornerRadius: Radius.chip, style: .continuous).strokeBorder(tokens.strongBorder))
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Dictation shortcut, \(preferences.hotkey.displayName)")
    }

    private var headline: String {
        switch dictation.phase {
        case .listening: return "Listening"
        case .transcribing: return "Writing it down"
        case .cleaning: return "Cleaning it up"
        case .idle: break
        }
        switch dictation.readiness {
        case .loading: return "Getting ready"
        case .needsDownload: return "Choose a speech model"
        case .failed: return "The speech model didn’t load"
        case .ready: break
        }
        switch preferences.activationMode {
        case .hold: return "Hold your shortcut and talk"
        case .toggle: return "Tap your shortcut and talk"
        case .automatic: return "Hold or tap your shortcut and talk"
        }
    }

    private var caption: String {
        if dictation.phase.isActive { return dictation.liveText }
        switch dictation.readiness {
        case .ready: return "Your words appear wherever the cursor is."
        case .loading: return "Loading \(dictation.activeModel.shortName)."
        case .failed(let message): return message
        case .needsDownload: return "Monet needs one on this Mac before it can write what you say."
        }
    }

    @ViewBuilder private var action: some View {
        let entry = dictation.activeModel
        switch dictation.readiness {
        case .ready:
            Button { dictation.toggle() } label: {
                HStack(spacing: 7) {
                    Icon(dictation.phase.isListening ? .stop : .mic, size: 15)
                    Text(dictation.phase.isListening ? "Stop" : "Start dictating")
                }
            }
            .buttonStyle(BlockButtonStyle(solid: true))
            .disabled(dictation.phase == .transcribing || dictation.phase == .cleaning)
        case .loading:
            ProgressView().controlSize(.small)
        case .failed:
            HStack(spacing: 8) {
                Button("Choose another") { context.router.page = .models }.buttonStyle(BlockButtonStyle())
                Button("Try again") { dictation.prepare(force: true) }.buttonStyle(BlockButtonStyle(solid: true))
            }
        case .needsDownload:
            if case .downloading(let info) = models.state(for: entry) {
                ProgressLine(fraction: info.fraction).frame(width: 160)
            } else {
                Button("Choose a model") { context.router.page = .models }.buttonStyle(BlockButtonStyle(solid: true))
            }
        }
    }

    // MARK: Recent

    @ViewBuilder private var recent: some View {
        if !store.sessions.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Recent").font(tokens.ui(12, weight: .semibold)).foregroundStyle(tokens.subtleText).accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button("See all") { context.router.session = nil; context.router.page = .history }.buttonStyle(LinkButtonStyle())
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 4)
                ForEach(Array(store.sessions.prefix(5))) { session in
                    ListRow(isSelected: false, action: {
                        context.router.session = session.id
                        context.router.page = .history
                    }) {
                        HStack(spacing: 12) {
                            SessionMark(session: session, size: 20)
                            Text(session.preview).font(tokens.bodyFont).foregroundStyle(tokens.prose).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                            Text(session.startedAt.formatted(date: Calendar.current.isDateInToday(session.startedAt) ? .omitted : .abbreviated, time: Calendar.current.isDateInToday(session.startedAt) ? .shortened : .omitted))
                                .font(tokens.smallFont).foregroundStyle(tokens.subtleText).fixedSize()
                        }
                        .frame(height: 40)
                        .padding(.horizontal, 2)
                    }
                }
            }
        }
    }
}

private struct LiveMeter: View {
    @ObservedObject var meter: LevelMeter
    let color: Color

    var body: some View { Waveform(levels: Array(meter.levels.suffix(32)), color: color) }
}
