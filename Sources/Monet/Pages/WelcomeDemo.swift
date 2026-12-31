import SwiftUI

// The welcome tour's moving pictures. Everything here is worked out from the
// time alone, so it loops smoothly and any moment can be rendered to a video.

private enum Stage {
    static let size = CGSize(width: 430, height: 660)
    static let paper = Color(rgb: 0xFBFAF6)
    static let ink = Color(rgb: 0x1F1E1B)
    static let faint = Color(rgb: 0x8A877E)
    static let leaf = Color(rgb: 0xF6B9CB)
    static let moss = Color(rgb: 0x40599C)
    static let light = ThemeTokens(isDark: false)

    /// 0 before `start`, 1 after `start + length`, eased in between.
    static func ramp(_ t: Double, _ start: Double, _ length: Double) -> Double {
        let x = min(1, max(0, (t - start) / length))
        return x * x * (3 - 2 * x)
    }

    /// Like `ramp`, but overshoots a little and settles, like a spring.
    static func spring(_ t: Double, _ start: Double, _ length: Double) -> Double {
        let x = min(1, max(0, (t - start) / length)) - 1
        return 1 + x * x * (2.6 * x + 1.6)
    }

    /// A voice: uneven bar heights that move while `energy` is above zero.
    static func voice(_ t: Double, energy: Double, bars: Int = 30) -> [Float] {
        (0..<bars).map { index in
            let i = Double(index)
            let swing = abs(sin(t * 8.5 + i * 0.73) * sin(t * 5.1 + i * 0.29 + 1))
            return Float(0.1 + energy * (0.12 + 0.82 * swing))
        }
    }
}

/// Words that arrive one at a time, with a caret after the newest. Words yet to
/// come hold their place, so nothing reflows while it types.
private struct TypedWords: View {
    let words: [String]
    let t: Double
    let start: Double
    let pace: Double
    var size: CGFloat = 15
    var color = Stage.ink
    var caret = Stage.moss
    var struck: Set<Int> = []
    var strike: Double = 0

    var body: some View {
        let newest = words.indices.last { t >= start + Double($0) * pace }
        let typing = t < start + Double(words.count) * pace
        FlowLayout(spacing: size * 0.28) {
            ForEach(words.indices, id: \.self) { index in
                let here = Stage.ramp(t, start + Double(index) * pace, 0.22)
                let dropped = struck.contains(index) ? strike : 0
                Text(words[index])
                    .font(Stage.light.ui(size, weight: .medium))
                    .foregroundStyle(color)
                    .strikethrough(dropped > 0.5, color: Color(rgb: 0xC0553B))
                    .opacity(here * (1 - 0.65 * dropped))
                    .blur(radius: (1 - here) * 4)
                    .offset(y: (1 - here) * 5)
                    .overlay(alignment: newest == nil ? .leading : .trailing) {
                        if index == (newest ?? 0) {
                            Capsule(style: .circular).fill(caret).frame(width: 2, height: size * 1.2)
                                .offset(x: newest == nil ? -1 : 3)
                                .opacity(typing || sin(t * 6.5) > 0 ? 1 : 0)
                        }
                    }
            }
        }
    }
}

/// An app window on the stage.
private struct DemoWindow<Content: View>: View {
    let title: String
    var badge: Double? = nil
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                HStack(spacing: 6) {
                    ForEach([0xED6A5E, 0xF4BF4F, 0x61C554], id: \.self) { Circle().fill(Color(rgb: UInt32($0))).frame(width: 9, height: 9) }
                    Spacer()
                    if let badge {
                        HStack(spacing: 4) { Icon(.sparkle, size: 11); Text("Clean up") }
                            .font(Stage.light.ui(10.5, weight: .semibold))
                            .foregroundStyle(badge > 0.5 ? Stage.paper : Stage.moss)
                            .padding(.horizontal, 8).frame(height: 20)
                            .background(Capsule(style: .circular).fill(Stage.moss.opacity(0.12 + 0.88 * badge)))
                            .scaleEffect(1 + 0.12 * sin(badge * .pi))
                    }
                }
                Text(title).font(Stage.light.ui(12, weight: .semibold)).foregroundStyle(Stage.faint)
            }
            .padding(.horizontal, 14).frame(height: 36)
            Rectangle().fill(Color.black.opacity(0.07)).frame(height: 1)
            content
        }
        .frame(width: 354, height: 270, alignment: .top)
        .background(Stage.paper)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .compositingGroup()
        .shadow(color: .black.opacity(0.35), radius: 26, y: 18)
    }
}

/// One thing said into one app.
private struct Scene {
    enum Kind { case message, mail, note }

    let kind: Kind
    let words: [String]
    var tidied: [String] = []
    var fillers: Set<Int> = []

