import SwiftUI

enum AppPage: String, CaseIterable, Identifiable {
    case home, history, meetings, writing, models, settings

    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var icon: IconName { IconName(rawValue: rawValue) ?? .home }
}

@MainActor
final class Router: ObservableObject {
    @Published var page: AppPage = .home
    /// The recording open in History.
    @Published var session: UUID?
    /// The pane open in Settings.
    @Published var settingsTab = SettingsPage.Tab.general
}

/// Everything the windows need, handed over once.
@MainActor
struct AppContext {
    let router: Router
    let dictation: DictationController
    let hud: HUDController
    let permissions: PermissionMonitor
}

struct RootView: View {
    let context: AppContext
    @ObservedObject var router: Router
    @ObservedObject var preferences = Preferences.shared
    @Environment(\.colorScheme) private var colorScheme

    init(context: AppContext) {
        self.context = context
        router = context.router
    }

    var body: some View {
        let tokens = ThemeTokens(isDark: colorScheme == .dark)
        Group {
            if preferences.hasCompletedOnboarding {
                HStack(spacing: 0) {
                    Sidebar(context: context)
                    VerticalHairline()
                    // Pages swap at once: fading would draw two screens on top of each other.
                    page
                        .surfaces()
                        .id(router.page)
                        // A page takes the room there is; it can never push the sidebar off.
                        .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .clipped()
                        .environment(\.sidebarIsCollapsed, preferences.sidebarCollapsed)
                }
                // Beside the window's buttons, and it stays there.
                .overlay(alignment: .topLeading) { SidebarToggle().padding(.leading, 78) }
            } else {
                WelcomePage(context: context)
            }
        }
        .background(tokens.background)
        .environment(\.tokens, tokens)
        .tint(tokens.accent)
        .ignoresSafeArea()
        .frame(minWidth: 940, minHeight: 580)
    }

    @ViewBuilder private var page: some View {
        switch router.page {
        case .home: HomePage(context: context)
        case .history: HistoryPage(context: context)
        case .models: ModelsPage(context: context)
        case .meetings: MeetingsPage(context: context)
        case .writing: WritingPage(context: context)
        case .settings: SettingsPage(context: context)
        }
    }
}

private struct SidebarToggle: View {
    @ObservedObject private var preferences = Preferences.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        IconButton(.sidebar, preferences.sidebarCollapsed ? "Show sidebar labels" : "Collapse sidebar") {
            withAnimation(reduceMotion ? nil : Motion.quick) { preferences.sidebarCollapsed.toggle() }
        }
        .keyboardShortcut("\\", modifiers: .command)
    }
}

private struct SidebarCollapsedKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// Pane titles step aside for the toggle when the sidebar is narrow.
    var sidebarIsCollapsed: Bool {
        get { self[SidebarCollapsedKey.self] }
        set { self[SidebarCollapsedKey.self] = newValue }
    }
}

private struct Sidebar: View {
    let context: AppContext
    @ObservedObject private var router: Router
    @ObservedObject private var meeting = MeetingEngine.shared
    @ObservedObject private var preferences = Preferences.shared
    @Environment(\.tokens) private var tokens
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var selection

    init(context: AppContext) {
        self.context = context
        router = context.router
    }

    private var isCollapsed: Bool { preferences.sidebarCollapsed }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Room for the traffic lights.
            WindowDragArea().frame(height: Metrics.bar - 4)
            brand
            group([.home, .history, .meetings])
            Hairline().padding(.horizontal, 10).padding(.vertical, 10)
            group([.writing, .models])
            WindowDragArea()
            row(.settings)
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 12)
        // Only the selection moves; the page beside it does not animate.
        .animation(reduceMotion ? nil : Motion.standard, value: router.page)
        .frame(width: isCollapsed ? Metrics.sidebarCollapsed : Metrics.sidebar)
        .background {
            ZStack {
                Water(dark: tokens.isDark)
                LinearGradient(stops: [.init(color: tokens.sidebar, location: 0.42),
                                       .init(color: tokens.sidebar.opacity(tokens.isDark ? 0.8 : 0.86), location: 0.68),
                                       .init(color: tokens.sidebar.opacity(tokens.isDark ? 0.35 : 0.3), location: 1)],
                               startPoint: .top, endPoint: .bottom)
            }
        }
    }

    private var brand: some View {
        HStack(spacing: 10) {
            AppIconView().scaleEffect(34.0 / 1024).frame(width: 34, height: 34)
                // The tile sits inside the icon grid's margin, so pull it flush.
                .padding(-3)
            if !isCollapsed {
                Text("Monet").font(tokens.ui(16, weight: .bold)).tracking(-0.3).foregroundStyle(tokens.text).fixedSize()
            }
        }
        .padding(.horizontal, isCollapsed ? 0 : 8)
        .frame(maxWidth: .infinity, alignment: isCollapsed ? .center : .leading)
        .frame(height: 32)
        .padding(.bottom, 14)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Monet")
    }

    private func group(_ pages: [AppPage]) -> some View {
        VStack(spacing: 2) { ForEach(pages) { row($0) } }
    }

    private func row(_ page: AppPage) -> some View {
        SidebarRow(page: page, current: router.page, isCollapsed: isCollapsed, namespace: selection, badge: badge(page)) { router.page = $0 }
    }

    private func badge(_ page: AppPage) -> String? {
        page == .meetings && meeting.isRecording ? Formatters.clock(meeting.elapsed) : nil
    }
}

private struct SidebarRow: View {
    let page: AppPage
    let current: AppPage
    let isCollapsed: Bool
    let namespace: Namespace.ID
    let badge: String?
    let action: (AppPage) -> Void
    @Environment(\.tokens) private var tokens
    @State private var hovering = false

    private var isSelected: Bool { page == current }

    var body: some View {
        Button { action(page) } label: {
            HStack(spacing: 10) {
                Icon(page.icon, size: 19, tinted: isSelected).foregroundStyle(isSelected ? tokens.accent : tokens.secondaryText)
                    .modifier(Pop(trigger: isSelected))
                    .overlay(alignment: .topTrailing) {
                        if isCollapsed, badge != nil { Circle().fill(tokens.danger).frame(width: 6, height: 6).offset(x: 3, y: -2) }
                    }
                if !isCollapsed {
                    Text(page.title).font(tokens.ui(13.5, weight: isSelected ? .semibold : .regular))
                        .foregroundStyle(isSelected ? tokens.text : tokens.prose).fixedSize()
                    Spacer(minLength: 0)
                    if let badge { Text(badge).font(tokens.ui(11, weight: .semibold)).foregroundStyle(tokens.danger) }
                }
            }
            .padding(.horizontal, isCollapsed ? 0 : 10)
            .frame(maxWidth: .infinity, alignment: isCollapsed ? .center : .leading)
            .frame(height: 34)
            .background {
                if isSelected {
                    Paint(.sky).clipShape(RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
                        .opacity(tokens.isDark ? 0.24 : 0.6)
                        .overlay(alignment: .trailing) {
                            if !isCollapsed, badge == nil {
                                Lily(size: 20).bob(when: isSelected).padding(.trailing, 8)
                            }
                        }
                        .matchedGeometryEffect(id: "selection", in: namespace)
                } else {
                    Wash(shown: hovering)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(RowPress())
        .onHover { hovering = $0 }
        .help(isCollapsed ? page.title : "")
        .accessibilityLabel(page.title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
