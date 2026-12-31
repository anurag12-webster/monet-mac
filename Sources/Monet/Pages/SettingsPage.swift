import SwiftUI
import UniformTypeIdentifiers

struct SettingsPage: View {
    let context: AppContext
    @ObservedObject private var router: Router
    @ObservedObject var preferences = Preferences.shared
    @ObservedObject private var sounds = SoundLibrary.shared
    @ObservedObject private var store = SessionStore.shared
    // These ask the system, which takes long enough to stall a click, so they
    // are filled in after the page is on screen.
    @State private var devices: [InputDevice] = []
    @State private var opensAtLogin = false
    @State private var token = ""
    @State private var hasToken = false
    @StateObject private var specimen = HUDModel.sample()
    @Environment(\.tokens) private var tokens
    @Namespace private var pill

    enum Tab: String, CaseIterable {
        case general, dictation, indicator, sounds, privacy, about

        var icon: IconName { self == .general ? .settings : IconName(rawValue: rawValue) ?? .settings }

        var note: String {
            switch self {
            case .general: "How Monet sits on your Mac."
            case .dictation: "The keys, the microphone and how text is typed."
            case .indicator: "The sign on screen that Monet is listening."
            case .sounds: "What you hear when it starts and stops."
            case .privacy: "What is kept, and for how long."
            case .about: "Version, licences and help."
            }
        }
    }

