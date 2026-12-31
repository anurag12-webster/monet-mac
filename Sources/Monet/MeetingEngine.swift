import AVFoundation
import AppKit
import HuggingFace
import MLX
import MLXAudioCore
import MLXAudioSTT

/// Meet Mode: records the room and transcribes it **while you talk**, with
/// speaker labels and timestamps.
///
/// With Nemotron 3 Diarization selected (the default) this is genuinely live:
/// audio streams into the diarizer every few hundred milliseconds, and each
/// speaker's turn is written by Parakeet the moment it ends. With a plain
/// Parakeet model selected there are no labels, and audio is transcribed in
/// fixed chunks instead. Inference never runs on the main thread.
@MainActor
final class MeetingEngine: ObservableObject {
    static let shared = MeetingEngine()

    enum Status: Equatable {
        case idle
        case loadingModel
        case recording
        case transcribing
        case failed(String)
    }

    /// Seconds of audio per pass when transcribing without speaker labels.
    static let chunkSeconds: Double = 15
    private static let sampleRate: Double = 16_000
    /// How often captured audio is handed to the diarizer.
    private static let pumpInterval: UInt64 = 250_000_000

    @Published private(set) var status: Status = .idle
    @Published private(set) var segments: [SpeakerSegment] = []
    /// The line still being spoken, re-transcribed as it grows.
    @Published private(set) var partialText: String = ""
    @Published private(set) var partialSpeaker: String?
    @Published private(set) var elapsed: TimeInterval = 0
    /// How far the transcript trails the microphone, in seconds.
    @Published private(set) var lag: TimeInterval = 0
    @Published private(set) var isBusy = false

    private var diarizer: NemotronDiarizer?
    private var loadedDiarizer: String?
    private var parakeet: ParakeetModel?
    private var loadedParakeet: String?
    private var live: DiarizedTranscriber?
    /// Fixed when a meeting starts, so changing the setting mid-meeting is safe.
    private var meetingDiarizes = false
    private var processedSeconds: Double = 0

    private var capture: AudioCaptureEngine?
    private var recordingURL: URL?
    private var recordingFileName: String?
    private var startedAt: Date?

    private let buffer = ChunkBuffer(sampleRate: MeetingEngine.sampleRate)

    private var pumpTask: Task<Void, Never>?
    private var tickTimer: Timer?

    private var hud: HUDController?
    private var preferences: Preferences { .shared }
    private var store: SessionStore { .shared }

    var isRecording: Bool { status == .recording }
    var isModelLoaded: Bool { parakeet != nil && (diarizer != nil || !diarizes) }

    private var meetingEntry: ModelEntry? {
        ModelCatalog.entry(id: preferences.meetingModelID)
    }

    /// Nemotron labels speakers; a bare Parakeet selection does not.
    var diarizes: Bool {
        meetingEntry?.diarizes ?? false
    }

    /// Which Parakeet checkpoint writes the words.
    private var transcriptionRepository: String? {
        if case .mlxParakeet(let repository) = meetingEntry?.backend { return repository }
        return ModelCatalog.entry(id: ModelCatalog.meetingTranscriptionModelID)?.mlxRepository
    }

    func attach(hud: HUDController) {
        self.hud = hud
    }

    // MARK: - Model

    /// Where mlx-audio keeps a downloaded snapshot for this repo.
    static func cacheDirectory(for repository: String) -> URL {
        HubCache.default.cacheDirectory
            .appendingPathComponent("mlx-audio")
            .appendingPathComponent(repository.replacingOccurrences(of: "/", with: "_"))
    }

