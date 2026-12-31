import SwiftUI

/// What opens from the menu bar: start talking, grab what you just said, get out.
struct MenuBarPanel: View {
    struct Actions {
        var dictate: () -> Void
        var meeting: () -> Void
        var recover: () -> Void
        var open: (AppPage) -> Void
        var quit: () -> Void
    }

    let context: AppContext
    let actions: Actions
    @ObservedObject private var dictation: DictationController
    private let permissions: PermissionMonitor
    @ObservedObject private var preferences = Preferences.shared
    @ObservedObject private var store = SessionStore.shared
    @ObservedObject private var meeting = MeetingEngine.shared
    @Environment(\.colorScheme) private var colorScheme
    @State private var copied: UUID?

    init(context: AppContext, actions: Actions) {
        self.context = context
        self.actions = actions
        dictation = context.dictation
        permissions = context.permissions
    }

    private var tokens: ThemeTokens { ThemeTokens(isDark: colorScheme == .dark) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            VStack(spacing: 8) {
                dictateButton
                tile(meeting.isRecording ? .stop : .meetings, meeting.isRecording ? "Stop meeting" : "Record meeting", action: actions.meeting)
                if dictation.recoverable != nil {
                    Button("Recover last recording", action: actions.recover).buttonStyle(LinkButtonStyle())
                }
            }
            .padding(.horizontal, 14)
            recent
            Hairline()
            footer
        }
        .frame(width: 320)
        .background(tokens.background)
        .environment(\.tokens, tokens)
        .tint(tokens.accent)
    }

    private var header: some View {
        HStack(spacing: 10) {
            AppIconView().scaleEffect(30.0 / 1024).frame(width: 30, height: 30)
            VStack(alignment: .leading, spacing: 1) {
                Text("Monet").font(tokens.ui(14, weight: .bold)).foregroundStyle(tokens.text)
                HStack(spacing: 5) {
                    Circle().fill(status.color).frame(width: 6, height: 6)
                    Text(status.text).font(tokens.ui(11.5)).foregroundStyle(tokens.secondaryText)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(14)
    }

    private var status: (color: Color, text: String) {
        if !permissions.accessibility { return (tokens.danger, "Needs Accessibility access") }
        if dictation.phase.isListening { return (tokens.danger, "Listening") }
        switch dictation.readiness {
        case .ready: return (tokens.accent, "Ready")
        case .loading: return (tokens.subtleText, "Loading the model")
        case .needsDownload: return (tokens.danger, "No speech model yet")
        case .failed: return (tokens.danger, "The model didn’t load")
        }
    }

    private var dictateButton: some View {
        let listening = dictation.phase.isListening
        let needsModel = dictation.readiness == .needsDownload
        return Button { needsModel ? actions.open(.models) : actions.dictate() } label: {
            HStack(spacing: 10) {
                Icon(needsModel ? .download : (listening ? .stop : .mic), size: 17)
                Text(needsModel ? "Choose a model" : (listening ? "Stop" : "Start dictation")).font(tokens.ui(13.5, weight: .semibold))
                Spacer(minLength: 8)
                if !needsModel { Text(preferences.hotkey.displayName).font(tokens.ui(11.5, weight: .medium)).opacity(0.7) }
            }
            .foregroundStyle(listening ? Color(rgb: 0x3A1626) : tokens.onPaint)
            .shadow(color: listening ? .clear : tokens.paintShadow, radius: 1.5, y: 1)
            .padding(.horizontal, 16)
            .frame(height: 44)
            .background(Paint(listening ? .lily : tokens.primaryPaint()).clipShape(Capsule(style: .circular)))
        }
        .buttonStyle(PanelPress())
        .disabled(!needsModel && !(dictation.phase == .idle || listening))
    }

    private func tile(_ icon: IconName, _ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { tileFace(icon, title) }.buttonStyle(PanelPress())
    }

    private func tileFace(_ icon: IconName, _ title: String) -> some View {
        HStack(spacing: 7) {
            Icon(icon, size: 14).foregroundStyle(tokens.accent)
            Text(title).font(tokens.ui(12, weight: .medium)).foregroundStyle(tokens.text).lineLimit(1)
        }
        .padding(.horizontal, 11)
        .frame(maxWidth: .infinity)
        .frame(height: 34)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(tokens.surface))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(tokens.border))
        .contentShape(Rectangle())
    }

    @ViewBuilder private var recent: some View {
        let sessions = Array(store.sessions.filter { !$0.transcript.isEmpty }.prefix(3))
        if preferences.menuShowsRecent, !sessions.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                Text("Recent. Click to copy.").font(tokens.ui(11)).foregroundStyle(tokens.subtleText).padding(.horizontal, 10).padding(.bottom, 2)
                ForEach(sessions) { session in
                    ListRow(isSelected: false, action: { copy(session) }) {
                        HStack(spacing: 9) {
                            SessionMark(session: session, size: 20)
                            Text(session.preview).font(tokens.ui(12.5)).foregroundStyle(tokens.prose).lineLimit(1)
                            Spacer(minLength: 6)
                            DoneIcon(icon: .copy, isDone: copied == session.id, size: 14).foregroundStyle(copied == session.id ? tokens.accent : tokens.subtleText)
                        }
                        .frame(height: 34)
                    }
                    .accessibilityLabel("Copy: \(session.preview)")
                }
            }
            .padding(.horizontal, 6)
            .padding(.top, 14).padding(.bottom, 8)
        } else {
            Color.clear.frame(height: 14)
        }
    }

    private var footer: some View {
        HStack(spacing: 6) {
            Button("Open Monet") { actions.open(.home) }.buttonStyle(BlockButtonStyle(small: true))
            Spacer()
            IconButton(.settings, "Settings") { actions.open(.settings) }
            IconButton(.close, "Quit Monet", action: actions.quit)
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
    }

    private func copy(_ session: DictationSession) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(session.transcript, forType: .string)
        copied = session.id
        Task { try? await Task.sleep(for: .seconds(1.2)); if copied == session.id { copied = nil } }
    }
}

private struct PanelPress: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .opacity(isEnabled ? 1 : 0.4)
            .animation(Motion.press, value: configuration.isPressed)
    }
}