    init(context: AppContext) {
        self.context = context
        router = context.router
    }

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                PaneBar("Settings", isPage: true) {}
                VStack(spacing: 2) {
                    ForEach(Tab.allCases, id: \.self) { item in tabRow(item) }
                }
                .padding(.horizontal, 8)
                Spacer(minLength: 0)
            }
            .frame(width: 196)
            VerticalHairline()
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(router.settingsTab.rawValue.capitalized).font(tokens.titleFont).foregroundStyle(tokens.text).accessibilityAddTraits(.isHeader)
                        Text(router.settingsTab.note).font(tokens.bodyFont).foregroundStyle(tokens.secondaryText)
                    }
                    switch router.settingsTab {
                    case .general:
                        app
                        permissions
                    case .dictation:
                        shortcut
                        microphone
                        typing
                    case .indicator: display
                    case .sounds: soundSection
                    case .privacy:
                        privacy
                        accounts
                    case .about: about
                    }
                }
                .frame(maxWidth: 600, alignment: .leading)
                .padding(.horizontal, 32).padding(.top, 40).padding(.bottom, 40)
                .frame(maxWidth: .infinity)
                .id(router.settingsTab)
                .transition(.opacity)
            }
            .overlay(alignment: .top) { WindowDragArea().frame(height: 36) }
        }
        .task(id: router.settingsTab) { await loadSystemState() }
    }

    private func tabRow(_ item: Tab) -> some View {
        let isOn = router.settingsTab == item
        return Button { withAnimation(Motion.standard) { router.settingsTab = item } } label: {
            HStack(spacing: 9) {
                Icon(item.icon, size: 15).foregroundStyle(isOn ? tokens.accent : tokens.secondaryText).frame(width: 18)
                Text(item.rawValue.capitalized).font(tokens.ui(13, weight: .medium)).foregroundStyle(isOn ? tokens.text : tokens.prose)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background {
                if isOn { Paint(.sky).clipShape(RoundedRectangle(cornerRadius: Radius.control, style: .continuous)).opacity(tokens.isDark ? 0.24 : 0.6).matchedGeometryEffect(id: "tab", in: pill) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func loadSystemState() async {
        let state = await Task.detached(priority: .userInitiated) {
            (AudioDeviceManager.inputDevices(), LoginItem.isEnabled, HubAPI.token != nil)
        }.value
        (devices, opensAtLogin, hasToken) = state
    }

    // MARK: Dictation

    private var shortcut: some View {
        FormGroup("Shortcut") {
            SettingRow("Dictate", detail: preferences.hotkey.usesFnKey ? "If fn opens emoji or switches keyboards, set the 🌐 key to do nothing in Keyboard settings." : nil) {
                ShortcutRecorder(shortcut: $preferences.hotkey, hotkey: context.dictation.hotkey)
            }
            SettingRow("How it works", detail: preferences.activationMode.detail) {
                Segments(options: ActivationMode.allCases.map { ($0, $0.title) }, selection: $preferences.activationMode)
            }
            ToggleRow("Escape cancels", detail: "Longer recordings can still be recovered from Home.", isOn: $preferences.escapeToCancel)
        }
    }

    private var microphone: some View {
        FormGroup("Microphone") {
            SettingRow("Input") {
                Picker2(label: "Input", options: [(nil, "System default")] + devices.map { (Optional($0.uid), $0.name) }, selection: $preferences.inputDeviceUID)
            }
            SettingRow("Language", detail: "Moonshine only hears English. TinyASR listens for one language at a time, so choose it here.") {
                Picker2(label: "Language", options: Self.languages, selection: $preferences.language)
            }
        }
    }

    static let languages: [(String?, String)] = [(nil, "Automatic")] + Set(TinyPack.all.flatMap(\.languages))
        .map { ($0, Locale.current.localizedString(forLanguageCode: $0)?.localizedCapitalized ?? $0) }
        .sorted { $0.1 < $1.1 }

    @ViewBuilder private var typing: some View {
        FormGroup("Typing") {
            ToggleRow("Type while I talk", detail: preferences.formattingEnabled ? "Off while Clean up is on, because it needs the whole thought." : nil, isOn: $preferences.typeAsYouSpeak)
        }
        MoreOptions("More typing options") {
            FormGroup {
                SettingRow("Write text every", detail: "For models that write every few seconds. Longer is more accurate.") {
                    Segments(options: [(2, "2s"), (4, "4s"), (6, "6s"), (10, "10s")], selection: $preferences.chunkCommitSeconds)
                }
                ToggleRow("Add a space after the text", isOn: $preferences.addTrailingSpace)
                ToggleRow("Put my clipboard back afterwards", isOn: $preferences.restoreClipboard)
            }
        }
    }

    // MARK: Indicator

    @ViewBuilder private var display: some View {
        FormGroup {
            ToggleRow("Show the indicator", isOn: $preferences.hudEnabled)
        }
        if preferences.hudEnabled {
            HStack(spacing: 12) { ForEach(HUDStyle.allCases) { styleTile($0) } }
            FormGroup {
                SettingRow("Size") { Segments(options: HUDSize.allCases.map { ($0, $0.title) }, selection: $preferences.hudSize) }
                if !preferences.hudStyle.isNotchAnchored {
                    SettingRow("Position") {
                        Picker2(label: "Position", options: HUDPosition.allCases.map { ($0, $0.title.capitalizedFirstOnly) }, selection: $preferences.hudPosition)
                    }
                }
                SettingRow("Colour") {
                    if !preferences.hudUsesThemeAccent {
                        ColorPicker("Colour", selection: Binding(
                            get: { Color(nsColor: NSColor(hex: preferences.hudAccentHex) ?? .systemGreen) },
                            set: { preferences.hudAccentHex = NSColor($0).hexString }
                        ), supportsOpacity: false).labelsHidden()
                    }
                    Segments(options: [(true, "Pond"), (false, "Custom")], selection: $preferences.hudUsesThemeAccent)
                }
                ToggleRow("Show my words as I speak", isOn: $preferences.hudShowsTranscript)
                if preferences.hudStyle == .notchIsland {
                    ToggleRow("Glow around the notch", isOn: $preferences.hudNotchGlow)
                }
            }
            Button { context.hud.preview() } label: {
                HStack(spacing: 7) { Icon(.play, size: 12); Text("Preview on screen") }
            }
            .buttonStyle(BlockButtonStyle())
        }
    }

    private func styleTile(_ style: HUDStyle) -> some View {
        let isOn = preferences.hudStyle == style
        return Button { withAnimation(Motion.standard) { preferences.hudStyle = style } } label: {
            VStack(spacing: 8) {
                // A small desktop with the real indicator on it.
                // Overlaid, so a wide indicator can't stretch its tile.
                Water(dark: tokens.isDark, anchor: .top)
                .overlay(alignment: style.isNotchAnchored ? .top : .center) { specimenFace(style).fixedSize() }
                .frame(height: 92)
                .frame(maxWidth: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
                .allowsHitTesting(false)
                VStack(spacing: 1) {
                    Text(style.title).font(tokens.ui(12.5, weight: .semibold)).foregroundStyle(tokens.text)
                    Text(style.subtitle).font(tokens.ui(11)).foregroundStyle(tokens.subtleText).lineLimit(1).minimumScaleFactor(0.85)
                }
            }
            .padding(8)
            .padding(.bottom, 2)
            .background(RoundedRectangle(cornerRadius: Radius.card, style: .continuous).fill(tokens.surface))
            .overlay(RoundedRectangle(cornerRadius: Radius.card, style: .continuous).strokeBorder(isOn ? tokens.accent : tokens.border, lineWidth: isOn ? 2 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(style.title). \(style.subtitle)")
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    @ViewBuilder private func specimenFace(_ style: HUDStyle) -> some View {
        let face = IndicatorFace(style: style, model: specimen, preferences: preferences, notch: CGRect(x: 0, y: 0, width: 70, height: 30), scale: 1)
        switch style {
        case .notchIsland: face.scaleEffect(0.78, anchor: .top)
        case .pill: face.scaleEffect(0.62)
        }
    }

    // MARK: Sounds

    @ViewBuilder private var soundSection: some View {
        FormGroup {
            ToggleRow("Play sounds", isOn: $preferences.soundsEnabled)
            if preferences.soundsEnabled {
                SettingRow("Volume") {
                    Icon(.sounds, size: 14).foregroundStyle(tokens.subtleText)
                    Slider(value: $preferences.soundVolume, in: 0...1) { editing in
                        if !editing { SoundPlayer.play(.start, preferences: preferences) }
                    }
                    .frame(width: 180).accessibilityLabel("Volume")
                }
            }
        }
        if preferences.soundsEnabled {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                ForEach(SoundTheme.allCases) { themeTile($0) }
            }
            MoreOptions("Choose each sound yourself") {
                FormGroup {
                    cue("Start", $preferences.startSoundID)
                    cue("Finish", $preferences.stopSoundID)
                    cue("Problem", $preferences.errorSoundID)
                    HStack(spacing: 8) {
                        Button("Import a sound", action: importSound)
                        Button("Show my sounds") { NSWorkspace.shared.open(sounds.soundsDirectory) }
                    }
                    .buttonStyle(BlockButtonStyle(small: true))
                    .padding(.vertical, 12)
                }
            }
        }
    }

    private func themeTile(_ theme: SoundTheme) -> some View {
        let isOn = preferences.soundTheme == theme
        return Button {
            withAnimation(Motion.quick) { preferences.apply(theme) }
            audition(theme)
        } label: {
            HStack(spacing: 12) {
                Icon(isOn ? .sounds : .play, size: 14)
                    .foregroundStyle(isOn ? tokens.onPaint : tokens.accent)
                    .frame(width: 34, height: 34)
                    .background {
                        if isOn { Paint(tokens.primaryPaint()).clipShape(Circle()) } else { Circle().fill(tokens.accentSoft) }
                    }
                VStack(alignment: .leading, spacing: 2) {
                    Text(theme.title).font(tokens.ui(13.5, weight: .semibold)).foregroundStyle(tokens.text)
                    Text(theme.detail).font(tokens.ui(11.5)).foregroundStyle(tokens.subtleText)
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: Radius.card, style: .continuous).fill(tokens.surface))
            .overlay(RoundedRectangle(cornerRadius: Radius.card, style: .continuous).strokeBorder(isOn ? tokens.accent : tokens.border, lineWidth: isOn ? 2 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    /// Start, then finish, as a dictation would sound.
    private func audition(_ theme: SoundTheme) {
        let volume = Float(preferences.soundVolume)
        sounds.play(.parse(theme.start), volume: volume)
        Task {
            try? await Task.sleep(for: .milliseconds(550))
            sounds.play(.parse(theme.stop), volume: volume)
        }
    }

    private func cue(_ title: String, _ selection: Binding<String>) -> some View {
        SettingRow(title) {
            IconButton(.play, "Play the \(title.lowercased()) sound") { sounds.play(.parse(selection.wrappedValue), volume: Float(preferences.soundVolume)) }
            Picker2(label: "\(title) sound", options: sounds.allAssets.map { ($0.id, $0.displayName) }, selection: selection)
        }
    }

    private func importSound() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.audio]
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        panel.urls.forEach { sounds.importSound(from: $0) }
    }

    // MARK: Privacy

    private var privacy: some View {
        FormGroup(note: "Speech is always transcribed on this Mac.") {
            ToggleRow("Keep recordings", detail: "Needed to play or transcribe a dictation again.", isOn: $preferences.recordingEnabled)
            if preferences.recordingEnabled {
                SettingRow("Delete recordings after") {
                    Picker2(label: "Delete recordings after", options: [(7, "7 days"), (30, "30 days"), (90, "90 days"), (0, "Never")], selection: $preferences.recordingRetentionDays)
                }
            }
            ToggleRow("Keep transcripts", detail: "Off, history only counts words.", isOn: $preferences.keepTranscripts)
            SettingRow("Saved history", detail: "\(store.sessions.count) \(store.sessions.count == 1 ? "entry" : "entries")") {
                Button("Show in Finder") { NSWorkspace.shared.open(store.recordingsDirectory) }.buttonStyle(BlockButtonStyle(small: true))
            }
        }
    }

    private var accounts: some View {
        MoreOptions("Hugging Face account") {
            FormGroup {
                SettingRow("Hugging Face token", detail: "Only for models that ask you to accept terms. Kept in the Keychain.") {
                    if hasToken {
                        Button("Remove") { APIKeyKeychain.delete(service: HubAPI.tokenService); hasToken = false }.buttonStyle(LinkButtonStyle(danger: true))
                    } else {
                        Field(prompt: "hf_…", text: $token, isSecret: true, onSubmit: saveToken).frame(width: 190)
                        Button("Save", action: saveToken).buttonStyle(BlockButtonStyle(small: true)).disabled(token.isEmpty)
                    }
                }
            }
        }
    }

    // MARK: General

    private var app: some View {
        FormGroup {
            SettingRow("Appearance") { Segments(options: Appearance.allCases.map { ($0, $0.title) }, selection: $preferences.appearance) }
            ToggleRow("Show in the Dock", detail: "Off, Monet lives in the menu bar.", isOn: $preferences.showsInDock)
            ToggleRow("Show recent dictations in the menu bar", detail: "Lets you copy your last three. Anyone looking at your screen can read them.", isOn: $preferences.menuShowsRecent)
            ToggleRow("Open at login", isOn: Binding(get: { opensAtLogin }, set: { wanted in
                // Move the switch first; asking macOS takes long enough to stall it.
                opensAtLogin = wanted
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                    LoginItem.set(wanted)
                    opensAtLogin = LoginItem.isEnabled
                }
            }))
        }
    }

    private var permissions: some View {
        FormGroup("Access") {
            permission("Microphone access", granted: context.permissions.microphone, open: AVPermissions.openMicrophoneSettings)
            permission("Accessibility access", granted: context.permissions.accessibility, open: AVPermissions.openAccessibilitySettings)
        }
    }

    private func permission(_ title: String, granted: Bool, open: @escaping () -> Void) -> some View {
        SettingRow(title) {
            if granted {
                DoneLabel("Allowed")
            } else {
                Button("Open System Settings", action: open).buttonStyle(BlockButtonStyle(small: true))
            }
        }
    }

    private func saveToken() {
        APIKeyKeychain.save(token.trimmingCharacters(in: .whitespacesAndNewlines), service: HubAPI.tokenService)
        token = ""
        hasToken = HubAPI.token != nil
    }

    // MARK: About

    private var about: some View {
        FormGroup {
            HStack(spacing: 14) {
                AppIconView().scaleEffect(56.0 / 1024).frame(width: 56, height: 56)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Monet \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")")
                        .font(tokens.ui(15, weight: .bold)).foregroundStyle(tokens.text)
                    Text("Dictation that runs on this Mac.").font(tokens.smallFont).foregroundStyle(tokens.secondaryText)
                }
            }
            .padding(.vertical, 16)
            SettingRow("Open-source licences") {
                Button("Open") { if let url = Bundle.main.url(forResource: "THIRD_PARTY_NOTICES", withExtension: "md") { NSWorkspace.shared.open(url) } }.buttonStyle(BlockButtonStyle(small: true))
            }
            SettingRow("Log", detail: "Useful when something goes wrong.") {
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([AppLogger.fileURL]) }.buttonStyle(BlockButtonStyle(small: true))
            }
            SettingRow("Welcome steps") {
                Button("Show again") { preferences.hasCompletedOnboarding = false }.buttonStyle(BlockButtonStyle(small: true))
            }
        }
    }
}

private extension String {
    /// "Bottom Center" → "Bottom center".
    var capitalizedFirstOnly: String { prefix(1).uppercased() + dropFirst().lowercased() }
}