    /// Downloads (with progress) then loads the diarization weights.
    func prepareDiarizer(
        repository: String,
        onProgress: (@MainActor @Sendable (Double) -> Void)? = nil
    ) async throws {
        if loadedDiarizer == repository, diarizer != nil { return }
        AppLogger.log("meet mode: resolving \(repository)")

        guard let repoID = Repo.ID(rawValue: repository) else {
            throw NSError(
                domain: "com.oss.monet.meet",
                code: -2,
                userInfo: [NSLocalizedDescriptionKey: "\(repository) is not a valid Hugging Face repo id."]
            )
        }

        let directory = try await ModelUtils.resolveOrDownloadModel(
            client: HubClient(cache: .default),
            cache: .default,
            repoID: repoID,
            requiredExtension: "safetensors",
            progressHandler: { progress in
                onProgress?(progress.fractionCompleted)
            }
        )

        AppLogger.log("meet mode: loading diarizer from \(directory.lastPathComponent)")
        let box = try await ModelLoadGate.shared.run {
            try await Task.detached(priority: .userInitiated) {
                DiarizerBox(model: try NemotronDiarizer.load(directory: directory))
            }.value
        }
        diarizer = box.model
        loadedDiarizer = repository
        AppLogger.log("meet mode: diarizer ready")
    }

    private func ensureModels() async throws {
        guard let entry = meetingEntry, let transcription = transcriptionRepository else {
            throw NSError(
                domain: "com.oss.monet.meet",
                code: -3,
                userInfo: [NSLocalizedDescriptionKey: "No Meet Mode model selected."]
            )
        }
        if isModelLoaded, loadedParakeet == transcription,
           !diarizes || loadedDiarizer == entry.mlxRepository {
            return
        }

        // A meeting already underway keeps recording; audio queues meanwhile.
        let previous = status
        if status != .recording { status = .loadingModel }
        defer { if status == .loadingModel { status = previous } }

        if diarizes, let repository = entry.mlxRepository {
            try await prepareDiarizer(repository: repository)
        }
        if loadedParakeet != transcription || parakeet == nil {
            parakeet = try await ParakeetEngine.shared.load(repository: transcription)
            loadedParakeet = transcription
        }
    }

    // MARK: - Recording

    private static let missingModels = "Download the meeting models first."

    /// Loading would fetch missing weights by itself; downloads are only ever
    /// started by the person using the app.
    var modelsInstalled: Bool {
        guard let entry = ModelCatalog.entry(id: preferences.meetingModelID), ModelStore.shared.isInstalled(entry) else { return false }
        guard entry.diarizes else { return true }
        return ModelCatalog.entry(id: ModelCatalog.meetingTranscriptionModelID).map(ModelStore.shared.isInstalled) == true
    }

    func toggle() {
        isRecording ? stop() : start()
    }

    func start() {
        switch status {
        case .idle, .failed: break
        case .loadingModel, .recording, .transcribing: return
        }
        guard modelsInstalled else {
            status = .failed(Self.missingModels)
            return
        }

        segments = []
        partialText = ""
        partialSpeaker = nil
        elapsed = 0
        lag = 0
        processedSeconds = 0
        live = nil
        meetingDiarizes = diarizes
        buffer.reset()

        let startedAt = Date()
        let recording = store.newRecordingURL(startedAt: startedAt)
        let engine = AudioCaptureEngine(
            onAudio: { [buffer] samples, _ in
                buffer.append(samples)
            },
            onLevel: { [weak self] level in
                Task { @MainActor in self?.hud?.update(level: level) }
            }
        )

        do {
            try engine.start(deviceUID: preferences.inputDeviceUID, recordingURL: recording.url)
            capture = engine
            self.startedAt = startedAt
            recordingURL = recording.url
            recordingFileName = recording.fileName
            status = .recording
            hud?.show()
            SoundPlayer.play(.start, preferences: preferences)
            startPump()
            startTicking()
            AppLogger.log("meet mode: recording started (diarized=\(diarizes))")
        } catch {
            status = .failed(error.localizedDescription)
            hud?.flash(message: "Microphone unavailable")
            SoundPlayer.play(.error, preferences: preferences)
            AppLogger.log("meet mode: recording failed — \(error.localizedDescription)")
        }
    }

