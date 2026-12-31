import SwiftUI

// MARK: - Buttons

/// `solid` is the one main action on a screen; everything else is quiet.
struct BlockButtonStyle: ButtonStyle {
    var solid = false
    var small = false
    var large = false
    var destructive = false

    func makeBody(configuration: Configuration) -> some View {
        Face(configuration: configuration, style: self)
    }

    // Hover state has to live in a View; a ButtonStyle can't hold it.
    private struct Face: View {
        let configuration: Configuration
        let style: BlockButtonStyle
        @Environment(\.tokens) private var tokens
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @State private var hovering = false

        var body: some View {
            let painted = style.solid && isEnabled
            // A destructive main action is the recording's Stop: the lily.
            let swatch = style.destructive ? (hovering ? Swatch.lilyHover : .lily) : tokens.primaryPaint(hovering: hovering, pressed: configuration.isPressed)
            let ink = style.destructive ? Color(rgb: 0x3A1626) : tokens.onPaint
            configuration.label
                .font(tokens.ui(style.large ? 14.5 : (style.small ? 12.5 : 13.5), weight: style.solid ? .semibold : .medium))
                .foregroundStyle(painted ? ink : (style.destructive ? tokens.danger : (style.solid ? tokens.subtleText : tokens.text)))
                .shadow(color: painted && !style.destructive ? tokens.paintShadow : .clear, radius: 1.5, y: 1)
                .lineLimit(1)
                .padding(.horizontal, style.large ? 22 : (style.small ? 13 : 16))
                .frame(height: style.large ? 40 : (style.small ? 28 : 32))
                .background {
                    if painted { Paint(swatch).clipShape(Capsule(style: .circular)) }
                    else { Capsule(style: .circular).fill(style.solid ? tokens.active : (hovering ? tokens.hover : tokens.surface)) }
                }
                .overlay(Capsule(style: .circular).strokeBorder(painted ? Color.white.opacity(0.3) : (style.solid ? .clear : tokens.strongBorder.opacity(0.8))))
                .compositingGroup()
                .shadow(color: .black.opacity(painted && !configuration.isPressed ? (hovering ? 0.24 : 0.16) : 0), radius: hovering ? 7 : 4, y: hovering ? 4 : 2)
                .scaleEffect(configuration.isPressed && !reduceMotion ? 0.95 : 1)
                .offset(y: painted && hovering && !configuration.isPressed && !reduceMotion ? -1 : 0)
                .opacity(isEnabled || style.solid ? 1 : 0.4)
                .contentShape(Capsule(style: .circular))
                .onHover { hovering = $0 }
                .animation(Motion.quick, value: hovering)
                .animation(Motion.press, value: configuration.isPressed)
        }
    }
}

/// Text that acts, for the second and third choices.
struct LinkButtonStyle: ButtonStyle {
    var danger = false

    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration, danger: danger) }

    private struct Face: View {
        let configuration: Configuration
        let danger: Bool
        @Environment(\.tokens) private var tokens
        @State private var hovering = false

        var body: some View {
            configuration.label
                .font(tokens.ui(12.5, weight: .medium))
                .foregroundStyle(danger ? tokens.danger : tokens.accent)
                .overlay(alignment: .bottom) {
                    if !danger { Paint(tokens.primaryPaint()).frame(height: 3).clipShape(Capsule(style: .circular)).offset(y: 5).opacity(hovering ? 1 : 0.55) }
                }
                .underline(danger && hovering)
                .opacity(configuration.isPressed ? 0.6 : 1)
                .frame(minHeight: 28)
                .contentShape(Rectangle())
                .onHover { hovering = $0 }
        }
    }
}

struct IconButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration) }

    private struct Face: View {
        let configuration: Configuration
        @Environment(\.tokens) private var tokens
        @Environment(\.isEnabled) private var isEnabled
        @State private var hovering = false

        var body: some View {
            configuration.label
                .foregroundStyle(hovering ? tokens.text : tokens.secondaryText)
                .frame(width: 30, height: 30)
                .background {
                    Paint(.sky).clipShape(Circle())
                        .scaleEffect(hovering ? 1 : 0.55)
                        .opacity(hovering ? (tokens.isDark ? 0.22 : 0.55) : 0)
                }
                .scaleEffect(configuration.isPressed ? 0.86 : 1)
                .opacity(isEnabled ? 1 : 0.4)
                .animation(Motion.press, value: configuration.isPressed)
                .contentShape(Rectangle())
                .onHover { hovering = $0 }
                .animation(Motion.quick, value: hovering)
        }
    }
}

