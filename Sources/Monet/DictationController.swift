import AppKit
import AVFoundation
import Combine
import Foundation
import MLXAudioCore
import MoonshineVoice

private enum ForwardedTranscriptEvent: Sendable {
    case partial(String)
    case completed(String)
    case error(String)
}

private final class TranscriptEventForwarder: TranscriptEventListener, @unchecked Sendable {
    private let handler: @MainActor @Sendable (ForwardedTranscriptEvent) -> Void

    init(handler: @escaping @MainActor @Sendable (ForwardedTranscriptEvent) -> Void) {
        self.handler = handler
    }

    func onLineStarted(_ event: LineStarted) { forward(.partial(event.line.text)) }
    func onLineUpdated(_ event: LineUpdated) { forward(.partial(event.line.text)) }
    func onLineTextChanged(_ event: LineTextChanged) { forward(.partial(event.line.text)) }
    func onLineCompleted(_ event: LineCompleted) { forward(.completed(event.line.text)) }
    func onError(_ event: TranscriptError) { forward(.error(event.error.localizedDescription)) }

    private func forward(_ event: ForwardedTranscriptEvent) {
        let handler = handler
        Task { @MainActor in handler(event) }
    }
}

/// The whole recording, kept in memory for one-pass models and for recovery.
private final class SampleTape: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [Float] = []

    func append(_ samples: [Float]) { lock.withLock { storage.append(contentsOf: samples) } }
    var samples: [Float] { lock.withLock { storage } }
}

/// A live session that reports its whole text so far. Apple's own type only
/// exists on macOS 26, so sessions are held as closures.
private struct LiveSession {
    let append: @Sendable ([Float]) -> Void
    let finish: @Sendable () async throws -> String
    let cancel: @Sendable () -> Void
}

/// How loud the last moments were, oldest first.
@MainActor
final class LevelMeter: ObservableObject {
    @Published private(set) var levels: [Float]

    init(count: Int) { levels = [Float](repeating: 0, count: count) }

    func add(_ level: Float) {
        var next = levels
        next.removeFirst()
        next.append(level)
        levels = next
    }

    func reset() { levels = [Float](repeating: 0, count: levels.count) }
}

/// Shortcut to finished text: microphone, speech model, Clean Up, the
/// vocabulary's replacements, then the app you're in.
///
/// Every session has a number, so a late callback from a cancelled one can
/// never touch the next.
@MainActor
final class DictationController: ObservableObject {
    enum Phase: Equatable {
        case idle
        case listening(handsFree: Bool)
        case transcribing
        case cleaning

        var isListening: Bool { if case .listening = self { true } else { false } }
        var isActive: Bool { self != .idle }
    }

    enum Readiness: Equatable {
        case needsDownload
        case loading
        case ready
        case failed(String)
    }

    struct Lost {
        let samples: [Float]
        let mode: HotkeyMonitor.Binding
        var duration: TimeInterval { Double(samples.count) / 16_000 }
    }

    static let levelCount = 40

    /// Runs the pipeline on a file instead of the microphone, and hands the
    /// text back instead of putting it in someone's document.
    struct Rehearsal {
        let samples: [Float]
        let deliver: (String) -> Void
    }

    var rehearsal: Rehearsal?
    private var typesIntoApp: Bool { typesLive && rehearsal == nil }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var readiness: Readiness = .loading
    @Published private(set) var liveText = ""
    /// Kept apart, so a voice redraws its waveform and nothing else.
    let meter = LevelMeter(count: levelCount)
    @Published private(set) var mode: HotkeyMonitor.Binding = .dictate
    /// What went wrong last, shown in the window until the next dictation.
    @Published private(set) var problem: String?
    /// The last recording that never became text. Memory only.
    @Published private(set) var recoverable: Lost?
    @Published private(set) var retranscribing: UUID?

    let hotkey = HotkeyMonitor()
    let vocabulary = VocabularyStore()

    private let injector = TextInjector()
    private let inserter = TextInserter()
    private let hud: HUDController
    private let preferences: Preferences
    private let store: SessionStore
    private let cleanUp: CleanUpCenter