    func stop() {
        guard let capture, let startedAt else { return }
        let duration = capture.stop()
        self.capture = nil
        tickTimer?.invalidate()
        tickTimer = nil
        SoundPlayer.play(.stop, preferences: preferences)
        hud?.hide()
        status = .transcribing
        AppLogger.log("meet mode: recorded \(String(format: "%.1f", duration))s, draining tail")

        let fileName = recordingFileName
        recordingURL = nil
        recordingFileName = nil
        self.startedAt = nil

        Task { [weak self] in
            guard let self else { return }
            // Let the pump finish its current pass, then process the tail.
            self.pumpTask?.cancel()
            await self.pumpTask?.value
            self.pumpTask = nil
            await self.drainRemaining()

            let segments = self.segments
            let transcript = MeetingEngine.transcript(from: segments)
            var session = DictationSession(
                startedAt: startedAt,
                duration: duration,
                transcript: self.preferences.keepTranscripts ? transcript : "",
                audioFileName: fileName,
                targetApp: nil
            )
            session.kind = .meeting
            session.segments = segments
            self.store.add(session)
            self.status = .idle
            self.partialText = ""
            self.partialSpeaker = nil
            self.live = nil
            self.hud?.flash(message: "Meeting saved")
            AppLogger.log("meet mode: saved \(segments.count) segments")
        }
    }

    static func transcript(from segments: [SpeakerSegment]) -> String {
        segments
            .map { "[\(Formatters.clock($0.start))] [\($0.speaker)] \($0.text)" }
            .joined(separator: "\n")
    }

    // MARK: - Live inference

    private func startTicking() {
        tickTimer?.invalidate()
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, let startedAt = self.startedAt else { return }
                self.elapsed = Date().timeIntervalSince(startedAt)
                self.lag = max(0, self.elapsed - self.processedSeconds)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        tickTimer = timer
    }

    /// Diarized: streams whatever has been captured every quarter second.
    /// Plain Parakeet: waits for a full chunk, transcribes it, repeats.
    private func startPump() {
        pumpTask?.cancel()
        pumpTask = Task { [weak self] in
            do {
                try await self?.ensureModels()
            } catch {
                await MainActor.run { self?.abandon(error) }
                return
            }

            while !Task.isCancelled {
                guard let self else { return }
                if self.meetingDiarizes {
                    try? await Task.sleep(nanoseconds: MeetingEngine.pumpInterval)
                    guard !Task.isCancelled, let chunk = self.buffer.take(minimum: 1) else { continue }
                    await self.stream(chunk.samples)
                } else {
                    try? await Task.sleep(nanoseconds: 400_000_000)
                    let needed = Int(MeetingEngine.chunkSeconds * MeetingEngine.sampleRate)
                    guard !Task.isCancelled, let chunk = self.buffer.take(minimum: needed) else { continue }
                    await self.transcribeChunk(chunk.samples, offset: chunk.offset)
                }
            }
        }
    }

    /// The models could not load: stop listening rather than record into nothing.
    private func abandon(_ error: Error) {
        _ = capture?.stop()
        capture = nil
        tickTimer?.invalidate()
        tickTimer = nil
        startedAt = nil
        recordingURL = nil
        recordingFileName = nil
        hud?.hide()
        status = .failed(error.localizedDescription)
        hud?.flash(message: "Meet Mode needs its model")
        SoundPlayer.play(.error, preferences: preferences)
        AppLogger.log("meet mode: model load failed — \(error.localizedDescription)")
    }

    /// Processes whatever is left once recording stops.
    private func drainRemaining() async {
        if meetingDiarizes {
            if let chunk = buffer.take(minimum: 1) {
                await stream(chunk.samples)
            }
            guard let live else { return }
            apply(await live.finish())
            return
        }
        // Under a second of audio is not worth a pass.
        while let chunk = buffer.take(minimum: Int(MeetingEngine.sampleRate)) {
            await transcribeChunk(chunk.samples, offset: chunk.offset)
        }
    }