    static let pace = 0.23
    static let speakStart = 1.25
    var release: Double { Self.speakStart + Double(words.count) * Self.pace + 0.3 }
    var length: Double { release + (kind == .note ? 3.1 : 2.4) }

    static let all = [
        Scene(kind: .message, words: "Yes! See you at one. I’ll grab the table by the window.".split(separator: " ").map(String.init)),
        Scene(kind: .mail, words: "Can we move the design review to Thursday? I want the new icons in first.".split(separator: " ").map(String.init)),
        Scene(kind: .note, words: "um so ship the uh welcome screen on friday".split(separator: " ").map(String.init),
              tidied: "So ship the welcome screen on Friday.".split(separator: " ").map(String.init), fillers: [0, 4]),
    ]
    static let loop = all.reduce(0) { $0 + $1.length }
}

/// The whole demonstration at one moment.
struct WelcomeDemoFrame: View {
    let time: Double
    let shortcut: Shortcut

    static var loop: Double { Scene.loop }
    static var size: CGSize { Stage.size }
    /// A finished moment, for when motion is turned off.
    static var still: Double { Scene.all[0].length - 0.7 }

    var body: some View {
        var u = time.truncatingRemainder(dividingBy: Scene.loop)
        var index = 0
        while u >= Scene.all[index].length { u -= Scene.all[index].length; index += 1 }
        let scene = Scene.all[index]

        let speaking = Stage.ramp(u, Scene.speakStart - 0.15, 0.25) * (1 - Stage.ramp(u, scene.release - 0.3, 0.3))
        let held = u >= 0.75 && u < scene.release
        let enter = Stage.spring(u, 0, 0.7), leave = Stage.ramp(u, scene.length - 0.4, 0.4)
        let pill = Stage.spring(u, 0.8, 0.5) * (1 - Stage.ramp(u, scene.length - 0.55, 0.35))
        let finished = Stage.ramp(u, scene.release + 0.25, 0.3)

        return ZStack {
            window(scene, u)
                .scaleEffect(0.9 + 0.1 * enter - 0.04 * leave)
                .offset(y: 42 * (1 - enter) - 26 * leave + 4 * sin(time * 1.1))
                .opacity(Stage.ramp(u, 0, 0.35) * (1 - leave))
                .position(x: Stage.size.width / 2, y: 225)

            indicator(u, speaking: speaking, finished: finished, words: scene.words.count - scene.fillers.count)
                .scaleEffect(0.7 + 0.3 * pill)
                .opacity(min(1, pill))
                .offset(y: 18 * (1 - pill))
                .position(x: Stage.size.width / 2, y: 418)

            BigKeys(shortcut: shortcut, isDown: held)
                .environment(\.tokens, ThemeTokens(isDark: true))
                .scaleEffect(0.82)
                .position(x: Stage.size.width / 2, y: 505)

            steps(u < Scene.speakStart ? 0 : (u < scene.release ? 1 : 2))
                .position(x: Stage.size.width / 2, y: 590)
        }
        .frame(width: Stage.size.width, height: Stage.size.height)
    }

    // MARK: Windows

    @ViewBuilder private func window(_ scene: Scene, _ u: Double) -> some View {
        switch scene.kind {
        case .message: message(scene, u)
        case .mail: mail(scene, u)
        case .note: note(scene, u)
        }
    }

    private func typed(_ scene: Scene, _ u: Double) -> TypedWords {
        TypedWords(words: scene.words, t: u, start: Scene.speakStart, pace: Scene.pace)
    }

