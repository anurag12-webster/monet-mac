import AppKit
import AVFoundation
import MLXAudioCore
import SwiftUI

/// The window's colours, for a page captured without the window around it.
private struct Themed<Content: View>: View {
    @ViewBuilder let content: Content
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let tokens = ThemeTokens(isDark: colorScheme == .dark)
        content.background(tokens.background).environment(\.tokens, tokens).tint(tokens.accent)
    }
}

/// Command-line checks that run the real app code without a person driving it.
///
///     Monet --snapshot <folder>          every page, light and dark, as PNGs
///     Monet --transcribe <audio> [model] one file through a dictation model
///     Monet --rehearse <audio> [model]   the whole dictation path, plus cancel and recover
///     Monet --install <model>            one catalogue download, start to finish
///     Monet --icon <png>                 the app icon at 1024 px
///     Monet --icons <png>                every interface icon, large and at working size
///     Monet --demo <mp4>                 the welcome tour's typing demo as a video
///     Monet --diarize <audio>            who spoke when, and how fast it was worked out
@MainActor
enum DeveloperTools {
    private static let arguments = ProcessInfo.processInfo.arguments
    static let isRequested = arguments.contains { ["--snapshot", "--transcribe", "--rehearse", "--install", "--icon", "--icons", "--demo", "--diarize"].contains($0) }

    private static func value(after flag: String, offset: Int = 1) -> String? {
        guard let index = arguments.firstIndex(of: flag), arguments.indices.contains(index + offset) else { return nil }
        return arguments[index + offset]
    }

    static func run(_ context: AppContext) {
        // Progress should show even when piped.
        setvbuf(stdout, nil, _IOLBF, 0)
        Task {
            do {
                if let folder = value(after: "--snapshot") { try await snapshot(context, to: URL(fileURLWithPath: folder)) }
                if let path = value(after: "--icon") { try write(AppIconView(), size: NSSize(width: 1024, height: 1024), to: URL(fileURLWithPath: path)) }
                if let path = value(after: "--icons") { try write(IconSheet(), size: NSSize(width: 1120, height: 640), to: URL(fileURLWithPath: path)) }
                if let path = value(after: "--demo") { try await demo(to: URL(fileURLWithPath: path)) }
                if let path = value(after: "--diarize") { try await diarize(URL(fileURLWithPath: path)) }
                if let id = value(after: "--install") { try await install(id) }
                if let path = value(after: "--transcribe") {
                    try await transcribe(context, URL(fileURLWithPath: path), model: value(after: "--transcribe", offset: 2))
                }
                if let path = value(after: "--rehearse") {
                    try await rehearse(context, URL(fileURLWithPath: path), model: value(after: "--rehearse", offset: 2))
                }
                exit(0)
            } catch {
                print("failed: \(error.localizedDescription) (\(error))")
                exit(1)
            }
        }
    }