struct IconButton: View {
    let icon: IconName
    let title: String
    let action: () -> Void

    init(_ icon: IconName, _ title: String, action: @escaping () -> Void) {
        self.icon = icon
        self.title = title
        self.action = action
    }

    var body: some View {
        Button(action: action) { Icon(icon) }.buttonStyle(IconButtonStyle()).help(title).accessibilityLabel(title)
    }
}

/// The "more" menu, for things people need rarely.
struct MoreMenu<Items: View>: View {
    let title: String
    @ViewBuilder let items: Items

    var body: some View {
        Menu { items } label: { Icon(.more) }
            .menuStyle(.button).menuIndicator(.hidden).buttonStyle(IconButtonStyle()).fixedSize()
            .help(title).accessibilityLabel(title)
    }
}

struct SwitchStyle: ToggleStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        let isOn = configuration.isOn
        return Button { configuration.isOn.toggle() } label: {
            SwitchFace(progress: isOn ? 1 : 0)
                .contentShape(Capsule(style: .circular))
        }
        .buttonStyle(.plain)
        .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.86), value: isOn)
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
    }
}

/// The whole switch drawn from one number, so knob, water and flower move as one.
struct SwitchFace: View, @preconcurrency Animatable {
    var progress: Double
    @Environment(\.tokens) private var tokens

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    var body: some View {
        let p = min(1, max(0, progress))
        // The knob stretches a little while it travels.
        let knob = 20 + 5 * sin(p * .pi)
        let x = 3 + p * (44 - 6 - knob)
        ZStack(alignment: .leading) {
            Capsule(style: .circular).fill(tokens.strongBorder)
            // The water's edge stays wrapped around the knob all the way across.
            Paint(tokens.primaryPaint())
                .frame(width: 44, height: 26)
                .mask(alignment: .leading) { Capsule(style: .circular).frame(width: x + knob + 3) }
                .opacity(min(1, p * 2.5))
            Capsule(style: .circular).fill(Color.white)
                .shadow(color: .black.opacity(0.22), radius: 2, y: 1)
                .overlay {
                    ZStack {
                        // A green bud that opens into the lily.
                        Circle().fill(Color(rgb: 0x8DB184))
                            .frame(width: 6, height: 6)
                            .opacity(max(0, 1 - p * 2))
                        Lily(size: 17)
                            .scaleEffect(0.4 + 0.6 * p)
                            .rotationEffect(.degrees(-45 * (1 - p)))
                            .opacity(max(0, p * 2 - 1))
                    }
                }
                .frame(width: knob, height: 20)
                .offset(x: x)
        }
        .frame(width: 44, height: 26)
        .clipShape(Capsule(style: .circular))
    }
}

/// A few exclusive choices, all in view. The pill slides to the one picked.
struct Segments<Value: Hashable>: View {
    let options: [(Value, String)]
    @Binding var selection: Value
    var fills = false
    @Environment(\.tokens) private var tokens
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var pill

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.0) { value, title in
                let isOn = selection == value
                Button { selection = value } label: {
                    Text(title)
                        .font(tokens.ui(12.5, weight: .medium))
                        .foregroundStyle(isOn ? tokens.onPaint : tokens.secondaryText)
                        .shadow(color: isOn ? tokens.paintShadow : .clear, radius: 1.5, y: 1)
                        .lineLimit(1)
                        .minimumScaleFactor(0.9)
                        .padding(.horizontal, fills ? 3 : 10)
                        .frame(maxWidth: fills ? .infinity : nil)
                        .frame(height: 24)
                        // Marks where the pill goes when this one is picked.
                        .background(Color.clear.matchedGeometryEffect(id: value, in: pill))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .background {
            Paint(tokens.primaryPaint()).clipShape(Capsule(style: .circular))
                .shadow(color: .black.opacity(0.12), radius: 1.5, y: 0.5)
                .matchedGeometryEffect(id: selection, in: pill, isSource: false)
        }
        .animation(reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.76), value: selection)
        .padding(2)
        .background(Capsule(style: .circular).fill(tokens.active))
        .fixedSize(horizontal: !fills, vertical: true)
    }
}

