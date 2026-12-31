import AppKit
import SwiftUI

/// Live state the indicator renders. Updated from the dictation controller.
@MainActor
final class HUDModel: ObservableObject {
    static let bars = 40

    @Published var level: Double = 0
    /// The last couple of seconds of voice, oldest first.
    @Published var levels = [Float](repeating: 0, count: bars)
    @Published var transcript: String = ""
    @Published var isListening: Bool = false
    @Published var message: String? = nil
    /// Set while the closing confirmation shows ("42 words").
    @Published var summary: String? = nil
    @Published var wordCount: Int = 0
    @Published var isExpanded: Bool = false
    @Published var startedAt = Date()
    var isWorking: Bool { !isListening && summary == nil }

    func reset() {
        level = 0
        levels = [Float](repeating: 0, count: Self.bars)
        transcript = ""
        message = nil
        summary = nil
        wordCount = 0
        startedAt = Date()
    }

    /// A made-up moment, for previews and pictures.
    static func sample() -> HUDModel {
        let model = HUDModel()
        model.isListening = true
        model.isExpanded = true
        model.levels = (0..<bars).map { Float(0.18 + 0.75 * abs(sin(Double($0) * 1.7) * cos(Double($0) * 0.23))) }
        model.transcript = "Can we move the design review to Thursday morning"
        model.wordCount = 9
        model.startedAt = Date().addingTimeInterval(-7)
        return model
    }
}

/// One source of truth for the island's dimensions, used by both the SwiftUI
/// view and the panel placement.
enum IslandMetrics {
    /// Width of the concave shoulder either side of the black body.
    static let shoulder: CGFloat = 9
    /// Transparent margin around the shape so its glow isn't clipped.
    static let slack: CGFloat = 18
    /// Widest the wing ever gets — the panel is always sized for this.
    static let maxWing: CGFloat = 156

    @MainActor
    static func wing(for model: HUDModel, preferences: Preferences) -> CGFloat {
        let scale = preferences.hudSize.scale
        // A message has to be readable whatever else is switched off.
        if model.message != nil { return maxWing * scale }
        // Just the lily on one side and the time on the other.
        return 86 * scale
    }
}

// MARK: - Shapes
/// A shape that hangs off the top edge of the screen with concave shoulders,
/// so it reads as the notch itself growing. Top corners curl outward; the
/// bottom two are simple rounds.
struct NotchShape: Shape {
    var shoulder: CGFloat = 10
    var bottomRadius: CGFloat = 14

    func path(in rect: CGRect) -> Path {
        let width = rect.width
        let height = rect.height
        let shoulder = min(self.shoulder, width / 4)
        let bottom = min(bottomRadius, max(0, (width - shoulder * 2) / 2), height / 2)

        var path = Path()
        path.move(to: CGPoint(x: 0, y: 0))
        path.addQuadCurve(
            to: CGPoint(x: shoulder, y: shoulder),
            control: CGPoint(x: shoulder, y: 0)
        )
        path.addLine(to: CGPoint(x: shoulder, y: height - bottom))
        path.addQuadCurve(
            to: CGPoint(x: shoulder + bottom, y: height),
            control: CGPoint(x: shoulder, y: height)
        )
        path.addLine(to: CGPoint(x: width - shoulder - bottom, y: height))
        path.addQuadCurve(
            to: CGPoint(x: width - shoulder, y: height - bottom),
            control: CGPoint(x: width - shoulder, y: height)
        )
        path.addLine(to: CGPoint(x: width - shoulder, y: shoulder))
        path.addQuadCurve(
            to: CGPoint(x: width, y: 0),
            control: CGPoint(x: width - shoulder, y: 0)
        )
        path.closeSubpath()
        return path
    }
}

// MARK: - Pieces every style shares

/// What the indicator says beside the waveform: time, words, progress or done.
private struct StatusText: View {
    @ObservedObject var model: HUDModel
    var color: Color
    var scale: CGFloat
    @Environment(\.tokens) private var tokens