    private var speech: SpeechEngine?
    private var forwarder: TranscriptEventForwarder?
    private var preparing: Task<Void, Never>?
    private var preparedID: String?

    private var generation = 0
    private var capture: AudioCaptureEngine?
    private var tape = SampleTape()
    private var chunks: ChunkBuffer?
    private var pump: Task<Void, Never>?
    private var live: LiveSession?
    private var tiny: TinySpeechEngine?
    private var maxDuration: Task<Void, Never>?
    private var typesLive = false
    /// Drops what a cancelled Moonshine stream still has to say.
    private var muted = false
    private var lines: [String] = []
    private var partial = ""
    private var startedAt = Date()
    private var peak: Float = 0
    private var recording: (url: URL, fileName: String)?
    private var target: NSRunningApplication?
    private var pressedAt = Date.distantPast
    private var cancellables: Set<AnyCancellable> = []

    /// A tap shorter than this keeps listening in "Hold or tap".
    private static let tapThreshold: TimeInterval = 0.3
    /// Typing this soon after a modifier-only shortcut means it was a chord.
    private static let chordWindow: TimeInterval = 0.8
    /// Keep recording a moment after release so the last syllable survives.
    private static let tail: Duration = .milliseconds(180)
    /// Loudest 40 ms below about -45 dB: nobody spoke.
    private static let speechLevel: Float = 0.2