// MARK: - Fields

struct Field: View {
    let prompt: String
    @Binding var text: String
    var icon: IconName?
    var isSecret = false
    var onSubmit: () -> Void = {}
    @Environment(\.tokens) private var tokens
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 9) {
            if let icon { Icon(icon, size: 16).foregroundStyle(tokens.subtleText) }
            Group {
                if isSecret { SecureField(prompt, text: $text, prompt: Text("")) } else { TextField(prompt, text: $text, prompt: Text("")) }
            }
            // AppKit ignores a prompt's own colour, so it is drawn here.
            .overlay(alignment: .leading) {
                if text.isEmpty { Text(prompt).font(tokens.bodyFont).foregroundStyle(tokens.subtleText).lineLimit(1).allowsHitTesting(false).accessibilityHidden(true) }
            }
            .textFieldStyle(.plain)
            .font(tokens.bodyFont)
            .foregroundStyle(tokens.text)
            .focused($focused)
            .onSubmit(onSubmit)
            if icon != nil, !text.isEmpty {
                Button { text = "" } label: { Icon(.close, size: 14) }
                    .buttonStyle(.plain).foregroundStyle(tokens.subtleText).accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 32)
        .background(Capsule(style: .circular).fill(tokens.isDark ? tokens.sunken : tokens.surface))
        .overlay(Capsule(style: .circular).strokeBorder(tokens.strongBorder.opacity(0.8)))
        .overlay { if focused { Paint(tokens.primaryPaint()).mask(Capsule(style: .circular).strokeBorder(lineWidth: 2.5)) } }
        .animation(Motion.quick, value: focused)
    }
}

struct Picker2<Value: Hashable>: View {
    let label: String
    let options: [(Value, String)]
    @Binding var selection: Value
    @Environment(\.tokens) private var tokens

    var body: some View {
        Menu {
            Picker(label, selection: $selection) {
                ForEach(options, id: \.0) { Text($0.1).tag($0.0) }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            HStack(spacing: 7) {
                Text(options.first { $0.0 == selection }?.1 ?? "Choose")
                Icon(.choose, size: 12).foregroundStyle(tokens.secondaryText)
            }
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(BlockButtonStyle(small: true))
        .fixedSize()
        .accessibilityLabel(label)
    }
}

// MARK: - Layout

struct Hairline: View {
    @Environment(\.tokens) private var tokens
    var body: some View { Rectangle().fill(tokens.border).frame(height: 1) }
}

struct VerticalHairline: View {
    @Environment(\.tokens) private var tokens
    var body: some View { Rectangle().fill(tokens.border).frame(width: 1) }
}

/// Lets an empty stretch of the window drag it, as a title bar would.
struct WindowDragArea: NSViewRepresentable {
    final class DragView: NSView {
        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 { window?.performZoom(nil) } else { window?.performDrag(with: event) }
        }
    }
    func makeNSView(context: Context) -> DragView { DragView() }
    func updateNSView(_ view: DragView, context: Context) {}
}

/// A screen with one calm column: its name, what it's for, then its content.
struct Page<Tools: View, Content: View>: View {
    let title: String
    var note: String?
    @ViewBuilder let tools: Tools
    @ViewBuilder let content: Content
    @Environment(\.tokens) private var tokens

    init(_ title: String, note: String? = nil, @ViewBuilder tools: () -> Tools, @ViewBuilder content: () -> Content) {
        self.title = title
        self.note = note
        self.tools = tools()
        self.content = content()
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(title).font(tokens.titleFont).foregroundStyle(tokens.text).accessibilityAddTraits(.isHeader)
                        if let note { Text(note).font(tokens.bodyFont).foregroundStyle(tokens.secondaryText).fixedSize(horizontal: false, vertical: true) }
                    }
                    Spacer(minLength: 20)
                    tools
                }
                content
            }
            .frame(maxWidth: Metrics.column, alignment: .leading)
            .padding(.horizontal, 32)
            .padding(.top, 40)
            .padding(.bottom, 40)
            .frame(maxWidth: .infinity)
        }
        .overlay(alignment: .top) { WindowDragArea().frame(height: 36) }
    }
}