    var body: some View {
        Group {
            if let summary = model.summary {
                HStack(spacing: 4 * scale) {
                    Icon(.check, size: 12 * scale)
                    Text(summary)
                }
                .foregroundStyle(color)
            } else if let message = model.message {
                Text(message).foregroundStyle(.white.opacity(0.92))
            } else {
                TimelineView(.periodic(from: model.startedAt, by: 1)) { timeline in
                    Text(Formatters.clock(timeline.date.timeIntervalSince(model.startedAt))).foregroundStyle(.white.opacity(0.7))
                }
            }
        }
        .font(tokens.ui(11.5 * scale, weight: .semibold))
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .fixedSize(horizontal: model.message == nil, vertical: false)
    }
}

/// The pond at night under every floating style, deep enough to read over any window.
private struct Glass<S: InsettableShape>: View {
    let shape: S

    var body: some View {
        shape.fill(Color(rgb: 0x0E1824))
            .overlay(Water(dark: true, anchor: .top).opacity(0.7).clipShape(shape))
            .overlay(shape.fill(Color(rgb: 0x0A121C).opacity(0.38)))
            .overlay(shape.strokeBorder(Color.white.opacity(0.16), lineWidth: 1))
            .shadow(color: .black.opacity(0.35), radius: 14, y: 6)
    }
}

// MARK: - The two styles

/// One indicator, drawn the same way on screen and in Settings.
struct IndicatorFace: View {
    let style: HUDStyle
    @ObservedObject var model: HUDModel
    @ObservedObject var preferences: Preferences
    /// Notch metrics for the display it is on; nil on external screens.
    var notch: CGRect?
    var scale: CGFloat

    private var accent: Color { preferences.accentColor }
    private var tokens: ThemeTokens { ThemeTokens(isDark: true) }
    private var showsWave: Bool { model.summary == nil && model.message == nil }

    var body: some View {
        Group {
            switch style {
            case .notchIsland: island
            case .pill: pill
            }
        }
        .environment(\.tokens, tokens)
    }

    // MARK: Island

    private var island: some View {
        let shoulder = IslandMetrics.shoulder * scale
        let notchWidth = notch?.width ?? 180
        let height = max(notch?.height ?? 32, 30)
        let wing = model.isExpanded ? IslandMetrics.wing(for: model, preferences: preferences) : 0
        let words = model.isExpanded && preferences.hudShowsTranscript && showsWave ? model.transcript : ""
        let line = words.isEmpty ? 0 : 30 * scale
        let shape = NotchShape(shoulder: shoulder, bottomRadius: 16 * scale)
        let width = notchWidth + wing * 2 + shoulder * 2
        return ZStack(alignment: .top) {
            if preferences.hudNotchGlow {
                // A fixed radius: re-blurring at a new size every frame is costly.
                shape.fill(accent).blur(radius: 14).opacity(model.isListening ? 0.2 + 0.45 * model.level : 0)
            }
            shape.fill(Color.black)
            // Black where it meets the camera, opening into evening water below.
            Water(dark: true, anchor: .top)
                .mask(LinearGradient(stops: [.init(color: .clear, location: 0.3), .init(color: .black, location: 1)], startPoint: .top, endPoint: .bottom))
                .opacity(model.isExpanded ? 0.85 : 0)
                .clipShape(shape)
            // A wet edge of paint along the bottom.
            Paint(.water).mask(shape.stroke(lineWidth: 3).mask(LinearGradient(colors: [.clear, .black], startPoint: .center, endPoint: .bottom)))
                .opacity(model.isExpanded ? 1 : 0)
            HStack(spacing: 0) {
                flower(height: height - 2)
                    .frame(width: wing)
                    .clipped()
                // The camera housing itself stays untouched.
                Color.clear.frame(width: notchWidth)
                StatusText(model: model, color: accent, scale: scale)
                    .padding(.horizontal, 8 * scale)
                    .frame(width: wing)
                    .clipped()
            }
            .opacity(model.isExpanded && wing > 0 ? 1 : 0)
            .frame(height: height)
            .padding(.horizontal, shoulder)
            if !words.isEmpty {
                liveWords(words, lines: 1, size: 12.5, alignment: .center)
                    .shadow(color: .black.opacity(0.6), radius: 2, y: 1)
                    .padding(.horizontal, shoulder + 16 * scale)
                    .frame(height: line, alignment: .center)
                    .padding(.top, height - 2 * scale)
            }
        }
        .frame(width: width, height: height + line)
    }

