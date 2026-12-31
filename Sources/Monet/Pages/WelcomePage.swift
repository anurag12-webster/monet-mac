import SwiftUI

/// First run: the three things Monet needs, in the order it needs them.
struct WelcomePage: View {
    let context: AppContext
    @ObservedObject private var dictation: DictationController
    @ObservedObject private var models = ModelStore.shared
    @ObservedObject private var preferences = Preferences.shared
    @State private var practice = ""
    @FocusState private var practising: Bool
    @Environment(\.tokens) private var tokens

    init(context: AppContext, step: Int = 0) {
        self.context = context
        dictation = context.dictation
        _step = State(initialValue: step)
    }

    private var starters: [ModelEntry] {
        ["apple-speech", "tinyasr-en-ru-uk", "tinyasr-hi-mr-ur", ModelCatalog.defaultDictationModelID].compactMap(ModelCatalog.entry(id:))
    }

    @State private var step = 0
    @State private var stageStart = Date()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let titles = ["Talk, and Monet types", "Choose how it hears you", "Say something"]
    private static let notes = [
        "Your Mac needs to allow two things first.",
        "Pick a speech model. It runs on this Mac, and you can switch any time.",
        "Click in the box, hold your key and talk.",
    ]

    var body: some View {
        HStack(spacing: 0) {
            stage.frame(width: 430)
            VStack(alignment: .leading, spacing: 0) {
                WindowDragArea().frame(height: 48)
                // Centred when it fits, scrolling when the window is short.
                GeometryReader { space in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            Text(Self.titles[step]).font(tokens.ui(30, weight: .bold)).tracking(-0.4).foregroundStyle(tokens.text)
                                .accessibilityAddTraits(.isHeader)
                            Text(Self.notes[step]).font(tokens.ui(14.5)).foregroundStyle(tokens.secondaryText)
                                .fixedSize(horizontal: false, vertical: true).padding(.top, 8).padding(.bottom, 26)
                            content
                        }
                        .id(step)
                        .transition(.opacity.combined(with: .offset(y: reduceMotion ? 0 : 12)))
                        .padding(2)
                        .frame(maxWidth: .infinity, minHeight: space.size.height, alignment: .leading)
                    }
                    .scrollIndicators(.never)
                }
                .padding(.bottom, 16)
                footer
            }
            .frame(maxWidth: 470)
            .padding(.horizontal, 40)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func go(to next: Int) {
        withAnimation(reduceMotion ? nil : Motion.standard) { step = next }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                ForEach(0..<3, id: \.self) { index in
                    Capsule(style: .circular).fill(index == step ? tokens.accent : tokens.strongBorder)
                        .frame(width: index == step ? 22 : 7, height: 7)
                }
            }
            .accessibilityElement()
            .accessibilityLabel("Step \(step + 1) of 3")
            Spacer()
            if step > 0 { Button("Back") { go(to: step - 1) }.buttonStyle(BlockButtonStyle(large: true)) }
            Button(step == 2 ? "Start using Monet" : "Continue") {
                if step == 2 { preferences.hasCompletedOnboarding = true } else { go(to: step + 1) }
            }
            .buttonStyle(BlockButtonStyle(solid: true, large: true))
            .keyboardShortcut(step == 2 ? nil : .defaultAction)
        }
        .padding(.bottom, 32)
    }

    // MARK: Stage

    /// The app icon's moss, with each step acted out on it.
    private var stage: some View {
        TimelineView(.animation(minimumInterval: 1 / 60, paused: reduceMotion)) { timeline in
            let time = reduceMotion ? WelcomeDemoFrame.still : max(0, timeline.date.timeIntervalSince(stageStart))
            GeometryReader { space in
                let scale = min(space.size.width / WelcomeDemoFrame.size.width, space.size.height / WelcomeDemoFrame.size.height)
                ZStack {
                    StageBackground(time: time)
                    Group {
                        switch step {
                        case 0: WelcomeDemoFrame(time: time, shortcut: preferences.hotkey)
                        case 1: ModelDemoFrame(time: time, entry: dictation.activeModel, others: starters)
                        default: PracticeStage(dictation: dictation, shortcut: preferences.hotkey, isListening: dictation.phase.isListening)
                        }
                    }
                    .scaleEffect(scale)
                    .frame(width: space.size.width, height: space.size.height)
                    .id(step)
                    .transition(.scale(scale: reduceMotion ? 1 : 0.92).combined(with: .opacity))
                }
            }
        }
        .clipped()
        .overlay(alignment: .top) { WindowDragArea().frame(height: 48) }
        .accessibilityElement()
        .accessibilityLabel("Hold the shortcut, speak, and let go. Your words are typed into the app you are using.")
    }

    @ViewBuilder private var content: some View {
        switch step {
        case 0:
            FormGroup {
                SettingRow("Microphone", detail: "Used only while you dictate or record a meeting.") {
                    granted(context.permissions.microphone, "Allow") { Task { await context.permissions.requestMicrophone() } }
                }
                SettingRow("Accessibility", detail: "Lets the shortcut work everywhere and lets Monet type for you.") {
                    granted(context.permissions.accessibility, "Open System Settings") {
                        AVPermissions.promptForAccessibility()
                        AVPermissions.openAccessibilitySettings()
                    }
                }
            }
        case 1:
            FormGroup { ForEach(starters) { entry in SettingRow(entry.shortName, detail: entry.plainSummary) { modelControl(entry) } } }
        default:
            VStack(alignment: .leading, spacing: 14) {
                FormGroup { SettingRow("Shortcut") { ShortcutRecorder(shortcut: $preferences.hotkey, hotkey: dictation.hotkey) } }
                TextEditor(text: $practice)
                    .font(tokens.ui(15)).foregroundStyle(tokens.text)
                    .scrollContentBackground(.hidden)
                    .focused($practising)
                    .padding(10)
                    .frame(height: 110)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(tokens.surface))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(practising ? tokens.accent : tokens.border))
                    .accessibilityLabel("Practice area")
                    .onAppear { practising = true }
                if let problem = dictation.problem { Text(problem).font(tokens.ui(13)).foregroundStyle(tokens.danger) }
            }
        }
    }

    @ViewBuilder private func granted(_ isGranted: Bool, _ title: String, action: @escaping () -> Void) -> some View {
        if isGranted {
            DoneLabel("Allowed")
        } else {
            Button(title, action: action).buttonStyle(BlockButtonStyle(small: true))
        }
    }

    @ViewBuilder private func modelControl(_ entry: ModelEntry) -> some View {
        let isActive = dictation.activeModel.id == entry.id
        switch models.state(for: entry) {
        case .installed:
            if isActive {
                DoneLabel(dictation.readiness == .loading ? "Loading" : "In use")
            } else {
                Button("Use") { preferences.dictationModelID = entry.id }.buttonStyle(BlockButtonStyle(small: true))
            }
        case .downloading(let info):
            ProgressLine(fraction: info.fraction).frame(width: 110)
            Button("Cancel") { models.cancel(entry) }.buttonStyle(LinkButtonStyle())
        case .notInstalled, .failed:
            Button("Download") {
                models.install(entry)
                preferences.dictationModelID = entry.id
            }.buttonStyle(BlockButtonStyle(small: true))
        }
    }
}