    private static func demo(to url: URL) async throws {
        try? FileManager.default.removeItem(at: url)
        let fps = 30, width = Int(WelcomeDemoFrame.size.width) * 2, height = Int(WelcomeDemoFrame.size.height) * 2
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
        ])
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        writer.startSession(atSourceTime: .zero)
        let frames = Int(WelcomeDemoFrame.loop * Double(fps))
        for frame in 0..<frames {
            let time = Double(frame) / Double(fps)
            let renderer = ImageRenderer(content: ZStack {
                StageBackground(time: time)
                WelcomeDemoFrame(time: time, shortcut: Preferences.shared.hotkey)
            }.frame(width: WelcomeDemoFrame.size.width, height: WelcomeDemoFrame.size.height))
            renderer.scale = 2
            guard let image = renderer.cgImage, let pool = adaptor.pixelBufferPool else { throw CocoaError(.fileWriteUnknown) }
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
            guard let buffer else { throw CocoaError(.fileWriteUnknown) }
            CVPixelBufferLockBaseAddress(buffer, [])
            let context = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: width, height: height, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
            context?.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            CVPixelBufferUnlockBaseAddress(buffer, [])
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
            adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: CMTimeScale(fps)))
        }
        input.markAsFinished()
        await writer.finishWriting()
        print("demo: \(frames) frames, \(writer.status == .completed ? "written" : writer.error?.localizedDescription ?? "failed")")
    }

    private static func loadCatalog() async throws {
        HubCatalog.shared.refreshIfStale()
        for _ in 0..<200 where HubCatalog.shared.isLoading { try await Task.sleep(for: .milliseconds(100)) }
    }

    /// Times the diarizer the way a live meeting feeds it, then as one recording.
    private static func diarize(_ url: URL) async throws {
        let samples = try loadAudioArray(from: url, sampleRate: 16_000).1.asArray(Float.self)
        let seconds = Double(samples.count) / 16_000
        var started = Date()
        let model = try NemotronDiarizer.load(directory: MeetingEngine.cacheDirectory(for: "mlx-community/Nemotron-3-Diarization"))
        print(String(format: "load %.2fs, %.1fs of audio", Date().timeIntervalSince(started), seconds))
        for (name, latency) in [("live", DiarizationLatency.low), ("whole", .offline), ("live", .low), ("whole", .offline)] {
            let stream = model.makeStream(latency: latency)
            var probabilities: [Float] = [], worst = 0.0
            started = Date()
            for start in stride(from: 0, to: samples.count, by: 8_000) {
                let pass = Date()
                probabilities += model.feed(Array(samples[start..<min(start + 8_000, samples.count)]), stream: stream)
                worst = max(worst, Date().timeIntervalSince(pass))
            }
            probabilities += model.feed([], stream: stream, final: true)
            let took = Date().timeIntervalSince(started)
            // Who leads each tenth of a second, so two runs can be compared.
            let n = model.numSpeakers
            let track = stride(from: 0, to: probabilities.count / n, by: 10).map { frame -> String in
                let row = probabilities[(frame * n)..<(frame * n + n)]
                let best = row.indices.max { row[$0] < row[$1] }!
                return row[best] > 0.5 ? String(best - row.startIndex) : "."
            }.joined()
            print(String(format: "%@: %.2fs, %.0fx real time, slowest half second %.0f ms", name, took, seconds / took, worst * 1000))
            print(track)
        }
    }

    private static func install(_ id: String) async throws {
        try await loadCatalog()
        guard let entry = ModelCatalog.entry(id: id) else { throw SpeechEngineError.notLoaded }
        let store = ModelStore.shared
        store.install(entry)
        var last = -1
        while true {
            try await Task.sleep(for: .milliseconds(300))
            switch store.state(for: entry) {
            case .downloading(let info):
                let percent = Int((info.fraction ?? 0) * 10) * 10
                if percent != last { print("\(percent)%"); last = percent }
            case .installed(let bytes): return print("installed \(entry.name), \(Formatters.bytes(bytes))")
            case .failed(let message): return print("failed: \(message)")
            case .notInstalled: return print("not installed")
            }
        }
    }

    private static func rehearse(_ context: AppContext, _ url: URL, model: String?) async throws {
        try await load(context, model: model)
        let dictation = context.dictation, preferences = Preferences.shared, store = SessionStore.shared
        let samples = try loadAudioArray(from: url, sampleRate: 16_000).1.asArray(Float.self)
        var delivered: String?
        dictation.rehearsal = .init(samples: samples) { delivered = $0 }

        func settle() async throws {
            for _ in 0..<300 where dictation.phase != .idle { try await Task.sleep(for: .milliseconds(100)) }
        }
        func speak() async throws -> Int {
            delivered = nil
            dictation.toggle()
            guard dictation.phase.isListening else { print("didn’t start: \(dictation.problem ?? "unknown")"); return 0 }
            var updates = 0, last = ""
            for _ in 0..<(samples.count / 1_600 + 5) {
                try await Task.sleep(for: .milliseconds(100))
                if dictation.liveText != last { last = dictation.liveText; updates += 1 }
            }
            return updates
        }
        for cleans in [false, true] {
            preferences.formattingEnabled = cleans
            let before = store.sessions.count
            let updates = try await speak()
            let stopped = Date()
            dictation.toggle()
            try await settle()
            print(String(format: "%@ clean=%@: %d live updates, %.2fs after stop, %d saved", dictation.activeModel.name, cleans ? "on" : "off", updates, Date().timeIntervalSince(stopped), store.sessions.count - before))
            print("  \(delivered ?? "nothing delivered; \(dictation.problem ?? "no problem reported")")")
        }
        _ = try await speak()
        dictation.cancel(silently: false)
        print("cancelled: delivered=\(delivered != nil) recoverable=\(dictation.recoverable != nil)")
        dictation.recover()
        try await settle()
        print("recovered: \(delivered ?? "nothing; \(dictation.problem ?? "")") left=\(dictation.recoverable != nil)")
        // A cancelled stream must not leak into the next dictation.
        preferences.formattingEnabled = false
        _ = try await speak()
        dictation.toggle()
        try await settle()
        print("after cancel: \(delivered ?? "nothing")")
    }

    private static func load(_ context: AppContext, model: String?) async throws {
        if let model {
            try await loadCatalog()
            guard ModelCatalog.entry(id: model) != nil else { print("unknown model \(model)"); throw SpeechEngineError.notLoaded }
            Preferences.shared.dictationModelID = model
            try await Task.sleep(for: .milliseconds(100))
        }
        context.dictation.prepare(force: true)
        while context.dictation.readiness == .loading { try await Task.sleep(for: .milliseconds(100)) }
        guard context.dictation.readiness == .ready else {
            print("not ready: \(context.dictation.readiness)")
            throw SpeechEngineError.notLoaded
        }
    }

    private static func transcribe(_ context: AppContext, _ url: URL, model: String?) async throws {
        try await load(context, model: model)
        let samples = try loadAudioArray(from: url, sampleRate: 16_000).1.asArray(Float.self)
        let started = Date()
        let text = try await context.dictation.transcribeWhole(samples)
        print(String(format: "%@: %.1fs of audio in %.2fs", context.dictation.activeModel.name, Double(samples.count) / 16_000, Date().timeIntervalSince(started)))
        print(text)
    }

    // MARK: - Pictures

    private static func snapshot(_ context: AppContext, to folder: URL) async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try await loadCatalog()
        context.dictation.prepare()
        for _ in 0..<100 where context.dictation.readiness == .loading { try await Task.sleep(for: .milliseconds(100)) }
        let height = CGFloat(Double(value(after: "--height") ?? "") ?? 700)
        let width = CGFloat(Double(value(after: "--width") ?? "") ?? 1080)
        let only = value(after: "--page")
        for appearance in [Appearance.dark, .light] {
            Preferences.shared.appearance = appearance
            NSApp.appearance = appearance.nsAppearance
            for page in AppPage.allCases where page != .settings && (only == nil || only == page.rawValue) {
                Preferences.shared.hasCompletedOnboarding = true
                context.router.page = page
                try await capture(RootView(context: context), size: NSSize(width: width, height: height), to: folder.appendingPathComponent("\(page.rawValue)-\(appearance.rawValue).png"))
            }
            for tab in SettingsPage.Tab.allCases where only == nil || only == "settings" {
                context.router.page = .settings
                context.router.settingsTab = tab
                try await capture(RootView(context: context), size: NSSize(width: width, height: height), to: folder.appendingPathComponent("settings-\(tab.rawValue)-\(appearance.rawValue).png"))
            }
            if only == nil || only == "menu" {
                let none = MenuBarPanel.Actions(dictate: {}, meeting: {}, recover: {}, open: { _ in }, quit: {})
                try await capture(MenuBarPanel(context: context, actions: none), size: NSSize(width: 320, height: 220), to: folder.appendingPathComponent("menu-\(appearance.rawValue).png"))
            }
            if only == "switch" {
                // The switch at moments along its way, large enough to inspect.
                let strip = VStack(spacing: 26) {
                    ForEach([0.0, 0.2, 0.4, 0.5, 0.6, 0.8, 1.0], id: \.self) { SwitchFace(progress: $0).scaleEffect(3).frame(width: 132, height: 78) }
                }
                .environment(\.tokens, ThemeTokens(isDark: appearance == .dark))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(ThemeTokens(isDark: appearance == .dark).surface)
                try await capture(strip, size: NSSize(width: 180, height: 740), to: folder.appendingPathComponent("switch-\(appearance.rawValue).png"))
            }
            if only == nil || only == "indicators" {
                try await capture(IndicatorSheet(), size: NSSize(width: 1040, height: 420), to: folder.appendingPathComponent("indicators-\(appearance.rawValue).png"))
            }
            if only == nil {
                Preferences.shared.hasCompletedOnboarding = false
                try await capture(RootView(context: context), size: NSSize(width: width, height: height), to: folder.appendingPathComponent("welcome-\(appearance.rawValue).png"))
                Preferences.shared.hasCompletedOnboarding = true
                for step in 1...2 {
                    try await capture(Themed { WelcomePage(context: context, step: step) }, size: NSSize(width: width, height: height), to: folder.appendingPathComponent("welcome\(step + 1)-\(appearance.rawValue).png"))
                }
            }
        }
    }

    private static func capture(_ view: some View, size: NSSize, to url: URL) async throws {
        let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -9000, y: -9000), size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: view)
        window.contentView = host
        window.orderBack(nil)
        try await Task.sleep(for: .milliseconds(500))
        host.layoutSubtreeIfNeeded()
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return }
        bitmap.size = size
        host.cacheDisplay(in: host.bounds, to: bitmap)
        try bitmap.representation(using: .png, properties: [:])?.write(to: url)
        window.close()
        print(url.lastPathComponent)
    }

    private static func write(_ view: some View, size: NSSize, to url: URL) throws {
        let renderer = ImageRenderer(content: view.frame(width: size.width, height: size.height))
        guard let image = renderer.cgImage else { return }
        try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: url)
    }
}