    /// The lily sways on its stem and opens with your voice.
    private func flower(height: CGFloat) -> some View {
        let recent = model.levels.suffix(8)
        let voice = model.isListening ? Double(recent.reduce(0, +)) / Double(recent.count) : 0
        return SwayingLily(level: voice, size: CGSize(width: height * 1.05, height: height), active: model.isExpanded)
            .opacity(model.isListening ? 1 : 0.75)
    }

    // MARK: Pill

    private var pill: some View {
        let words = preferences.hudShowsTranscript && showsWave ? model.transcript : ""
        let shape = RoundedRectangle(cornerRadius: (words.isEmpty ? 22 : 20) * scale, style: .circular)
        return HStack(spacing: 10 * scale) {
            // The lily, so it is plain who is listening.
            flower(height: 36 * scale)
            if !words.isEmpty {
                liveWords(words, lines: 2, size: 13)
                    .padding(.vertical, 9 * scale)
            } else if showsWave {
                Text(model.isListening ? "Listening" : "Writing")
                    .font(tokens.ui(12.5 * scale, weight: .medium))
                    .foregroundStyle(.white.opacity(0.92))
                    .padding(.trailing, 6 * scale)
            }
            StatusText(model: model, color: accent, scale: scale)
                .frame(maxWidth: model.message == nil ? nil : 240 * scale, alignment: .leading)
        }
        .padding(.leading, 9 * scale).padding(.trailing, 17 * scale)
        .frame(minHeight: 44 * scale)
        .frame(width: words.isEmpty ? nil : 340 * scale)
        .background(Glass(shape: shape))
        // The rim brightens with your voice.
        .overlay(shape.strokeBorder(accent.opacity(model.isListening ? 0.15 + 0.55 * model.level : 0), lineWidth: 1.5))
    }

    /// The newest words; older ones give way at the front.
    private func liveWords(_ text: String, lines: Int, size: CGFloat, alignment: Alignment = .leading) -> some View {
        Text(text)
            .font(tokens.ui(size * scale, weight: .medium))
            .foregroundStyle(.white.opacity(0.94))
            .lineLimit(lines)
            .truncationMode(.head)
            .frame(maxWidth: .infinity, alignment: alignment)
    }
}

// MARK: - HUD root

/// Places the chosen face in its panel and brings it in and out.
struct HUDView: View {
    @ObservedObject var model: HUDModel
    @ObservedObject var preferences: Preferences
    var notch: CGRect?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var animation: Animation {
        reduceMotion ? .easeOut(duration: 0.18) : Motion.lively
    }

    var body: some View {
        let style = preferences.hudStyle
        let face = IndicatorFace(style: style, model: model, preferences: preferences, notch: notch, scale: preferences.hudSize.scale)
        Group {
            switch style {
            case .notchIsland:
                // Centred on the camera, so both wings grow out of it together.
                face.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            case .pill:
                face.scaleEffect(model.isExpanded || reduceMotion ? 1 : 0.86)
                    .opacity(model.isExpanded ? 1 : 0)
                    .offset(y: model.isExpanded || reduceMotion ? 0 : 8)
                    // Held by the edge it sits on, so words make it grow away from that edge.
                    .padding(.vertical, 24 * preferences.hudSize.scale)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: [.topLeft, .topCenter, .topRight].contains(preferences.hudPosition) ? .top : .bottom)
            }
        }
        .animation(animation, value: model.isExpanded)
        .animation(animation, value: model.summary)
        .animation(animation, value: model.message)
    }
}

/// AppKit refuses to let an ordinary window sit in the menu-bar strip: it
/// silently slides the frame down until it clears it, which is why the island
/// used to float *below* the notch. Overriding the constraint keeps the frame
/// exactly where we put it, flush with the top of the display.
final class HUDPanel: NSPanel {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

// MARK: - Controller

/// Owns the borderless click-through panel the HUD lives in.
@MainActor
final class HUDController {
    let model = HUDModel()