    init(hud: HUDController, preferences: Preferences = .shared, store: SessionStore = .shared, cleanUp: CleanUpCenter = .shared) {
        self.hud = hud
        self.preferences = preferences
        self.store = store
        self.cleanUp = cleanUp
        hotkey.onEvent = { [weak self] in self?.handle($0) }

        preferences.$hotkey.sink { [weak self] in self?.hotkey.shortcut = $0 }.store(in: &cancellables)
        preferences.$editShortcut.sink { [weak self] in self?.hotkey.editShortcut = $0 }.store(in: &cancellables)
        // @Published fires before the value lands, so hop once.
        preferences.$dictationModelID.dropFirst().removeDuplicates().receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.prepare(force: true) }.store(in: &cancellables)
        ModelStore.shared.$states.receive(on: RunLoop.main).sink { [weak self] _ in
            guard let self else { return }
            let installed = ModelStore.shared.isInstalled(self.activeModel)
            if installed, self.readiness == .needsDownload { self.prepare() }
            if !installed, self.readiness == .ready { self.prepare(force: true) }
        }.store(in: &cancellables)
    }

    var activeModel: ModelEntry {
        ModelCatalog.entry(id: preferences.dictationModelID) ?? ModelCatalog.entry(id: ModelCatalog.defaultDictationModelID)!
    }

    var wordCount: Int {
        lines.reduce(DictationSession.countWords(in: partial)) { $0 + DictationSession.countWords(in: $1) }
    }

    // MARK: - Model

    func prepare(force: Bool = false) {
        let entry = activeModel
        if !force, preparedID == entry.id, readiness == .ready || readiness == .loading { return }
        if phase.isActive { cancel(silently: true) }

        let previous = preparing
        previous?.cancel()
        speech?.close()
        speech = nil
        forwarder = nil
        tiny = nil
        STTEngine.shared.unload()
        preparedID = entry.id

        guard ModelStore.shared.isInstalled(entry) else {
            readiness = .needsDownload
            return
        }
        readiness = .loading
        preparing = Task {
            await previous?.value
            guard !Task.isCancelled else { return }
            do {
                switch entry.backend {
                case .appleSpeech:
                    break
                case .tiny:
                    let directory = ModelStore.shared.directory(for: entry)
                    let engine = try await Task.detached(priority: .userInitiated) { try TinySpeechEngine(directory: directory) }.value
                    guard !Task.isCancelled else { return }
                    tiny = engine
                case .moonshine(let arch):
                    try await loadMoonshine(entry, arch: arch)
                default:
                    try await STTEngine.shared.prepare(entry)
                }
                guard !Task.isCancelled else { return }
                readiness = .ready
                AppLogger.log("dictation model ready: \(entry.id)")
            } catch {
                guard !Task.isCancelled else { return }
                readiness = .failed(error.localizedDescription)
                AppLogger.log("dictation model failed: \(entry.id) — \(error.localizedDescription)")
            }
        }
    }

    private func loadMoonshine(_ entry: ModelEntry, arch: ModelArch) async throws {
        let root = ModelStore.shared.directory(for: entry)
        let path = root.path
        let engine = try await ModelLoadGate.shared.run {
            try await Task.detached(priority: .userInitiated) { try SpeechEngine(modelPath: path, modelArch: arch) }.value
        }
        guard !Task.isCancelled else {
            engine.close()
            return
        }
        let forwarder = TranscriptEventForwarder { [weak self] in self?.handle($0) }
        engine.addListener(forwarder)
        self.forwarder = forwarder
        speech = engine
    }

    func shutdown() {
        hotkey.stop()
        if phase.isActive { cancel(silently: true) }
        speech?.close()
        speech = nil
    }

    // MARK: - Shortcut

    private func handle(_ event: HotkeyMonitor.Event) {
        let now = Date()
        switch event {
        case .pressed(let binding):
            switch phase {
            case .idle:
                pressedAt = now
                start(handsFree: preferences.activationMode == .toggle, mode: binding)
            case .listening(handsFree: true) where binding == mode:
                stop()
            default:
                break
            }
        case .released(let binding):
            guard binding == mode, phase == .listening(handsFree: false) else { return }
            if preferences.activationMode == .automatic, now.timeIntervalSince(pressedAt) < Self.tapThreshold {
                phase = .listening(handsFree: true)
            } else {
                stop()
            }
        case .interrupted(let binding):
            if binding == mode, phase.isListening, now.timeIntervalSince(startedAt) < Self.chordWindow { cancel(silently: true) }
        case .escape:
            if phase.isActive { cancel(silently: false) }
        }
    }

    /// For buttons and menu items.
    func toggle() {
        if phase.isListening { stop() } else if phase == .idle { start(handsFree: true, mode: .dictate) }
    }

    // MARK: - Listening

    private func start(handsFree: Bool, mode: HotkeyMonitor.Binding) {
        problem = nil
        switch rehearsal == nil ? AVCaptureDevice.authorizationStatus(for: .audio) : .authorized {
        case .authorized: break
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { _ in }
            return fail("Allow the microphone, then try again")
        default: return fail("Monet can’t use the microphone. Turn it on in System Settings.")
        }
        switch readiness {
        case .ready: break
        case .loading: return fail("The model is still loading")
        case .needsDownload: return fail("Download a speech model first")
        case .failed(let message): return fail(message)
        }
        guard !MeetingEngine.shared.isRecording else { return fail("Stop the meeting before dictating") }
        if mode == .edit, cleanUp.voiceEditEngine == nil { return fail("Connect a model for voice edits in Writing") }

        generation += 1
        let generation = generation
        self.mode = mode
        lines = []
        partial = ""
        liveText = ""
        peak = 0
        meter.reset()
        startedAt = Date()
        target = FocusedApp.current()
        let isOwnWindow = target?.processIdentifier == ProcessInfo.processInfo.processIdentifier
        typesLive = mode == .dictate && preferences.typeAsYouSpeak && !shouldClean && (rehearsal != nil || (AXIsProcessTrusted() && !isOwnWindow))

        let tape = SampleTape()
        self.tape = tape
        recording = preferences.recordingEnabled && rehearsal == nil ? store.newRecordingURL(startedAt: startedAt) : nil

        do {
            let feed: @Sendable ([Float]) -> Void
            switch activeModel.backend {
            case .appleSpeech, .tiny:
                let onPartial: @Sendable (String) -> Void = { [weak self] text in
                    Task { @MainActor in
                        guard let self, self.generation == generation, self.phase.isListening else { return }
                        self.receivePartial(text)
                    }
                }
                let session = activeModel.backend == .appleSpeech ? try makeAppleSession(onPartial: onPartial) : try makeTinySession(onPartial: onPartial)
                live = session
                feed = session.append
            case .moonshine:
                guard let speech else { throw SpeechEngineError.notLoaded }
                try speech.start()
                // Leftover events were queued before this, so they stay muted.
                Task { self.muted = false }
                feed = { [weak speech] in speech?.addAudio($0, sampleRate: 16_000) }
            default:
                let buffer = ChunkBuffer(sampleRate: 16_000)
                chunks = typesLive ? buffer : nil
                feed = { [typesLive] in if typesLive { buffer.append($0) } }
            }

            let capture = AudioCaptureEngine(
                onAudio: { samples, _ in
                    tape.append(samples)
                    feed(samples)
                },
                onLevel: { [weak self] level in
                    Task { @MainActor in
                        guard let self, self.generation == generation, self.phase.isListening else { return }
                        self.peak = max(self.peak, level)
                        self.meter.add(level)
                        self.hud.update(level: level)
                    }
                }
            )
            if typesIntoApp { injector.begin() }
            if let rehearsal {
                play(rehearsal.samples, generation: generation) {
                    tape.append($0)
                    feed($0)
                }
            } else {
                try capture.start(deviceUID: preferences.inputDeviceUID, recordingURL: recording?.url)
                self.capture = capture
            }
        } catch {
            AppLogger.log("dictation start failed: \(error.localizedDescription)")
            tearDown()
            discardRecording()
            return fail("The microphone didn’t start. \(error.localizedDescription)")
        }

        phase = .listening(handsFree: handsFree)
        hotkey.capturesEscape = preferences.escapeToCancel
        hud.show()
        if rehearsal == nil { SoundPlayer.play(.start, preferences: preferences) }
        if chunks != nil { startPump() }

        // Warm the rewriting model while the person is still talking.
        if let engine = mode == .edit ? cleanUp.voiceEditEngine : (shouldClean ? preferences.cleanUpEngine : nil) {
            let cleaner = cleanUp.cleaner(for: engine)
            Task { try? await cleaner.prepare() }
        }
        maxDuration = Task {
            try? await Task.sleep(for: .seconds(600))
            if !Task.isCancelled, self.generation == generation, phase.isListening { stop() }
        }
        AppLogger.log("dictation started; live=\(typesLive) edit=\(mode == .edit)")
    }

    /// Feeds a recording in at the pace it was spoken.
    private func play(_ samples: [Float], generation: Int, into feed: @escaping ([Float]) -> Void) {
        Task {
            for start in stride(from: 0, to: samples.count, by: 1_600) {
                guard self.generation == generation, phase.isListening else { return }
                let slice = Array(samples[start..<min(start + 1_600, samples.count)])
                feed(slice)
                let loudest = slice.map(abs).max() ?? 0
                peak = max(peak, loudest)
                meter.add(loudest)
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }

    private func makeAppleSession(onPartial: @escaping @Sendable (String) -> Void) throws -> LiveSession {
        guard #available(macOS 26.0, *), AppleSpeechEngine.isSupported else { throw SpeechEngineError.unavailableOnThisMac }
        let options = RecognitionOptions(vocabulary: vocabulary.words, language: preferences.language)
        let session = AppleSpeechSession(options: options, onPartial: onPartial)
        return LiveSession(append: { session.append($0) }, finish: { try await session.finish() }, cancel: { session.cancel() })
    }

    private func makeTinySession(onPartial: @escaping @Sendable (String) -> Void) throws -> LiveSession {
        guard let tiny else { throw SpeechEngineError.notLoaded }
        try tiny.start(language: preferences.language, onText: onPartial)
        return LiveSession(append: { tiny.append($0) }, finish: { try await tiny.finish() }, cancel: { tiny.cancel() })
    }

    private func handle(_ event: ForwardedTranscriptEvent) {
        guard phase.isActive, !muted else { return }
        switch event {
        case .error(let message):
            AppLogger.log("transcription error: \(message)")
        case .partial(let text):
            receivePartial(text)
        case .completed(let text):
            commit(text)
        }
    }

    private func receivePartial(_ raw: String) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        partial = text
        if typesIntoApp { injector.updatePartial(text) }
        showLive()
    }

    private func commit(_ raw: String) {
        let text = TextPolisher.applyReplacements(vocabulary.replacements, to: TextPolisher.clean(raw))
        partial = ""
        guard !text.isEmpty else { return }
        lines.append(text)
        if typesIntoApp { injector.complete(text) }
        showLive()
    }

    private func showLive() {
        liveText = (lines + [partial]).filter { !$0.isEmpty }.joined(separator: " ")
        // Everything so far, so the indicator can show the end of the sentence.
        hud.update(transcript: liveText, wordCount: wordCount)
    }

    /// Commits a stretch of speech every few seconds for models that can't stream.
    private func startPump() {
        pump = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(300))
                guard !Task.isCancelled, let self else { return }
                await self.drain(seconds: self.preferences.chunkCommitSeconds, generation: self.generation)
            }
        }
    }

    private func drain(seconds: Double, generation: Int) async {
        while self.generation == generation, let chunk = chunks?.take(minimum: Int(seconds * 16_000)) {
            let text = (try? await STTEngine.shared.transcribe(chunk.samples, language: preferences.language)) ?? ""
            guard self.generation == generation else { return }
            commit(text)
        }
    }

    // MARK: - Finishing

    func stop() {
        guard phase.isListening else { return }
        let generation = generation
        maxDuration?.cancel()
        phase = .transcribing

        Task {
            try? await Task.sleep(for: Self.tail)
            guard self.generation == generation else { return }
            capture?.stop()
            capture = nil
            if rehearsal == nil { SoundPlayer.play(.stop, preferences: preferences) }
            hud.work(typesLive ? nil : "Transcribing")
            let samples = tape.samples
            let duration = Double(samples.count) / 16_000

            guard duration > 0.3, peak >= Self.speechLevel else {
                tearDown()
                discardRecording()
                finish()
                return
            }
            do {
                let raw = try await transcript(samples: samples, duration: duration, generation: generation)
                guard self.generation == generation else { return }
                tearDown()
                recoverable = nil
                try await deliver(raw: raw, duration: duration, generation: generation)
            } catch {
                guard self.generation == generation else { return }
                AppLogger.log("dictation failed: \(error.localizedDescription)")
                recoverable = Lost(samples: samples, mode: mode)
                tearDown()
                // Keep the audio: History can run it again.
                saveSession(text: "", raw: nil, duration: duration)
                fail(error is TimeoutError ? "That took too long. Recover it from Home." : error.localizedDescription)
            }
        }
    }

    /// The final text from whichever engine was listening.
    private func transcript(samples: [Float], duration: TimeInterval, generation: Int) async throws -> String {
        let timeout = max(30, duration * 2)
        switch activeModel.backend {
        case .appleSpeech, .tiny:
            guard let live else { throw SpeechEngineError.notLoaded }
            let text = try await withTimeout(seconds: timeout, live.finish)
            guard self.generation == generation else { return "" }
            partial = ""
            commit(text)
            return lines.joined(separator: " ")
        case .moonshine:
            if let speech { await Task.detached { speech.stop() }.value }
            // The trailing events hop through the main actor one by one.
            try? await Task.sleep(for: .milliseconds(150))
            guard self.generation == generation else { return "" }
            if !partial.isEmpty { commit(partial) }
            return lines.joined(separator: " ")
        default:
            if chunks != nil {
                pump?.cancel()
                await pump?.value
                await drain(seconds: 0.4, generation: generation)
                return lines.joined(separator: " ")
            }
            let language = preferences.language
            return try await withTimeout(seconds: timeout) { try await STTEngine.shared.transcribe(samples, language: language) }
        }
    }

    private func deliver(raw: String, duration: TimeInterval, generation: Int) async throws {
        let heard = TextPolisher.clean(raw)
        if typesIntoApp { injector.finish() }
        guard !heard.isEmpty else {
            discardRecording()
            finish()
            return
        }
        if mode == .edit {
            try await deliverEdit(instruction: heard, duration: duration, generation: generation)
            return
        }
        guard !typesLive else {
            rehearsal?.deliver(heard)
            saveSession(text: heard, raw: nil, duration: duration)
            finish(words: DictationSession.countWords(in: heard))
            return
        }

        let text = await cleaned(heard, generation: generation)
        guard self.generation == generation else { return }
        guard !text.isEmpty else {
            discardRecording()
            finish()
            return
        }
        var copied = false
        if let rehearsal {
            rehearsal.deliver(text)
        } else {
            copied = await inserter.insert(spaced(text), restoreClipboard: preferences.restoreClipboard) == .copiedToClipboard
        }
        guard self.generation == generation else { return }
        saveSession(text: text, raw: text == heard ? nil : heard, duration: duration)
        finish(words: DictationSession.countWords(in: text))
        if copied { hud.flash(message: "Copied. Press ⌘V to paste.") }
    }

    /// Clean Up, then the vocabulary. Falls back to what was heard, because
    /// losing someone's words is worse than leaving an "um" in.
    private func cleaned(_ heard: String, generation: Int) async -> String {
        var text = heard
        if shouldClean {
            phase = .cleaning
            hud.work("Cleaning up")
            let engine = preferences.cleanUpEngine
            let rule = preferences.appStyles.first { $0.bundleID == target?.bundleIdentifier }
            let context: FormatContext = rule?.style == .code ? .code
                : (preferences.emailInMailApps && Self.mailApps.contains(target?.bundleIdentifier ?? "") ? .email : .general)
            let style = rule?.style.formatStyle ?? preferences.formatStyle
            let lists = preferences.allowLists && context != .code
            let cleaner = cleanUp.cleaner(for: engine)
            do {
                let output = TextPolisher.clean(try await withTimeout(seconds: 20) {
                    try await cleaner.format(heard, style: style, allowLists: lists, context: context)
                })
                if TextPolisher.isPlausibleRewrite(output, of: heard) { text = output }
            } catch {
                problem = "Clean Up was skipped. " + (error is TimeoutError ? "\(engine.title) took too long." : error.localizedDescription)
                AppLogger.log("clean up failed: \(error.localizedDescription)")
            }
            if engine == .s1Mini { cleanUp.releaseLocalModel() }
        }
        return TextPolisher.applyReplacements(vocabulary.replacements, to: text)
    }

    private func deliverEdit(instruction: String, duration: TimeInterval, generation: Int) async throws {
        guard let engine = cleanUp.voiceEditEngine, let editor = cleanUp.cleaner(for: engine) as? any VoiceEditor else {
            return fail("Connect a model for voice edits in Writing")
        }
        phase = .cleaning
        hud.work("Editing")
        let selection = await SelectionReader.read()
        guard self.generation == generation else { return }
        let app = target?.localizedName
        let result = try await withTimeout(seconds: 30) {
            try await editor.edit(selection: selection, instruction: instruction, appName: app)
        }
        guard self.generation == generation else { return }
        guard !result.isEmpty else { return fail("\(engine.title) returned nothing") }
        _ = await inserter.insert(selection == nil ? spaced(result) : result, restoreClipboard: preferences.restoreClipboard)
        guard self.generation == generation else { return }
        saveSession(text: result, raw: instruction, duration: duration, isEdit: true)
        finish(words: DictationSession.countWords(in: result))
    }

    private func spaced(_ text: String) -> String {
        preferences.addTrailingSpace && !text.hasSuffix("\n") ? text + " " : text
    }

    var shouldClean: Bool {
        guard preferences.formattingEnabled, cleanUp.isReady(preferences.cleanUpEngine) else { return false }
        // The rules and S1-mini only know English.
        return preferences.cleanUpEngine.isCloud || (preferences.language ?? "en").hasPrefix("en")
    }

    // MARK: - Cancel and recover

    func cancel(silently: Bool) {
        guard phase.isActive else { return }
        generation += 1
        capture?.stop()
        let lost = Lost(samples: tape.samples, mode: mode)
        if !silently, lost.duration >= 3, peak >= Self.speechLevel { recoverable = lost }
        live?.cancel()
        if phase.isListening { speech?.stopSoon() }
        muted = true
        if typesIntoApp { injector.finish() }
        tearDown()
        discardRecording()
        finish()
    }

    /// Runs the lost recording again and puts it where the cursor is now.
    func recover() {
        guard phase == .idle, readiness == .ready, let lost = recoverable else { return }
        generation += 1
        let generation = generation
        mode = lost.mode
        lines = []
        partial = ""
        typesLive = false
        problem = nil
        startedAt = Date().addingTimeInterval(-lost.duration)
        phase = .transcribing
        hud.show()
        hud.work("Transcribing")
        Task {
            // The window or menu has focus right now; give it back first.
            if rehearsal == nil, NSApp.isActive { NSApp.hide(nil) }
            try? await Task.sleep(for: .milliseconds(250))
            target = FocusedApp.current()
            do {
                let raw = try await transcribeWhole(lost.samples)
                guard self.generation == generation else { return }
                recoverable = nil
                try await deliver(raw: raw, duration: lost.duration, generation: generation)
            } catch {
                guard self.generation == generation else { return }
                fail(error.localizedDescription)
            }
        }
    }

    /// Runs a saved recording through the current model.
    func retranscribe(_ session: DictationSession) {
        guard retranscribing == nil, phase == .idle, readiness == .ready, let url = store.url(for: session) else { return }
        retranscribing = session.id
        Task {
            defer { retranscribing = nil }
            do {
                let samples = try await Task.detached { try loadAudioArray(from: url, sampleRate: 16_000).1.asArray(Float.self) }.value
                let heard = TextPolisher.clean(try await transcribeWhole(samples))
                let text = TextPolisher.applyReplacements(vocabulary.replacements, to: heard)
                store.update(sessionID: session.id, transcript: text, rawTranscript: text == heard ? nil : heard, modelName: activeModel.name)
            } catch {
                problem = "Couldn’t transcribe that recording. \(error.localizedDescription)"
            }
        }
    }

    func transcribeWhole(_ samples: [Float]) async throws -> String {
        switch activeModel.backend {
        case .appleSpeech:
            let session = try makeAppleSession { _ in }
            session.append(samples)
            return try await withTimeout(seconds: max(60, Double(samples.count) / 16_000), session.finish)
        case .tiny:
            guard let tiny else { throw SpeechEngineError.notLoaded }
            let language = preferences.language
            return try await Task.detached { try tiny.transcribe(samples, language: language) }.value
        case .moonshine:
            guard let speech else { throw SpeechEngineError.notLoaded }
            return try await Task.detached { try speech.transcribe(samples) }.value
        default:
            return try await STTEngine.shared.transcribe(samples, language: preferences.language)
        }
    }

    // MARK: - Ending

    private func saveSession(text: String, raw: String?, duration: TimeInterval, isEdit: Bool = false) {
        var session = DictationSession(
            startedAt: startedAt,
            duration: duration,
            transcript: preferences.keepTranscripts ? text : "",
            audioFileName: recording?.fileName,
            targetApp: target?.localizedName
        )
        // Counts survive even when the words themselves aren't kept.
        session.wordCount = DictationSession.countWords(in: text)
        session.characterCount = text.count
        session.sentenceCount = DictationSession.countSentences(in: text)
        session.rawTranscript = preferences.keepTranscripts ? raw : nil
        session.modelName = activeModel.name
        session.isVoiceEdit = isEdit ? true : nil
        recording = nil
        store.add(session)
    }

    private func discardRecording() {
        if let url = recording?.url { try? FileManager.default.removeItem(at: url) }
        recording = nil
    }

    private func tearDown() {
        capture?.stop()
        capture = nil
        pump?.cancel()
        pump = nil
        chunks = nil
        live = nil
        maxDuration?.cancel()
        tape = SampleTape()
    }

    private func finish(words: Int = 0) {
        phase = .idle
        hotkey.capturesEscape = false
        liveText = ""
        meter.reset()
        hud.hide(wordCount: words)
    }

    private func fail(_ message: String) {
        phase = .idle
        hotkey.capturesEscape = false
        liveText = ""
        problem = message
        hud.flash(message: message)
        SoundPlayer.play(.error, preferences: preferences)
    }

    private static let mailApps: Set<String> = [
        "com.apple.mail", "com.microsoft.Outlook", "com.readdle.smartemail-Mac", "com.superhuman.electron",
        "com.mimestream.Mimestream", "it.bloop.airmail2", "io.canarymail.mac", "com.hey.app.desktop",
    ]
}
