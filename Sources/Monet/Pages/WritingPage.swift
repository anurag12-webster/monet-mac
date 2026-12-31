import SwiftUI
import UniformTypeIdentifiers

struct WritingPage: View {
    /// Lily, leaf, sky and haystack, one kept by each word.
    private static let pastels: [UInt32] = [0xFBDDE2, 0xDDEBD6, 0xDCE6F6, 0xFBEBC4]
    let context: AppContext
    @ObservedObject private var preferences = Preferences.shared
    @ObservedObject private var center = CleanUpCenter.shared
    @State private var sample = "um so i think we should uh meet on tuesday no wait wednesday at three thirty and i'm gonna bring two hundred stickers"
    @State private var word = ""
    @State private var find = ""
    @State private var replace = ""
    @State private var addedWord = false
    @State private var addedReplacement = false
    @Environment(\.tokens) private var tokens

    private var vocabulary: VocabularyStore { context.dictation.vocabulary }

    var body: some View {
        Page("Writing", note: "How your words look once they’re on the page.") {
            cleanUp
            dictionary
            voiceEdits
            MoreOptions("Advanced") {
                VStack(alignment: .leading, spacing: 24) {
                    replacements
                    if preferences.formattingEnabled {
                        apps
                        layout
                    }
                    FormGroup("Who cleans it up") {
                        ForEach(CleanUpEngine.allCases) { engine in EngineRow(engine: engine, center: center, preferences: preferences) }
                    }
                }
            }
        }
    }

    // MARK: Clean up

    /// The switch, the tone, and what they do to a real sentence.
    private var cleanUp: some View {
        FormGroup {
            ToggleRow("Clean up what I say", detail: "Takes out the ums and fixes punctuation.", isOn: $preferences.formattingEnabled)
            if preferences.formattingEnabled {
                SettingRow("Tone") {
                    Segments(options: FormatStyle.allCases.map { ($0, $0.title) }, selection: $preferences.formatStyle)
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                // Wraps, so the whole sentence can be read and edited.
                TextField("Type something to try", text: $sample, axis: .vertical)
                    .textFieldStyle(.plain).font(tokens.ui(13.5)).lineSpacing(3).foregroundStyle(tokens.secondaryText)
                    .padding(.horizontal, 12).padding(.vertical, 9)
                    .background(RoundedRectangle(cornerRadius: Radius.control, style: .continuous).fill(tokens.sunken))
                Text(RuleCleanUp.clean(sample, style: preferences.formatStyle, allowLists: preferences.allowLists, context: .general))
                    .font(tokens.ui(15)).lineSpacing(4).foregroundStyle(tokens.text)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            }
            .padding(.vertical, 14)
            .overlay(alignment: .top) { Hairline() }
        }
    }

    private var layout: some View {
        FormGroup("Layout") {
            ToggleRow("Turn spoken lists into lists", isOn: $preferences.allowLists)
            ToggleRow("Lay out emails in mail apps", isOn: $preferences.emailInMailApps)
        }
    }

    private var apps: some View {
        FormGroup("A tone for each app", note: "For example, relaxed in Slack and formal in Mail.") {
            ForEach(preferences.appStyles) { rule in
                SettingRow(rule.name) {
                    Picker2(label: "Tone in \(rule.name)", options: AppStyle.allCases.map { ($0, $0.title) }, selection: Binding(
                        get: { rule.style },
                        set: { style in
                            guard let index = preferences.appStyles.firstIndex(where: { $0.id == rule.id }) else { return }
                            preferences.appStyles[index].style = style
                        }
                    ))
                    IconButton(.close, "Remove \(rule.name)") { preferences.appStyles.removeAll { $0.id == rule.id } }
                }
            }
            let suggestions = AppStyleSuggestions.available(excluding: preferences.appStyles)
            HStack(spacing: 8) {
                Button("Add an app", action: pickApp)
                if !suggestions.isEmpty {
                    Button("Add suggestions for \(suggestions.count) installed \(suggestions.count == 1 ? "app" : "apps")") { preferences.appStyles += suggestions }
                }
            }
            .buttonStyle(BlockButtonStyle(small: true))
            .padding(.vertical, 14)
        }
    }

    private func pickApp() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        guard panel.runModal() == .OK, let url = panel.url, let id = Bundle(url: url)?.bundleIdentifier,
              !preferences.appStyles.contains(where: { $0.bundleID == id }) else { return }
        preferences.appStyles.append(AppStyleRule(bundleID: id, name: AppStyleSuggestions.appName(at: url), style: AppStyle(preferences.formatStyle)))
    }