    private let preferences: Preferences
    private var panel: NSPanel?
    private var hosting: NSHostingView<HUDView>?
    private var animationTimer: Timer?
    private var hideWorkItem: DispatchWorkItem?

    init(preferences: Preferences = .shared) {
        self.preferences = preferences
    }

    func show() {
        guard preferences.hudEnabled else { return }
        hideWorkItem?.cancel()
        hideWorkItem = nil

        model.reset()
        model.isListening = true

        let panel = rebuildPanel()
        panel.alphaValue = 1
        panel.orderFrontRegardless()
        startAnimating()
        // Let the panel land before the island springs open.
        DispatchQueue.main.async { [weak self] in
            self?.model.isExpanded = true
        }
    }

    /// Confirms how much was written, then leaves.
    func hide(wordCount: Int? = nil) {
        model.isListening = false
        model.message = nil
        if let wordCount, wordCount > 0 {
            model.summary = "\(wordCount) word\(wordCount == 1 ? "" : "s")"
        }
        scheduleCollapse(after: model.summary == nil ? 0.25 : 0.9)
    }

    /// Stays on screen while text is being worked on.
    func work(_ message: String?) {
        guard preferences.hudEnabled, model.isExpanded else { return }
        model.isListening = false
        model.message = message
    }

    func update(level: Float) {
        model.level = Double(max(0, min(1, level)))
    }

    func update(transcript: String, wordCount: Int) {
        model.transcript = transcript
        model.wordCount = wordCount
    }

    func flash(message: String) {
        guard preferences.hudEnabled else { return }
        model.reset()
        model.message = message
        let panel = rebuildPanel()
        panel.alphaValue = 1
        panel.orderFrontRegardless()
        startAnimating()
        DispatchQueue.main.async { [weak self] in self?.model.isExpanded = true }
        scheduleCollapse(after: 2.2)
    }

    /// Re-reads style/position/size; called when settings change.
    func refresh() {
        guard let panel else { return }
        if !preferences.hudEnabled {
            panel.orderOut(nil)
            stopAnimating()
            return
        }
        applyGeometry(to: panel)
    }

    /// Renders the HUD in place for a few seconds so settings changes are visible.
    func preview(duration: TimeInterval = 2.6) {
        guard preferences.hudEnabled else { return }
        hideWorkItem?.cancel()
        model.reset()
        model.isListening = true
        model.transcript = "Can we move the design review to Thursday morning"
        model.wordCount = 9
        let panel = rebuildPanel()
        panel.alphaValue = 1
        panel.orderFrontRegardless()
        startAnimating()
        DispatchQueue.main.async { [weak self] in self?.model.isExpanded = true }
        // Fake speech levels so the bars move during the preview.
        animatePreviewLevels(for: duration)
        scheduleCollapse(after: duration)
    }

    private func animatePreviewLevels(for duration: TimeInterval) {
        let deadline = Date().addingTimeInterval(duration)
        let timer = Timer(timeInterval: 1.0 / 20.0, repeats: true) { [weak self] timer in
            guard Date() < deadline else {
                timer.invalidate()
                return
            }
            Task { @MainActor in
                guard let self else { return }
                let time = Date().timeIntervalSinceReferenceDate
                self.model.level = 0.25 + 0.65 * abs(sin(time * 5.3) * cos(time * 2.1))
            }
        }
        RunLoop.main.add(timer, forMode: .common)
    }

    // MARK: Panel

