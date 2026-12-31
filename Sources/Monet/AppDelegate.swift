import AppKit
import Combine
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate, NSMenuItemValidation {
    private let preferences = Preferences.shared
    private let store = SessionStore.shared
    private let hud = HUDController()
    private let router = Router()
    private let permissions = PermissionMonitor()
    private(set) lazy var dictation = DictationController(hud: hud)
    private var window: NSWindow?
    private var statusItem: NSStatusItem?
    private var panel: NSPopover?
    private var clickOutside: Any?
    private var cancellables: Set<AnyCancellable> = []

    var context: AppContext { AppContext(router: router, dictation: dictation, hud: hud, permissions: permissions) }

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppFonts.register()
        AppLogger.startSession()
        AppLogger.log("application launched")
        NSApp.appearance = preferences.appearance.nsAppearance
        ModelStore.shared.refreshAll()

        if DeveloperTools.isRequested {
            DeveloperTools.run(context)
            return
        }

        NSApp.mainMenu = MainMenu.build(for: self)
        configureStatusItem()
        MeetingEngine.shared.attach(hud: hud)
        observe()

        permissions.onAccessibilityGranted = { [weak self] in self?.dictation.hotkey.start() }
        permissions.beginWatching(self)
        if permissions.accessibility { dictation.hotkey.start() }

        store.pruneRecordings(olderThanDays: preferences.recordingRetentionDays)
        store.adoptOrphanRecordings()
        dictation.prepare()
        HubCatalog.shared.refreshIfStale()
        showWindow()
    }

    func applicationWillTerminate(_ notification: Notification) {
        if !DeveloperTools.isRequested { dictation.shutdown() }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows { showWindow() }
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    private func observe() {
        // @Published fires before the value lands, so each of these hops once.
        preferences.$appearance.dropFirst().receive(on: RunLoop.main)
            .sink { NSApp.appearance = $0.nsAppearance }.store(in: &cancellables)
        // After the switch has finished moving: changing this stalls the window.
        preferences.$showsInDock.dropFirst().delay(for: .milliseconds(400), scheduler: RunLoop.main).sink { shows in
            NSApp.setActivationPolicy(shows ? .regular : .accessory)
            // Changing policy drops the app behind others.
            NSApp.activate(ignoringOtherApps: true)
        }.store(in: &cancellables)
        preferences.$hudEnabled.receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.hud.refresh() }.store(in: &cancellables)
        preferences.$recordingRetentionDays.dropFirst().receive(on: RunLoop.main)
            .sink { [weak self] in self?.store.pruneRecordings(olderThanDays: $0) }.store(in: &cancellables)
        dictation.$phase.receive(on: RunLoop.main).sink { [weak self] phase in
            let image = IconName.menuImage(size: 18, busy: phase.isActive)
            image.accessibilityDescription = phase.isActive ? "Monet is working" : "Monet"
            self?.statusItem?.button?.image = image
        }.store(in: &cancellables)
    }

    // MARK: - Window

    @objc func showWindow() {
        let window = window ?? makeWindow()
        self.window = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    private func makeWindow() -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1080, height: 700),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false
        )
        window.title = "Monet"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 940, height: 580)
        window.contentView = NSHostingView(rootView: RootView(context: context))
        window.center()
        window.setFrameAutosaveName("MonetWindow")
        return window
    }

    private func open(_ page: AppPage) {
        router.page = page
        showWindow()
    }

    // MARK: - Menu bar item

    private func configureStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = IconName.menuImage(size: 18, busy: false)
        item.button?.setAccessibilityLabel("Monet")
        item.button?.target = self
        item.button?.action = #selector(statusClicked)
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        statusItem = item
    }

    /// A click opens the panel; a right or Control click gives the plain menu.
    @objc private func statusClicked() {
        guard let item = statusItem, let button = item.button else { return }
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            closePanel()
            let menu = NSMenu()
            menu.delegate = self
            item.menu = menu
            button.performClick(nil)
            item.menu = nil
            return
        }
        if panel?.isShown == true { return closePanel() }
        let popover = NSPopover()
        popover.behavior = .transient
        popover.animates = false
        let actions = MenuBarPanel.Actions(
            // Close first, so the words land in the app you were in.
            dictate: { [weak self] in self?.closePanel(); self?.toggleDictation() },
            meeting: { [weak self] in self?.closePanel(); self?.toggleMeeting() },
            recover: { [weak self] in self?.closePanel(); self?.recover() },
            open: { [weak self] page in self?.closePanel(); self?.open(page) },
            quit: { NSApp.terminate(nil) }
        )
        let controller = NSHostingController(rootView: MenuBarPanel(context: context, actions: actions))
        controller.sizingOptions = .preferredContentSize
        popover.contentViewController = controller
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
        panel = popover
        clickOutside = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor in self?.closePanel() }
        }
    }

    private func closePanel() {
        panel?.performClose(nil)
        panel = nil
        if let clickOutside { NSEvent.removeMonitor(clickOutside) }
        clickOutside = nil
    }

    /// Rebuilt on open, so it always describes the current state.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        func add(_ title: String, _ action: Selector?, _ key: String = "") {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.target = action == nil ? nil : self
            menu.addItem(item)
        }
        add(statusLine, nil)
        add("\(store.today.words.formatted()) words today", nil)
        menu.addItem(.separator())
        add(dictation.phase.isListening ? "Stop Dictation" : "Start Dictation", #selector(toggleDictation))
        if dictation.recoverable != nil { add("Recover Last Recording", #selector(recover)) }
        add(MeetingEngine.shared.isRecording ? "Stop Meeting" : "Start Meeting", #selector(toggleMeeting))
        if let last = store.sessions.first(where: { !$0.transcript.isEmpty }) {
            _ = last
            add("Copy Last Transcript", #selector(copyLast))
        }
        menu.addItem(.separator())

        let models = NSMenuItem(title: "Model", action: nil, keyEquivalent: "")
        let submenu = NSMenu()
        for entry in ModelStore.shared.installedDictationModels {
            let item = NSMenuItem(title: entry.name, action: #selector(chooseModel(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = entry.id
            item.state = entry.id == dictation.activeModel.id ? .on : .off
            submenu.addItem(item)
        }
        if submenu.items.isEmpty { submenu.addItem(NSMenuItem(title: "None installed", action: nil, keyEquivalent: "")) }
        models.submenu = submenu
        menu.addItem(models)
        menu.addItem(.separator())
        add("Open Monet", #selector(showWindow), "0")
        add("Settings…", #selector(openSettings), ",")
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Quit Monet", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quit)
    }

    private var statusLine: String {
        if !permissions.accessibility { return "Needs Accessibility access" }
        switch dictation.readiness {
        case .needsDownload: return "No speech model yet"
        case .loading: return "Loading \(dictation.activeModel.name)"
        case .failed: return "The model didn’t load"
        case .ready: return "Ready on \(preferences.hotkey.displayName)"
        }
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(toggleDictation): dictation.phase == .idle || dictation.phase.isListening
        case #selector(recover): dictation.recoverable != nil && dictation.phase == .idle
        case #selector(toggleMeeting): MeetingEngine.shared.isRecording || (MeetingEngine.shared.status != .loadingModel && MeetingEngine.shared.status != .transcribing && !dictation.phase.isActive)
        case #selector(chooseModel(_:)): dictation.phase == .idle
        default: true
        }
    }

    // MARK: - Actions

    @objc func toggleDictation() { dictation.toggle() }
    @objc func recover() { dictation.recover() }

    @objc func openSettings() { open(.settings) }

    @objc func openPage(_ sender: NSMenuItem) {
        guard AppPage.allCases.indices.contains(sender.tag) else { return }
        open(AppPage.allCases[sender.tag])
    }

    @objc func toggleMeeting() {
        open(.meetings)
        MeetingEngine.shared.toggle()
    }

    @objc private func chooseModel(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? String { preferences.dictationModelID = id }
    }

    @objc private func copyLast() {
        guard let text = store.sessions.first(where: { !$0.transcript.isEmpty })?.transcript else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}