    private func bubble(_ text: String, mine: Bool) -> some View {
        Text(text)
            .font(Stage.light.ui(13.5, weight: .medium))
            .foregroundStyle(mine ? Stage.paper : Stage.ink)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 13).padding(.vertical, 9)
            .background(RoundedRectangle(cornerRadius: 17, style: .continuous).fill(mine ? Stage.moss : Color(rgb: 0xECEAE2)))
            .frame(maxWidth: 250, alignment: mine ? .trailing : .leading)
            .frame(maxWidth: .infinity, alignment: mine ? .trailing : .leading)
    }

    private func message(_ scene: Scene, _ u: Double) -> some View {
        let sent = Stage.spring(u, scene.release + 0.45, 0.5)
        let gone = u >= scene.release + 0.45
        return DemoWindow(title: "Priya") {
            VStack(spacing: 8) {
                bubble("Still on for lunch today?", mine: false)
                if gone {
                    bubble(scene.words.joined(separator: " "), mine: true)
                        .scaleEffect(0.6 + 0.4 * sent, anchor: .bottomTrailing)
                        .offset(y: 46 * (1 - sent))
                        .opacity(min(1, sent * 1.6))
                }
                Spacer(minLength: 0)
                ZStack(alignment: .topLeading) {
                    if gone {
                        Text("Message").font(Stage.light.ui(14)).foregroundStyle(Stage.faint)
                    } else {
                        typed(scene, u)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 13).padding(.vertical, 9)
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.black.opacity(0.14)))
            }
            .padding(14)
        }
    }

    private func mail(_ scene: Scene, _ u: Double) -> some View {
        let press = Stage.ramp(u, scene.release + 0.7, 0.5)
        return DemoWindow(title: "New message") {
            VStack(alignment: .leading, spacing: 0) {
                ForEach([("To", "Priya Raman"), ("Subject", "Design review")], id: \.0) { row in
                    HStack(spacing: 8) {
                        Text(row.0).foregroundStyle(Stage.faint)
                        Text(row.1).foregroundStyle(Stage.ink)
                        Spacer()
                    }
                    .font(Stage.light.ui(12.5, weight: .medium))
                    .padding(.horizontal, 16).frame(height: 31)
                    Rectangle().fill(Color.black.opacity(0.07)).frame(height: 1)
                }
                typed(scene, u).padding(16)
                Spacer(minLength: 0)
                Text("Send").font(Stage.light.ui(12, weight: .semibold)).foregroundStyle(Stage.paper)
                    .padding(.horizontal, 18).frame(height: 28)
                    .background(Capsule(style: .circular).fill(Stage.moss))
                    .scaleEffect(1 - 0.14 * sin(press * .pi))
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(14)
            }
        }
    }

    private func note(_ scene: Scene, _ u: Double) -> some View {
        let strike = Stage.ramp(u, scene.release + 0.35, 0.3)
        let swap = Stage.ramp(u, scene.release + 1.15, 0.45)
        return DemoWindow(title: "Notes", badge: strike) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Friday").font(Stage.light.ui(20, weight: .bold)).foregroundStyle(Stage.ink)
                ZStack(alignment: .topLeading) {
                    TypedWords(words: scene.words, t: u, start: Scene.speakStart, pace: Scene.pace, size: 17, struck: scene.fillers, strike: strike)
                        .opacity(1 - swap)
                        .blur(radius: 6 * swap)
                    TypedWords(words: scene.tidied, t: u, start: 0, pace: 0, size: 17)
                        .opacity(swap)
                        .blur(radius: 6 * (1 - swap))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(18)
        }
    }

    // MARK: Around the window

    private func indicator(_ u: Double, speaking: Double, finished: Double, words: Int) -> some View {
        HStack(spacing: 11) {
            BrandMark(size: 22, voice: Stage.leaf, cursor: .white)
            ZStack {
                SwayingLily(level: speaking, size: CGSize(width: 30, height: 29))
                    .frame(width: 130, height: 22)
                    .opacity(1 - finished)
                HStack(spacing: 5) { Icon(.check, size: 13); Text("\(words) words typed") }
                    .font(Stage.light.ui(12.5, weight: .semibold))
                    .foregroundStyle(Stage.leaf)
                    .scaleEffect(0.7 + 0.3 * finished)
                    .opacity(finished)
            }
            .frame(width: 136)
        }
        .padding(.horizontal, 16).frame(height: 44)
        .background(Capsule(style: .circular).fill(Color(rgb: 0x151514)))
        .overlay(Capsule(style: .circular).strokeBorder(Stage.leaf.opacity(0.14 + 0.5 * speaking * (0.6 + 0.4 * sin(u * 9))), lineWidth: 1.5))
        .shadow(color: Stage.leaf.opacity(0.35 * speaking), radius: 18)
        .shadow(color: .black.opacity(0.3), radius: 12, y: 8)
    }

    private func steps(_ current: Int) -> some View {
        HStack(spacing: 4) {
            ForEach(Array(["Hold", "Speak", "Let go"].enumerated()), id: \.offset) { index, word in
                Text(word)
                    .font(Stage.light.ui(12.5, weight: .semibold))
                    .foregroundStyle(index == current ? Color(rgb: 0x3A1626) : Color.white.opacity(0.55))
                    .padding(.horizontal, 14).frame(height: 28)
                    .background(Capsule(style: .circular).fill(index == current ? Stage.leaf : .clear))
            }
        }
        .padding(4)
        .background(Capsule(style: .circular).fill(Color.black.opacity(0.22)))
    }
}

/// The pond at evening, with light slowly moving across it.
struct StageBackground: View {
    let time: Double

    var body: some View {
        ZStack {
            Water(dark: true)
            Color(rgb: 0x0B1620).opacity(0.28)
            glow(Color(rgb: 0xF6C9D8), 0.22, x: 0.5 + 0.3 * sin(time * 0.31), y: 0.12 + 0.08 * cos(time * 0.23))
            glow(Color(rgb: 0x8FC1E8), 0.2, x: 0.5 - 0.42 * sin(time * 0.21 + 2), y: 0.62 + 0.16 * sin(time * 0.27))
        }
    }