extension Page where Tools == EmptyView {
    init(_ title: String, note: String? = nil, @ViewBuilder content: () -> Content) {
        self.init(title, note: note, tools: { EmptyView() }, content: content)
    }
}

/// The strip across the top of a pane in a two-pane screen.
struct PaneBar<Tools: View>: View {
    let title: String
    var isPage = false
    @ViewBuilder let tools: Tools
    @Environment(\.tokens) private var tokens
    @Environment(\.sidebarIsCollapsed) private var sidebarIsCollapsed

    init(_ title: String, isPage: Bool = false, @ViewBuilder tools: () -> Tools) {
        self.title = title
        self.isPage = isPage
        self.tools = tools()
    }

    var body: some View {
        HStack(spacing: 6) {
            Text(title).font(isPage ? tokens.ui(18, weight: .bold) : tokens.headingFont).foregroundStyle(tokens.text)
                .lineLimit(1).fixedSize().accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            tools
        }
        .padding(.horizontal, 18)
        .padding(.leading, isPage && sidebarIsCollapsed ? 20 : 0)
        .frame(height: Metrics.bar)
        .background(WindowDragArea())
    }
}

struct Card<Content: View>: View {
    @ViewBuilder let content: Content
    @Environment(\.tokens) private var tokens

    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Radius.card, style: .continuous).fill(tokens.surface))
            .overlay(RoundedRectangle(cornerRadius: Radius.card, style: .continuous).strokeBorder(tokens.border))
            .shadow(color: .black.opacity(tokens.isDark ? 0 : 0.03), radius: 2, y: 1)
    }
}

/// Related rows under a plain heading.
struct FormGroup<Content: View>: View {
    let label: String?
    var note: String?
    @ViewBuilder let content: Content
    @Environment(\.tokens) private var tokens

    init(_ label: String? = nil, note: String? = nil, @ViewBuilder content: () -> Content) {
        self.label = label
        self.note = note
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let label { Text(label).font(tokens.headingFont).foregroundStyle(tokens.text).accessibilityAddTraits(.isHeader) }
            Card { VStack(alignment: .leading, spacing: 0) { content }.padding(.horizontal, 16) }
            if let note { Text(note).font(tokens.smallFont).lineSpacing(3).foregroundStyle(tokens.secondaryText).fixedSize(horizontal: false, vertical: true) }
        }
    }
}

/// Up and down arrows move the selection in a custom list.
struct ArrowKeys<ID: Hashable>: ViewModifier {
    let ids: [ID]
    @Binding var selection: ID?

    func body(content: Content) -> some View {
        content.focusable().focusEffectDisabled().onMoveCommand { direction in
            guard !ids.isEmpty, direction == .up || direction == .down else { return }
            let current = selection.flatMap(ids.firstIndex(of:)) ?? -1
            selection = ids[min(max(current + (direction == .down ? 1 : -1), 0), ids.count - 1)]
        }
    }
}

/// A selectable row in a list.
struct ListRow<Content: View>: View {
    let isSelected: Bool
    let action: () -> Void
    @ViewBuilder let content: Content
    @Environment(\.tokens) private var tokens
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            content
                .padding(.horizontal, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background {
                    if isSelected { Paint(.sky).clipShape(RoundedRectangle(cornerRadius: Radius.control, style: .continuous)).opacity(tokens.isDark ? 0.2 : 0.5) }
                    else { Wash(shown: hovering) }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(RowPress())
        .onHover { hovering = $0 }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// A row gives way a little when picked.
struct RowPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration) }

    private struct Face: View {
        let configuration: Configuration
        @Environment(\.tokens) private var tokens
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            configuration.label
                .scaleEffect(configuration.isPressed && !reduceMotion ? 0.98 : 1)
                .animation(Motion.press, value: configuration.isPressed)
        }
    }
}