    private func stream(_ samples: [Float]) async {
        if live == nil {
            guard let diarizer, let parakeet else { return }
            live = DiarizedTranscriber(
                diarizer: DiarizerBox(model: diarizer),
                asr: ParakeetModelBox(model: parakeet),
                latency: .low,
                live: true
            )
        }
        guard let live else { return }
        isBusy = true
        defer { isBusy = false }
        apply(await live.process(samples))
    }

    private func apply(_ update: DiarizedTranscriber.Update) {
        processedSeconds = update.diarizedSeconds
        if !update.segments.isEmpty {
            segments.append(contentsOf: update.segments)
            AppLogger.log("meet mode: +\(update.segments.count) segment(s) at \(Int(update.segments[0].start))s")
        }
        if update.partialChanged {
            partialText = update.partial?.text ?? ""
            partialSpeaker = update.partial?.speaker
        }
    }

    /// Meet Mode without diarization: one unlabelled segment per chunk.
    private func transcribeChunk(_ samples: [Float], offset: Double) async {
        guard let parakeet else { return }
        isBusy = true
        defer { isBusy = false }

        let box = ParakeetModelBox(model: parakeet)
        let text = await Task.detached(priority: .userInitiated) { () -> String in
            box.model.generate(audio: MLXArray(samples)).text
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }.value
        let duration = Double(samples.count) / MeetingEngine.sampleRate
        processedSeconds = offset + duration
        guard !text.isEmpty else { return }
        segments.append(SpeakerSegment(start: offset, end: offset + duration, speaker: "S01", text: text))
        AppLogger.log("meet mode: +1 segment at \(Int(offset))s (parakeet)")
    }

    // MARK: - Transcribing an existing recording

    /// Runs a whole recording through the pipeline in one pass with the
    /// diarizer's offline (30 s window) setting — used for recordings captured
    /// before Meet Mode had a model, and for re-running a meeting.
    func transcribeRecording(session: DictationSession) async {
        guard let url = store.url(for: session) else { return }
        guard modelsInstalled else {
            status = .failed(Self.missingModels)
            return
        }
        status = .transcribing
        do {
            try await ensureModels()
        } catch {
            status = .failed(error.localizedDescription)
            return
        }
        guard let parakeet else { return }
        status = .transcribing

        let samples: [Float]
        do {
            let (_, audio) = try loadAudioArray(from: url, sampleRate: Int(MeetingEngine.sampleRate))
            samples = audio.asArray(Float.self)
        } catch {
            status = .failed(error.localizedDescription)
            AppLogger.log("meet mode: could not read \(url.lastPathComponent) — \(error.localizedDescription)")
            return
        }

        let produced: [SpeakerSegment]
        if let diarizer, diarizes {
            let pipeline = DiarizedTranscriber(
                diarizer: DiarizerBox(model: diarizer),
                asr: ParakeetModelBox(model: parakeet),
                latency: .offline,
                live: false
            )
            var collected: [SpeakerSegment] = []
            let step = Int(30 * MeetingEngine.sampleRate)
            for start in stride(from: 0, to: samples.count, by: step) {
                let slice = Array(samples[start..<min(start + step, samples.count)])
                collected += await pipeline.process(slice).segments
            }
            collected += await pipeline.finish().segments
            produced = collected
        } else {
            let box = ParakeetModelBox(model: parakeet)
            let text = await Task.detached(priority: .userInitiated) { () -> String in
                box.model.generate(audio: MLXArray(samples)).text
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }.value
            produced = text.isEmpty ? [] : [SpeakerSegment(start: 0, end: session.duration, speaker: "S01", text: text)]
        }

        status = .idle
        guard !produced.isEmpty else { return }
        store.update(
            sessionID: session.id,
            transcript: MeetingEngine.transcript(from: produced),
            segments: produced
        )
        AppLogger.log("meet mode: re-transcribed \(session.id) into \(produced.count) segments")
    }
}