    // MARK: Voice edits

    private var voiceEdits: some View {
        FormGroup {
            ToggleRow("Edit by voice", detail: "Select text anywhere, hold a second shortcut and say what to change.", isOn: Binding(
                get: { preferences.editShortcut != nil },
                set: { preferences.editShortcut = $0 ? .suggestedEdit(avoiding: preferences.hotkey) : nil }
            ))
            if let shortcut = preferences.editShortcut {
                SettingRow("Shortcut", detail: shortcut == preferences.hotkey ? "This is also your dictation shortcut. Pick another." : nil) {
                    ShortcutRecorder(shortcut: Binding(get: { preferences.editShortcut ?? shortcut }, set: { preferences.editShortcut = $0 }), hotkey: context.dictation.hotkey)
                }
                SettingRow("Model", detail: center.voiceEditEngine == nil
                    ? "Connect ChatGPT, Claude or Gemini under Advanced first. Your selection and instruction are sent to it."
                    : "Your selection and instruction are sent to \(center.voiceEditEngine!.title).") {
                    Picker2(label: "Voice edit model", options: [(nil, "Automatic")] + CleanUpEngine.allCases.filter(\.supportsVoiceEdits).map { (Optional($0), $0.title) }, selection: $preferences.editEngine)
                }
            }
        }
    }

    // MARK: Vocabulary

    private var dictionary: some View {
        FormGroup("Your words", note: "Names and terms for Apple Speech to listen for. Press Return to add one.") {
            FlowLayout(spacing: 6) {
                ForEach(vocabulary.words, id: \.self) { item in
                    Button { vocabulary.removeWord(item) } label: {
                        HStack(spacing: 6) { Text(item); Icon(.close, size: 9).opacity(0.6) }
                            .font(tokens.ui(12.5, weight: .medium)).foregroundStyle(tokens.text)
                            .padding(.horizontal, 10).frame(height: 28)
                            .background(Capsule(style: .circular).fill(Color(rgb: Self.pastels[item.unicodeScalars.reduce(0) { $0 + Int($1.value) } % 4]).opacity(tokens.isDark ? 0.18 : 1)))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Remove \(item)")
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
                }
                HStack(spacing: 6) {
                    DoneIcon(icon: .plus, isDone: addedWord, size: 13).foregroundStyle(tokens.accent)
                    TextField("Add a name or term", text: $word)
                        .textFieldStyle(.plain).font(tokens.ui(13)).foregroundStyle(tokens.text)
                        .frame(width: 190)
                        .onSubmit(addWord)
                }
                .frame(height: 28).padding(.horizontal, 4)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 14)
            .animation(Motion.press, value: vocabulary.words)
        }
    }

    private var replacements: some View {
        FormGroup("Replacements", note: "Applied to what every model hears.") {
            HStack(spacing: 8) {
                Field(prompt: "When I say", text: $find)
                Field(prompt: "Write", text: $replace, onSubmit: addReplacement)
                addButton(action: addReplacement, isEmpty: find.trimmingCharacters(in: .whitespaces).isEmpty, added: addedReplacement)
            }
            .padding(.vertical, 14)
            ForEach(vocabulary.replacements) { item in
                SettingRow(item.find, detail: item.replace.isEmpty ? "Removed" : "Becomes \(item.replace)") {
                    IconButton(.close, "Remove \(item.find)") { vocabulary.removeReplacement(item) }
                }
            }
        }
    }

    /// Answers with a tick, the way Copy does.
    private func addButton(action: @escaping () -> Void, isEmpty: Bool, added: Bool) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                DoneIcon(icon: .plus, isDone: added, size: 13)
                Text(added ? "Added" : "Add")
            }
        }
        .buttonStyle(BlockButtonStyle(small: true))
        .disabled(isEmpty && !added)
    }

    private func flash(_ flag: Binding<Bool>) {
        flag.wrappedValue = true
        Task { try? await Task.sleep(for: .seconds(1.2)); flag.wrappedValue = false }
    }

    private func addWord() {
        guard !word.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        vocabulary.addWord(word); word = ""; flash($addedWord)
    }

    private func addReplacement() {
        guard !find.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        vocabulary.addReplacement(find: find, replace: replace); find = ""; replace = ""; flash($addedReplacement)
    }
}