/// Every indicator style, listening, working and done.
private struct IndicatorSheet: View {
    var body: some View {
        let listening = HUDModel.sample()
        let working = HUDModel.sample()
        working.isListening = false
        working.message = "Cleaning up"
        let done = HUDModel.sample()
        done.isListening = false
        done.summary = "9 words"
        return HStack(spacing: 40) {
            ForEach(HUDStyle.allCases) { style in
                VStack(spacing: 20) {
                    ForEach(Array([listening, working, done].enumerated()), id: \.offset) { _, model in
                        IndicatorFace(style: style, model: model, preferences: .shared, notch: CGRect(x: 0, y: 0, width: 80, height: 32), scale: 1)
                            .frame(width: 460, height: style == .pill ? 120 : 90)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(rgb: 0x8A9A80))
    }
}

private struct IconSheet: View {
    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(130)), count: 8), spacing: 18) {
            ForEach(IconName.allCases, id: \.self) { name in
                VStack(spacing: 8) {
                    HStack(alignment: .bottom, spacing: 10) { Icon(name, size: 72); Icon(name, size: 19) }
                    Text(name.rawValue).font(.system(size: 12))
                }
            }
        }
        .foregroundStyle(.black)
        .overlay(alignment: .bottomTrailing) {
            // The listening state, which a still page never shows.
            HStack(spacing: 30) {
                BigKeys(shortcut: Preferences.shared.hotkey, isDown: true)
                Waveform(levels: (0..<32).map { Float(abs(sin(Double($0) * 0.7)) * 0.9) }, color: .green).frame(width: 190, height: 30)
            }
            .environment(\.tokens, ThemeTokens(isDark: false))
        }
        .padding(20)
        .background(.white)
    }
}