/// A named setting with its control on the right.
struct SettingRow<Control: View>: View {
    let title: String
    var detail: String?
    @ViewBuilder let control: Control
    @Environment(\.tokens) private var tokens

    init(_ title: String, detail: String? = nil, @ViewBuilder control: () -> Control) {
        self.title = title
        self.detail = detail
        self.control = control()
    }

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(tokens.ui(13.5, weight: .medium)).foregroundStyle(tokens.text)
                if let detail { Text(detail).font(tokens.smallFont).lineSpacing(2).foregroundStyle(tokens.secondaryText).fixedSize(horizontal: false, vertical: true) }
            }
            .frame(maxWidth: 420, alignment: .leading)
            Spacer(minLength: 10)
            control
        }
        .padding(.vertical, 11)
        .frame(minHeight: 50)
        // The first row's line is hidden by the card's own edge.
        .overlay(alignment: .top) { Hairline() }
    }
}

struct ToggleRow: View {
    let title: String
    var detail: String?
    @Binding var isOn: Bool

    init(_ title: String, detail: String? = nil, isOn: Binding<Bool>) {
        self.title = title
        self.detail = detail
        _isOn = isOn
    }

    var body: some View {
        SettingRow(title, detail: detail) {
            Toggle(title, isOn: $isOn).toggleStyle(SwitchStyle()).labelsHidden()
        }
    }
}

/// "In use", "Allowed": a state that needs nothing from the person.
struct DoneLabel: View {
    let text: String
    @Environment(\.tokens) private var tokens

    init(_ text: String) { self.text = text }

    var body: some View {
        HStack(spacing: 6) {
            Icon(.check, size: 14)
            Text(text).font(tokens.ui(12.5, weight: .semibold))
        }
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.35), radius: 1.5, y: 1)
        .padding(.horizontal, 11)
        .frame(height: 28)
        .background(Paint(.leaf).clipShape(Capsule(style: .circular)))
    }
}

struct ProgressLine: View {
    let fraction: Double?
    @Environment(\.tokens) private var tokens

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule(style: .circular).fill(tokens.active)
                Paint(.leaf).clipShape(Capsule(style: .circular)).frame(width: max(6, proxy.size.width * (fraction ?? 0.04)))
            }
        }
        .frame(height: 6)
        .accessibilityElement()
        .accessibilityLabel("Download progress")
        .accessibilityValue(fraction.map { "\(Int($0 * 100)) percent" } ?? "Starting")
    }
}

/// Something that needs attention, with the way out beside it.
struct Notice<Action: View>: View {
    let text: String
    @ViewBuilder let action: Action
    @Environment(\.tokens) private var tokens

    var body: some View {
        HStack(spacing: 12) {
            Icon(.alert, size: 20).foregroundStyle(tokens.danger)
            Text(text).font(tokens.bodyFont).foregroundStyle(tokens.text).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            action
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(RoundedRectangle(cornerRadius: Radius.card, style: .continuous).fill(tokens.hover))
    }
}

/// Settings most people never need, folded away until asked for.
struct MoreOptions<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content
    @State private var isOpen = false
    @Environment(\.tokens) private var tokens

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Button { withAnimation(Motion.standard) { isOpen.toggle() } } label: {
                HStack(spacing: 7) {
                    Icon(.chevronRight, size: 12).rotationEffect(.degrees(isOpen ? 90 : 0))
                    Text(title).font(tokens.ui(13.5, weight: .semibold))
                }
                .foregroundStyle(tokens.secondaryText)
                .frame(minHeight: 30)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(isOpen ? "Open" : "Closed")
            if isOpen { content.transition(.opacity.combined(with: .offset(y: -6))) }
        }
    }
}

struct EmptyState: View {
    let icon: IconName
    let title: String
    let text: String
    @Environment(\.tokens) private var tokens

    var body: some View {
        VStack(spacing: 6) {
            Icon(icon, size: 26).foregroundStyle(tokens.accent)
                .frame(width: 56, height: 56)
                .background(Paint(.sky).clipShape(Circle()).opacity(tokens.isDark ? 0.22 : 0.6))
                .padding(.bottom, 8)
            Text(title).font(tokens.ui(15, weight: .semibold)).foregroundStyle(tokens.text)
            Text(text).font(tokens.bodyFont).lineSpacing(3).foregroundStyle(tokens.secondaryText).multilineTextAlignment(.center).frame(maxWidth: 280)
        }
        .padding(24)
    }
}