private struct EngineRow: View {
    let engine: CleanUpEngine
    @ObservedObject var center: CleanUpCenter
    @ObservedObject var preferences: Preferences
    @State private var key = ""
    @State private var isAddingKey = false
    @Environment(\.tokens) private var tokens

    private var isOn: Bool { preferences.formattingEnabled && preferences.cleanUpEngine == engine }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingRow(engine.title, detail: detail) { HStack(spacing: 10) { control } }
            if isAddingKey, let account = center.keyAccount(for: engine), !account.hasKey {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Field(prompt: account.provider.keyPlaceholder, text: $key, isSecret: true) { account.save(key, turnOnFor: engine) }
                        Button(account.isVerifying ? "Checking" : "Save key") { account.save(key, turnOnFor: engine) }
                            .buttonStyle(BlockButtonStyle(small: true)).disabled(key.isEmpty || account.isVerifying)
                    }
                    if let error = account.error { Text(error).font(tokens.ui(12.5)).foregroundStyle(tokens.danger) }
                    Button("Get a key from \(account.provider.name)") { NSWorkspace.shared.open(account.provider.consoleURL) }.buttonStyle(LinkButtonStyle())
                }
                .padding(.vertical, 12)
            }
        }
    }

    private var detail: String {
        switch engine {
        case .instant: return "Rules on this Mac. No download, no wait. English only."
        case .s1Mini:
            if case .failed(let message) = center.s1State { return message }
            return "A small model by \(FormatterModel.author) that runs on this Mac. \(FormatterModel.downloadSize) download, English only."
        case .chatGPT:
            if case .failed(let message) = center.chatGPT.status { return message }
            return center.chatGPT.isSignedIn ? "Uses your ChatGPT plan. Transcripts are sent to OpenAI." : "Sign in with your ChatGPT plan. Transcripts are sent to OpenAI."
        case .claude, .gemini:
            return "Uses your own API key, kept in the Keychain. Transcripts are sent to \(engine.vendor)."
        }
    }

    @ViewBuilder private var control: some View {
        switch engine {
        case .instant: use
        case .s1Mini:
            switch center.s1State {
            case .installed:
                Button("Remove") { center.removeS1() }.buttonStyle(LinkButtonStyle(danger: true))
                use
            case .downloading(let fraction):
                ProgressLine(fraction: fraction).frame(width: 90)
                Button("Cancel") { center.cancelS1Download() }.buttonStyle(LinkButtonStyle())
            case .notInstalled, .failed:
                Button("Download") { center.downloadS1() }.buttonStyle(BlockButtonStyle(small: true))
            }
        case .chatGPT:
            switch center.chatGPT.status {
            case .signedIn:
                let models = center.chatGPT.models
                if !models.isEmpty {
                    Picker2(label: "ChatGPT model", options: [(nil, "Automatic")] + models.map { (Optional($0.slug), $0.displayName) }, selection: $preferences.chatGPTModel)
                }
                Button("Sign out") { center.chatGPT.signOut() }.buttonStyle(LinkButtonStyle(danger: true))
                use
            case .signingIn:
                Text("Finish in your browser").font(tokens.ui(12.5)).foregroundStyle(tokens.subtleText)
                Button("Cancel") { center.chatGPT.cancelSignIn() }.buttonStyle(LinkButtonStyle())
            case .signedOut, .failed:
                Button("Sign in") { center.chatGPT.signIn() }.buttonStyle(BlockButtonStyle(small: true))
            }
        case .claude, .gemini:
            if let account = center.keyAccount(for: engine) {
                if account.hasKey {
                    Picker2(label: "\(engine.title) model", options: account.provider.models.map { ($0.id, $0.name) }, selection: modelBinding(account.provider))
                    Button("Remove key") { account.removeKey() }.buttonStyle(LinkButtonStyle(danger: true))
                    use
                } else {
                    Button(isAddingKey ? "Close" : "Add key") { isAddingKey.toggle() }.buttonStyle(BlockButtonStyle(small: true))
                }
            }
        }
    }

    private func modelBinding(_ provider: KeyProvider) -> Binding<String> {
        Binding(
            get: { provider.resolvedModel(preferred: engine == .claude ? preferences.claudeModel : preferences.geminiModel).id },
            set: { if engine == .claude { preferences.claudeModel = $0 } else { preferences.geminiModel = $0 } }
        )
    }

    @ViewBuilder private var use: some View {
        if isOn {
            DoneLabel("In use")
        } else {
            Button("Use") { preferences.useCleanUp(engine) }.buttonStyle(BlockButtonStyle(small: true))
        }
    }
}