    private func glow(_ color: Color, _ strength: Double, x: Double, y: Double) -> some View {
        RadialGradient(colors: [color.opacity(strength), .clear], center: UnitPoint(x: x, y: y), startRadius: 0, endRadius: 330)
    }
}

/// Step two: the chosen model, writing in a language it knows.
struct ModelDemoFrame: View {
    let time: Double
    let entry: ModelEntry
    let others: [ModelEntry]

    private var lines: [[String]] {
        let english = "Good morning, how are you today?"
        let sentences: [String]
        switch entry.id {
        case "tinyasr-hi-mr-ur": sentences = ["नमस्ते, आज आप कैसे हैं?", "आज हवा बहुत अच्छी है।"]
        case "tinyasr-en-ru-uk": sentences = [english, "Доброе утро, как дела?"]
        default: sentences = [english, "Let’s meet on Thursday afternoon."]
        }
        return sentences.map { $0.split(separator: " ").map(String.init) }
    }

    var body: some View {
        let length = 3.8
        let u = time.truncatingRemainder(dividingBy: length)
        let words = lines[Int(time / length) % lines.count]
        let speaking = Stage.ramp(u, 0.3, 0.25) * (1 - Stage.ramp(u, 0.5 + Double(words.count) * 0.3, 0.35))
        let fade = 1 - Stage.ramp(u, length - 0.35, 0.35)

        VStack(spacing: 30) {
            ZStack {
                // Sound going out from whoever is listening.
                ForEach(0..<3, id: \.self) { ring in
                    let age = (time * 0.45 + Double(ring) / 3).truncatingRemainder(dividingBy: 1)
                    RoundedRectangle(cornerRadius: 30 + 26 * age, style: .continuous)
                        .strokeBorder(Stage.leaf.opacity((1 - age) * (0.15 + 0.35 * speaking)), lineWidth: 1.5)
                        .frame(width: 112 + 120 * age, height: 112 + 120 * age)
                }
                MakerMark(maker: entry.maker, size: 72)
                    .environment(\.tokens, Stage.light)
                    .frame(width: 112, height: 112)
                    .background(RoundedRectangle(cornerRadius: 28, style: .continuous).fill(Stage.paper))
                    .shadow(color: .black.opacity(0.3), radius: 20, y: 12)
                    .offset(y: sin(time * 1.3) * 3)
            }
            .frame(height: 230)
            SwayingLily(level: speaking, size: CGSize(width: 84, height: 80))
                .frame(width: 200, height: 40)
            TypedWords(words: words, t: u, start: 0.4, pace: 0.3, size: 17, color: Stage.paper, caret: Stage.leaf)
                .frame(width: 300, height: 56, alignment: .top)
                .opacity(fade)
            HStack(spacing: 12) {
                ForEach(others) { other in
                    let chosen = other.id == entry.id
                    MakerMark(maker: other.maker, size: 26)
                        .environment(\.tokens, Stage.light)
                        .frame(width: 46, height: 46)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Stage.paper.opacity(chosen ? 1 : 0.18)))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(chosen ? Stage.leaf : .clear, lineWidth: 2))
                        .scaleEffect(chosen ? 1.1 : 1)
                }
            }
        }
        .frame(width: Stage.size.width, height: Stage.size.height)
    }
}

/// Step three: your own keys and your own voice.
struct PracticeStage: View {
    let dictation: DictationController
    @ObservedObject private var meter: LevelMeter
    let shortcut: Shortcut
    let isListening: Bool

    init(dictation: DictationController, shortcut: Shortcut, isListening: Bool) {
        self.dictation = dictation
        meter = dictation.meter
        self.shortcut = shortcut
        self.isListening = isListening
    }

    var body: some View {
        VStack(spacing: 34) {
            SwayingLily(level: Double(meter.levels.suffix(8).reduce(0, +)) / 8, size: CGSize(width: 116, height: 110))
                .frame(width: 280, height: 110)
                .opacity(isListening ? 1 : 0.45)
            BigKeys(shortcut: shortcut, isDown: isListening)
                .environment(\.tokens, ThemeTokens(isDark: true))
            VStack(spacing: 8) {
                Text(isListening ? "Listening" : "Hold the keys and say")
                    .font(Stage.light.ui(13.5, weight: .medium)).foregroundStyle(Stage.leaf)
                Text("“Hello from my Mac.”")
                    .font(Stage.light.ui(21, weight: .semibold)).foregroundStyle(Stage.paper)
            }
        }
    }
}