    private func scheduleCollapse(after delay: TimeInterval) {
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.model.isExpanded = false
            // Wait for the collapse spring before the window disappears.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                guard let self, let panel = self.panel else { return }
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0.18
                    panel.animator().alphaValue = 0
                } completionHandler: {
                    MainActor.assumeIsolated {
                        self.panel?.orderOut(nil)
                        self.model.reset()
                        self.stopAnimating()
                    }
                }
            }
        }
        hideWorkItem?.cancel()
        hideWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func rebuildPanel() -> NSPanel {
        let panel = ensurePanel()
        let geometry = targetGeometry()
        let view = HUDView(model: model, preferences: preferences, notch: geometry?.notch)
        if let hosting {
            hosting.rootView = view
        } else {
            let created = NSHostingView(rootView: view)
            created.autoresizingMask = [.width, .height]
            panel.contentView = created
            hosting = created
        }
        applyGeometry(to: panel)
        return panel
    }

    private func ensurePanel() -> NSPanel {
        if let panel { return panel }
        let created = HUDPanel(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 60),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        created.isOpaque = false
        created.backgroundColor = .clear
        created.hasShadow = false
        // Above the menu bar, so the island can sit against the notch.
        created.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 2)
        created.ignoresMouseEvents = true
        created.isFloatingPanel = true
        created.hidesOnDeactivate = false
        created.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel = created
        return created
    }

    /// The screen the HUD belongs on: the built-in display when a notch style
    /// is selected, otherwise wherever the pointer/menu bar is.
    private func targetGeometry() -> NotchGeometry? {
        if preferences.hudStyle.isNotchAnchored,
           let notched = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) {
            return NotchGeometry.current(for: notched)
        }
        return NotchGeometry.current(for: NSScreen.main)
    }

    private func applyGeometry(to panel: NSPanel) {
        guard let geometry = targetGeometry() else { return }
        let screen = geometry.screen
        let scale = preferences.hudSize.scale
        let style = preferences.hudStyle

        let size: NSSize
        let origin: NSPoint

        if style.isNotchAnchored {
            let notchRect = geometry.notch ?? CGRect(x: screen.frame.midX - 90, y: screen.frame.maxY - 32, width: 180, height: 32)
            let notchHeight = max(notchRect.height, 30)
            let shoulder = IslandMetrics.shoulder * scale
            let slack = IslandMetrics.slack * scale
            let width = notchRect.width + IslandMetrics.maxWing * scale * 2 + shoulder * 2 + slack * 2
            size = NSSize(width: width, height: notchHeight + 52 * scale)
            let x = notchRect.midX - width / 2
            origin = NSPoint(x: x, y: screen.frame.maxY - size.height)
        } else {
            size = floatingSize(scale: scale, style: style)
            origin = floatingOrigin(size: size, screen: screen)
        }

        panel.setFrame(NSRect(origin: origin, size: size), display: true)
        AppLogger.log(
            "hud placed; style=\(style.rawValue) frame=\(NSStringFromRect(panel.frame)) "
            + "screenTop=\(screen.frame.maxY) notch=\(geometry.notch.map { NSStringFromRect($0) } ?? "none")"
        )
    }

    /// Each panel leaves room around its face for the shadow.
    private func floatingSize(scale: CGFloat, style: HUDStyle) -> NSSize {
        switch style {
        case .pill: NSSize(width: 440 * scale, height: 170 * scale)
        case .notchIsland: NSSize(width: 400 * scale, height: 110 * scale)
        }
    }

    private func floatingOrigin(size: NSSize, screen: NSScreen) -> NSPoint {
        let area = screen.visibleFrame
        // The panel's own breathing room already holds it off the edge.
        let margin: CGFloat = 8
        let x: CGFloat
        switch preferences.hudPosition {
        case .topLeft, .bottomLeft: x = area.minX + margin
        case .topRight, .bottomRight: x = area.maxX - size.width - margin
        case .topCenter, .bottomCenter: x = area.midX - size.width / 2
        }
        let y: CGFloat
        switch preferences.hudPosition {
        case .topLeft, .topCenter, .topRight: y = area.maxY - size.height - margin
        case .bottomLeft, .bottomCenter, .bottomRight: y = area.minY + margin
        }
        return NSPoint(x: x, y: y)
    }

    // MARK: Ticker

    private func startAnimating() {
        guard animationTimer == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                let model = self.model
                if model.isListening {
                    // Rise at once, fall gently, like a meter.
                    let last = model.levels.last ?? 0
                    // One assignment, so the indicator redraws once a tick.
                    model.levels = Array(model.levels.dropFirst()) + [max(Float(min(1, model.level * 1.25)), last * 0.72)]
                }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        animationTimer = timer
    }

    private func stopAnimating() {
        animationTimer?.invalidate()
        animationTimer = nil
    }
}