/// A small fact about something: its language, size or speed.
struct Chip: View {
    let text: String
    var icon: IconName?
    var emphasised = false
    @Environment(\.tokens) private var tokens

    var body: some View {
        HStack(spacing: 4) {
            if let icon { Icon(icon, size: 11) }
            Text(text).font(tokens.ui(11, weight: .medium))
        }
        .foregroundStyle(emphasised ? tokens.accent : tokens.secondaryText)
        .padding(.horizontal, 6)
        .frame(height: 19)
        .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(emphasised ? tokens.accentSoft : tokens.sunken))
        .fixedSize()
    }
}

// MARK: - Keys

/// A shortcut drawn as the keys on the keyboard.
struct KeyCaps: View {
    let shortcut: Shortcut
    @Environment(\.tokens) private var tokens

    var body: some View {
        HStack(spacing: 6) {
            ForEach(shortcut.keyCaps, id: \.self) { key($0) }
        }
        .accessibilityElement()
        .accessibilityLabel(shortcut.displayName)
    }

    private func key(_ cap: String) -> some View {
        let name = BigKey.name(of: cap)
        let symbol = name == cap ? "" : String(cap.split(separator: " ").last ?? "")
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        return VStack(alignment: .leading, spacing: 0) {
            Text(symbol.count == 1 ? symbol : " ").font(.system(size: 11)).frame(maxWidth: .infinity, alignment: .trailing)
            Spacer(minLength: 0)
            Text(name).font(tokens.ui(12, weight: .medium)).fixedSize()
        }
        .foregroundStyle(tokens.text)
        .padding(.horizontal, 8).padding(.vertical, 5)
        .frame(minWidth: 44)
        .frame(height: 42)
        .fixedSize(horizontal: true, vertical: false)
        .background(shape.fill(LinearGradient(colors: tokens.isDark ? [Color(rgb: 0x3B3A37), Color(rgb: 0x2E2D2B)] : [.white, Color(rgb: 0xF3F1EA)], startPoint: .top, endPoint: .bottom)))
        .overlay(shape.strokeBorder(tokens.isDark ? Color.white.opacity(0.1) : tokens.strongBorder.opacity(0.7)))
        // The key's side.
        .background(Paint(.sky).clipShape(shape).opacity(tokens.isDark ? 0.45 : 1).offset(y: 3))
        .padding(.bottom, 3)
    }
}

/// The person's own dictation keys, drawn like the ones under their fingers.
/// They go down and turn moss while Monet listens.
struct BigKeys: View {
    let shortcut: Shortcut
    let isDown: Bool

    var body: some View {
        HStack(spacing: 10) { ForEach(shortcut.keyCaps, id: \.self) { BigKey(cap: $0, isDown: isDown) } }
            .accessibilityElement()
            .accessibilityLabel("Dictation shortcut, \(shortcut.displayName)")
    }
}

struct BigKey: View {
    let cap: String
    let isDown: Bool
    @Environment(\.tokens) private var tokens
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let names = ["⌃": "control", "⌥": "option", "⇧": "shift", "⌘": "command", "Space": "space", "↩": "return", "⇥": "tab", "⎋": "esc", "⌫": "delete"]

    static func name(of cap: String) -> String {
        if let name = names[cap] { return name }
        guard cap.hasPrefix("Right "), let name = names[String(cap.dropFirst(6))] else { return cap }
        return "right " + name
    }

    var body: some View {
        let name = Self.name(of: cap)
        let symbol = name == cap ? nil : cap.split(separator: " ").last.map(String.init)
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        VStack(alignment: .leading) {
            Text(symbol.flatMap { $0.count == 1 ? $0 : nil } ?? " ").font(.system(size: 17)).frame(maxWidth: .infinity, alignment: .trailing)
            Spacer(minLength: 0)
            Text(name).font(tokens.ui(name.count > 2 ? 15 : 19, weight: .medium)).lineLimit(1)
        }
        .foregroundStyle(isDown ? tokens.onPaint : tokens.text)
        .padding(13)
        .frame(width: name.count > 9 ? 136 : (name.count > 3 ? 104 : 88), height: 84)
        .background {
            if isDown { Paint(tokens.primaryPaint()).clipShape(shape) }
            else { shape.fill(tokens.isDark ? tokens.active : tokens.surface) }
        }
        .overlay(shape.strokeBorder(isDown ? .clear : tokens.strongBorder))
        .offset(y: isDown ? 5 : 0)
        .background(Paint(.sky).clipShape(shape).opacity(tokens.isDark ? 0.45 : 1).offset(y: 6))
        .padding(.bottom, 6)
        .animation(reduceMotion ? nil : .spring(response: 0.18, dampingFraction: 0.7), value: isDown)
    }
}

/// Swells once when something becomes true, the way Copy answers with a tick.
struct Pop: ViewModifier {
    let trigger: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var scale: CGFloat = 1

    func body(content: Content) -> some View {
        content.scaleEffect(scale).onChange(of: trigger) {
            guard trigger, !reduceMotion else { return }
            scale = 0.7
            withAnimation(Motion.press) { scale = 1 }
        }
    }
}

/// Lays chips out in rows.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(proposal.width ?? .infinity, subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, point) in zip(subviews, arrange(bounds.width, subviews).points) {
            view.place(at: CGPoint(x: bounds.minX + point.x, y: bounds.minY + point.y), proposal: .unspecified)
        }
    }

    private func arrange(_ width: CGFloat, _ subviews: Subviews) -> (size: CGSize, points: [CGPoint]) {
        var points: [CGPoint] = [], x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width { x = 0; y += row + spacing; row = 0 }
            points.append(CGPoint(x: x, y: y))
            x += size.width + spacing
            row = max(row, size.height)
            widest = max(widest, x - spacing)
        }
        return (CGSize(width: widest, height: y + row), points)
    }
}

/// Records the next shortcut pressed.
struct ShortcutRecorder: View {
    @Binding var shortcut: Shortcut
    let hotkey: HotkeyMonitor
    @StateObject private var recorder = Recorder()
    @Environment(\.tokens) private var tokens

    var body: some View {
        HStack(spacing: 10) {
            if recorder.isRecording {
                Text("Press the keys").font(tokens.bodyFont).foregroundStyle(tokens.secondaryText)
            } else {
                KeyCaps(shortcut: shortcut)
            }
            Button(recorder.isRecording ? "Cancel" : "Change") {
                recorder.isRecording ? recorder.stop() : recorder.start(pausing: hotkey) { shortcut = $0 }
            }
            .buttonStyle(BlockButtonStyle(small: true))
        }
        .onDisappear { recorder.stop() }
    }

    @MainActor
    final class Recorder: ObservableObject {
        @Published private(set) var isRecording = false
        private var monitor: Any?
        private var held = Set<ModifierKey>()
        private var resume: (() -> Void)?

        func start(pausing hotkey: HotkeyMonitor, onCapture: @escaping (Shortcut) -> Void) {
            stop()
            isRecording = true
            held = []
            // The live shortcut would swallow the keys being recorded.
            if hotkey.isRunning {
                hotkey.stop()
                resume = { hotkey.start() }
            }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .keyDown]) { [weak self] event in
                guard let self else { return event }
                if event.type == .keyDown {
                    let modifiers = GenericModifier.set(from: event.modifierFlags)
                    if event.keyCode == 53, modifiers.isEmpty { self.stop(); return nil }
                    let candidate = Shortcut.key(code: Int(event.keyCode), modifiers: modifiers)
                    if candidate.isValid { self.stop(); onCapture(candidate) }
                    return nil
                }
                let now = event.cgEvent.map { ModifierKey.held(in: $0.flags) } ?? []
                if now.isEmpty, !self.held.isEmpty {
                    let keys = self.held
                    self.stop()
                    onCapture(.modifiers(keys))
                } else {
                    self.held.formUnion(now)
                }
                return nil
            }
        }

        func stop() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            isRecording = false
            resume?()
            resume = nil
        }
    }
}
