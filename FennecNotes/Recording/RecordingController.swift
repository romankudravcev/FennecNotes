import AVFoundation
import Foundation

/// The three steps after a recording as the user sees them; the details stay in the window.
enum ProcessingStage: Equatable {
    case transcribing, summarizing, saving

    var label: String {
        switch self {
        case .transcribing: return String(localized: "Schreibe Transkript …")
        case .summarizing: return String(localized: "Fasse zusammen …")
        case .saving: return String(localized: "Speichere …")
        }
    }
}

/// Detection → countdown → recording into a new meeting in the library → transcript + summary.
@MainActor
final class RecordingController: ObservableObject {
    @Published private(set) var phase: Phase = .idle
    @Published private(set) var meeting: MeetingRef?
    /// Coarse step while processing, for the overlay: the detailed text is in `phase`.
    @Published private(set) var stage: ProcessingStage = .transcribing
    /// Live transcript and loudness change many times a second while recording. They live in
    /// their own objects so only the views showing them redraw, not the whole window.
    let feed = LiveFeed()
    let levels = LiveLevels()
    var liveMic: LiveText { get { feed.liveMic } set { feed.liveMic = newValue } }
    var liveSystem: LiveText { get { feed.liveSystem } set { feed.liveSystem = newValue } }
    var liveLines: [LiveLine] { get { feed.liveLines } set { feed.liveLines = newValue } }
    var micLevel: Float { get { levels.mic } set { levels.mic = newValue } }
    var systemLevel: Float { get { levels.system } set { levels.system = newValue } }
    /// Finished live phrases of both tracks in the order they were spoken (for the overlay).
    @Published var statusMessage: String?

    @Published var autoRecordTeams = UserDefaults.standard.object(forKey: "autoTeams") as? Bool ?? true {
        didSet { UserDefaults.standard.set(autoRecordTeams, forKey: "autoTeams") }
    }
    @Published var autoRecordSlack = UserDefaults.standard.object(forKey: "autoSlack") as? Bool ?? true {
        didSet { UserDefaults.standard.set(autoRecordSlack, forKey: "autoSlack") }
    }
    @Published var countdownSeconds = UserDefaults.standard.object(forKey: "countdown") as? Int ?? 3 {
        didSet { UserDefaults.standard.set(countdownSeconds, forKey: "countdown") }
    }
    @Published var voiceProcessing = UserDefaults.standard.bool(forKey: "voiceProcessing") {
        didSet { UserDefaults.standard.set(voiceProcessing, forKey: "voiceProcessing") }
    }

    let detector = MeetingDetector()
    private let library: LibraryStore
    /// Where new meetings go (the folder selected in the sidebar).
    var targetFolder: () -> URL? = { nil }
    /// Optional calendar lookup for title and participants.
    var calendar: CalendarService?
    /// Gives the open document for a meeting, so results appear immediately in the window.
    var documentFor: (MeetingRef) -> MeetingDocument

    private let mic = MicRecorder()
    private let tap = ProcessTapRecorder()
    private let transcriber = MeetingTranscriber()
    private let summarizer = AppleSummaryEngine()
    private var countdownTask: Task<Void, Never>?
    private var liveTracks: [LiveTrack] = []
    private var workDir: URL?
    private var startedAt: Date?
    /// A start is under way (permission check, creating the meeting); further starts are ignored.
    private var starting = false
    /// Raw tracks and details of the current take, kept for audio tests (see AudioTestCapture).
    private var testCapture: AudioTestCapture?
    /// Set by `startTest` for the next start only.
    private var pendingTest: (scenario: AudioTestScenario, tapBundleID: String?)?

    init(library: LibraryStore, documentFor: @escaping (MeetingRef) -> MeetingDocument) {
        self.library = library
        self.documentFor = documentFor
        mic.onLevel = { [weak self] level in DispatchQueue.main.async { self?.micLevel = level } }
        tap.onLevel = { [weak self] level in DispatchQueue.main.async { self?.systemLevel = level } }
        detector.onMeetingStarted = { [weak self] app in self?.meetingStarted(app) }
        detector.onMeetingEnded = { [weak self] app in self?.meetingEnded(app) }
        detector.start()
        Task { _ = try? await ModelStore.shared.asr() }   // warm up so live transcription starts instantly
    }

    var isRecording: Bool { if case .recording = phase { return true }; return false }

    // MARK: Detection

    private func meetingStarted(_ app: MeetingApp) {
        let auto = app == .teams ? autoRecordTeams : autoRecordSlack
        guard auto, phase == .idle else { return }
        countdownTask = Task {
            for remaining in stride(from: max(countdownSeconds, 1), through: 1, by: -1) {
                phase = .countdown(app, remaining)
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled { return }
            }
            start(.app(app))
        }
    }

    private func meetingEnded(_ app: MeetingApp) {
        if case .countdown(app, _) = phase { cancelCountdown() }
        if case .recording(.app(app), _) = phase { stop() }
    }

    func cancelCountdown() {
        countdownTask?.cancel()
        countdownTask = nil
        phase = .idle
    }

    func recordNow() {
        guard case .countdown(let app, _) = phase else { return }
        countdownTask?.cancel()
        start(.app(app))
    }

    // MARK: Recording

    /// A take for the audio test protocol: always keeps the raw tracks. `tapBundleID` records the
    /// sound of that process as "the others" (a podcast in Music, QuickTime or the browser),
    /// "teams"/"slack" the real meeting app, "mic" the microphone only.
    func startTest(scenario: AudioTestScenario, tapBundleID: String) {
        guard !isRecording, !starting else { return }
        let title = "Audio-Test \(scenario.title)"
        switch tapBundleID {
        case "mic":
            pendingTest = (scenario, nil)
            start(.micOnly, title: title)
        case "teams", "slack":
            pendingTest = (scenario, nil)
            start(.app(tapBundleID == "slack" ? .slack : .teams), title: title)
        default:
            pendingTest = (scenario, tapBundleID)
            start(.app(.teams), title: title)
        }
    }

    /// Starts with the source last picked at the record button (mic, Teams or Slack).
    func startWithSavedSource() {
        switch UserDefaults.standard.string(forKey: "recordSource") {
        case "teams": start(.app(.teams))
        case "slack": start(.app(.slack))
        default: start(.micOnly)
        }
    }

    func start(_ source: RecordingSource, title: String? = nil) {
        guard !isRecording, !starting else { return }
        let test = pendingTest
        pendingTest = nil
        // Set at once: the phase only turns to recording after the permission check, so a quick
        // second click (or click plus shortcut) would otherwise start a second meeting.
        starting = true
        Task {
            defer { starting = false }
            guard await MicRecorder.requestPermission() else {
                statusMessage = String(localized: "Kein Mikrofonzugriff. Bitte in Systemeinstellungen › Datenschutz › Mikrofon erlauben.")
                phase = .idle
                return
            }
            do {
                let now = Date()
                let time = now.formatted(date: .omitted, time: .shortened)
                let defaultTitle: String
                let sourceID: String
                switch source {
                case .micOnly: defaultTitle = String(localized: "Notiz \(time)"); sourceID = "mic"
                case .app(let app):
                    let appName = app == .teams ? "Teams" : "Slack"
                    defaultTitle = String(localized: "\(appName)-Meeting \(time)"); sourceID = app.rawValue
                }
                var appHint: MeetingApp?
                if case .app(let app) = source { appHint = app }
                let match = calendar?.currentMeeting(appHint: appHint)
                let ref = try library.createMeeting(title: title ?? match?.title ?? defaultTitle, source: sourceID,
                                                    in: targetFolder(), participants: match?.participants ?? [])
                meeting = ref
                startedAt = now

                // Record WAV locally first; it is compressed into the library afterwards.
                let dir = URL.applicationSupportDirectory.appending(path: "FennecNotes/Recording/\(ref.info.id.uuidString)", directoryHint: .isDirectory)
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                workDir = dir

                var tapProcesses: [AudioProcessInfo] = []
                if case .app(let app) = source {
                    tapProcesses = AudioProcesses.list().filter { process in
                        if let id = test?.tapBundleID { return process.bundleID == id }
                        return app.matches(process.bundleID)
                    }
                }
                testCapture = (test != nil || AudioTestCapture.keepEveryRecording)
                    ? AudioTestCapture(title: ref.info.title, scenario: test?.scenario.rawValue,
                                       tapProcesses: tapProcesses.map(\.bundleID))
                    : nil

                let wantsSystem: Bool
                if case .app = source { wantsSystem = true } else { wantsSystem = false }
                startLive(system: wantsSystem)

                // Apple's voice processing ducks all other audio (Teams gets very quiet) and can leave the
                // mic track nearly silent on macOS. Echo is handled by EchoFilter instead.
                try mic.start(fileURL: dir.appending(path: "mic.wav"), voiceProcessing: false)
                if case .app(let app) = source {
                    if !tapProcesses.isEmpty {
                        try tap.start(processObjectIDs: tapProcesses.map(\.id), fileURL: dir.appending(path: "system.wav"))
                    } else {
                        statusMessage = String(localized: "Kein Ton von \(app.displayName) gefunden, es wird nur das Mikrofon aufgenommen.")
                    }
                }
                phase = .recording(source, now)
            } catch {
                statusMessage = String(localized: "Aufnahme fehlgeschlagen: \(error.localizedDescription)")
                stopAudio()
                phase = .idle
            }
        }
    }

    func stop() {
        guard isRecording else { return }
        stopAudio()
        guard let meeting, let dir = workDir else { phase = .idle; return }
        let duration = Date().timeIntervalSince(startedAt ?? Date())
        library.updateInfo(meeting) { $0.durationSeconds = duration }
        // The meeting-audio tap starts a moment after the mic; remember by how much.
        let offset = AudioAlign.offset(micHostTime: mic.firstHostTime, systemHostTime: tap.firstHostTime)
        let capture = testCapture
        testCapture = nil
        capture?.captureRaw(workDir: dir, micHostTime: mic.firstHostTime, systemHostTime: tap.firstHostTime,
                            systemOffset: offset)
        process(meeting: meeting, workDir: dir, systemOffset: offset, capture: capture)
    }

    private func stopAudio() {
        mic.onBuffer = nil
        tap.onBuffer = nil
        mic.stop()
        tap.stop()
        micLevel = 0
        systemLevel = 0
        let tracks = liveTracks
        liveTracks = []
        for track in tracks { Task { _ = await track.finish() } }
    }

    private func startLive(system: Bool) {
        liveMic = LiveText()
        liveSystem = LiveText()
        liveLines = []
        // Remembered voices put names on the meeting lines while it's running.
        let speakerID = LiveSpeakerID(profiles: library.voices)
        if system, !library.voices.isEmpty { Task.detached(priority: .utility) { await speakerID.prepare() } }

        let addLine: (TrackSource, String, Date, [Float]) -> Void = { [weak self] source, text, time, samples in
            let line = LiveLine(source: source, text: text, time: time)
            DispatchQueue.main.async {
                guard let self else { return }
                self.liveLines.append(line)
                self.liveLines.sort { $0.time < $1.time }
                if self.liveLines.count > 50 { self.liveLines.removeFirst(self.liveLines.count - 50) }
            }
            guard source == .system else { return }
            Task.detached(priority: .userInitiated) {
                guard let speaker = await speakerID.identify(samples) else { return }
                await MainActor.run {
                    guard let self, let index = self.liveLines.firstIndex(where: { $0.id == line.id }) else { return }
                    self.liveLines[index].speaker = speaker
                }
            }
        }
        let micTrack = LiveTrack(source: .mic)
        micTrack.onPhrase = { text, time, _ in addLine(.mic, text, time, []) }
        micTrack.onUpdate = { [weak self] confirmed, volatile in
            DispatchQueue.main.async { self?.liveMic = LiveText(confirmed: confirmed, volatile: volatile) }
        }
        // Live only: while the meeting audio is playing, the mic mostly hears it as echo, so pause the
        // mic stream briefly. The final transcript uses the full mic recording plus the echo filter.
        let gate = EchoGate()
        mic.onBuffer = { [weak micTrack] buffer in
            if gate.meetingQuiet { micTrack?.feed(buffer) }
        }
        var tracks = [micTrack]
        if system {
            let systemTrack = LiveTrack(source: .system)
            systemTrack.onPhrase = { text, time, samples in addLine(.system, text, time, samples) }
            systemTrack.onUpdate = { [weak self] confirmed, volatile in
                DispatchQueue.main.async { self?.liveSystem = LiveText(confirmed: confirmed, volatile: volatile) }
            }
            tap.onBuffer = { [weak systemTrack] buffer in
                gate.meetingLevel(buffer.rmsLevel)
                systemTrack?.feed(buffer)
            }
            tracks.append(systemTrack)
        }
        liveTracks = tracks
        for track in tracks {
            track.onError = { [weak self] message in
                DispatchQueue.main.async { if self?.statusMessage == nil { self?.statusMessage = message } }
            }
            Task {
                do { try await track.start() }
                catch { statusMessage = String(localized: "Live-Transkription konnte nicht starten: \(error.localizedDescription)") }
            }
        }
    }

    // MARK: After the meeting

    private var lastProgress = Date.distantPast

    /// Progress text during processing, at most a few times a second: every update redraws
    /// the window, and hundreds of them (one per transcript turn) made animations stutter.
    private func showProgress(_ text: String) {
        let now = Date()
        // Only the per-turn steps ("…: n/m") come fast enough to need the brake.
        let perTurn = text.range(of: #":\s*\d+/\d+$"#, options: .regularExpression) != nil
        guard now.timeIntervalSince(lastProgress) > 0.25 || !perTurn else { return }
        lastProgress = now
        if phase != .processing(text) { phase = .processing(text) }
    }

    private func process(meeting: MeetingRef, workDir: URL, systemOffset: Double, capture: AudioTestCapture? = nil) {
        stage = .transcribing
        phase = .processing(String(localized: "Bereite Transkription vor …"))
        Task {
            let progress: (String) -> Void = { text in Task { @MainActor in self.showProgress(text) } }
            let document = documentFor(meeting)
            do {
                try await transcriber.prepare(progress: progress)
                let micURL = workDir.appending(path: "mic.wav")
                let systemURL = workDir.appending(path: "system.wav")

                // The raw mic is often very quiet; bring it to a normal speech level first, so
                // both the transcript and the saved audio get the louder version.
                var micBoost: Float = 1
                if FileManager.default.fileExists(atPath: micURL.path) {
                    phase = .processing(String(localized: "Gleiche Mikrofon-Lautstärke an …"))
                    micBoost = (try? await Task.detached(priority: .utility) { try MicLevel.normalize(micURL) }.value) ?? 1
                }
                capture?.setMicBoost(micBoost)

                // Put both tracks on one timeline, so playback and transcript timestamps line up.
                if FileManager.default.fileExists(atPath: systemURL.path), abs(systemOffset) > 0.02 {
                    phase = .processing(String(localized: "Gleiche Spuren an …"))
                    try await Task.detached(priority: .utility) {
                        if systemOffset > 0 { try AudioAlign.padStart(systemURL, seconds: systemOffset) }
                        else { try AudioAlign.padStart(micURL, seconds: -systemOffset) }
                    }.value
                }
                let current = library.meetings.first { $0.info.id == meeting.info.id } ?? meeting
                // The calendar lists the others who were invited (not you). One extra seat for someone
                // who joined without an invite or shares a room device.
                let invited = current.info.participants.count
                var (segments, _) = try await transcriber.transcribe(micURL: micURL, systemURL: systemURL,
                                                                     vocabulary: library.vocabulary(for: current),
                                                                     maxSpeakers: invited > 0 ? invited + 1 : nil,
                                                                     progress: progress)
                let unfiltered = segments
                // Without headphones the mic hears the meeting too; drop those duplicate "Ich" lines.
                if FileManager.default.fileExists(atPath: systemURL.path) {
                    phase = .processing(String(localized: "Entferne Echo …"))
                    let envelope = await Task.detached(priority: .utility) { EchoFilter.envelope(of: systemURL) }.value
                    segments = EchoFilter.removeEcho(from: segments, systemEnvelope: envelope)
                }
                capture?.setTranscript(beforeEchoFilter: unfiltered, afterEchoFilter: segments)
                let language = LanguageRegistry.detect(segments.map(\.text).joined(separator: " "))
                if language != LanguageRegistry.fallback {
                    segments = segments.map { segment in
                        var s = segment
                        if s.source == .mic { s.speaker = language.meLabel }
                        else { s.speaker = s.speaker.replacingOccurrences(of: LanguageRegistry.fallback.speakerPrefix, with: language.speakerPrefix) }
                        return s
                    }
                }
                // Known voices get their names right away; the voices are kept for naming later.
                var voices = transcriber.lastSpeakerEmbeddings
                if language != LanguageRegistry.fallback {
                    voices = Dictionary(uniqueKeysWithValues: voices.map {
                        ($0.key.replacingOccurrences(of: LanguageRegistry.fallback.speakerPrefix, with: language.speakerPrefix), $0.value)
                    })
                }
                library.setSpeakerEmbeddings(voices, for: meeting)
                let recognized = library.recognizeSpeakers(in: meeting, embeddings: voices)
                document.setTranscript(segments)
                library.updateInfo(meeting) { $0.language = language.id }
                if !recognized.isEmpty { document.diskChanged() }

                if AppleSummaryEngine.isAvailable, !segments.isEmpty {
                    stage = .summarizing
                    phase = .processing(String(localized: "Erstelle Zusammenfassung …"))
                    let result = try await summarizer.summarize(transcript: segments.plainText, notes: document.notes,
                                                                language: language, progress: progress)
                    document.setSummary(SummaryData(
                        overview: result.overview,
                        decisions: result.decisions,
                        actionItems: result.actionItems.map { .init(task: $0.task, owner: $0.owner) },
                        openQuestions: result.openQuestions,
                        language: language.id,
                        createdAt: Date()))
                } else if !AppleSummaryEngine.isAvailable {
                    statusMessage = String(localized: "Apple Intelligence ist \(AppleSummaryEngine.availabilityDescription). Es wurde keine Zusammenfassung erstellt.")
                }

                stage = .saving
                phase = .processing(String(localized: "Speichere Audio …"))
                try await storeAudio(from: workDir, for: meeting, micBoost: micBoost)
                capture?.finish(playbackFolder: library.retention == .immediately
                                ? nil : library.audioFolder(for: meeting.info, bundle: meeting.url))
            } catch {
                statusMessage = String(localized: "Verarbeitung fehlgeschlagen: \(error.localizedDescription)")
                capture?.note("Verarbeitung fehlgeschlagen: \(error.localizedDescription)")
                capture?.finish(playbackFolder: nil)
            }
            phase = .idle
            self.meeting = nil
        }
    }

    /// Compresses the WAV recordings to AAC and puts them where the audio setting says.
    private func storeAudio(from workDir: URL, for meeting: MeetingRef, micBoost: Float = 1) async throws {
        let fm = FileManager.default
        defer { try? fm.removeItem(at: workDir) }
        if library.retention == .immediately {
            library.updateInfo(meeting) { $0.audioDeleted = true }
            return
        }
        let target = library.audioFolder(for: meeting.info, bundle: meeting.url)
        try fm.createDirectory(at: target, withIntermediateDirectories: true)
        let micWav = workDir.appending(path: "mic.wav")
        let systemWav = workDir.appending(path: "system.wav")
        let hasSystem = fm.fileExists(atPath: systemWav.path)
        try await Task.detached(priority: .utility) {
            if hasSystem {
                try AudioExport.toM4A(from: systemWav, to: target.appending(path: "system.m4a"))
            }
            if fm.fileExists(atPath: micWav.path) {
                if hasSystem {
                    // Mic turned down while the others talk, so playback has no echo.
                    let envelope = AudioAlign.envelope(of: systemWav)
                    try AudioAlign.exportCleanMic(from: micWav, systemEnvelope: envelope, boost: micBoost,
                                                  to: target.appending(path: "mic.m4a"))
                } else {
                    try AudioExport.toM4A(from: micWav, to: target.appending(path: "mic.m4a"))
                }
            }
        }.value
    }

    // MARK: Regenerate

    func regenerateSummary(for document: MeetingDocument) {
        guard !document.segments.isEmpty, phase == .idle else { return }
        let language = LanguageRegistry.all.first { $0.id == document.info.language } ?? LanguageRegistry.detect(document.segments.map(\.text).joined(separator: " "))
        stage = .summarizing
        phase = .processing(String(localized: "Erstelle Zusammenfassung …"))
        Task {
            do {
                let result = try await summarizer.summarize(transcript: document.segments.plainText, notes: document.notes,
                                                            language: language) { text in Task { @MainActor in self.showProgress(text) } }
                document.setSummary(SummaryData(overview: result.overview, decisions: result.decisions,
                                                actionItems: result.actionItems.map { .init(task: $0.task, owner: $0.owner) },
                                                openQuestions: result.openQuestions, language: language.id, createdAt: Date()))
            } catch {
                statusMessage = String(localized: "Zusammenfassung fehlgeschlagen: \(error.localizedDescription)")
            }
            phase = .idle
        }
    }
}

enum AudioExport {
    /// AAC at the encoder's best variable-bitrate quality. Speech at "medium" sounded dull and
    /// smeared; VBR adapts to the sample rate, so it also works for 16/24 kHz headset recordings.
    static func aacSettings(for format: AVAudioFormat) -> [String: Any] {
        [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: format.sampleRate,
            AVNumberOfChannelsKey: format.channelCount,
            AVEncoderBitRateStrategyKey: AVAudioBitRateStrategy_Variable,
            AVEncoderAudioQualityForVBRKey: AVAudioQuality.max.rawValue,
        ]
    }

    static func toM4A(from source: URL, to destination: URL) throws {
        let input = try AVAudioFile(forReading: source)
        let format = input.processingFormat
        let settings = aacSettings(for: format)
        try? FileManager.default.removeItem(at: destination)
        let output = try AVAudioFile(forWriting: destination, settings: settings,
                                     commonFormat: format.commonFormat, interleaved: format.isInterleaved)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 32_768) else { return }
        while input.framePosition < input.length {
            try input.read(into: buffer)
            if buffer.frameLength == 0 { break }
            try output.write(from: buffer)
        }
    }
}

/// Brings a quiet mic recording up to a normal speech level.
///
/// Without Apple's voice processing (it ducked other apps and silenced the mic) nothing adjusts
/// the mic level any more, and a laptop mic records speech far below what playback expects.
/// This measures how loud the speech is, raises it to a normal level (at most +24 dB) and keeps
/// peaks from clipping with a soft limiter. Multi-channel inputs where only some channels carry
/// sound are mixed down to the channels that do, instead of being averaged with silence.
enum MicLevel {
    /// Speech level to aim for, as RMS of the louder parts (about −20 dBFS).
    static let targetSpeechRMS: Float = 0.1
    /// Largest boost; more would mostly lift room noise.
    static let maxGain: Float = 16

    /// Normalises the file in place (as mono, 32-bit float). Returns the gain that was applied.
    @discardableResult
    static func normalize(_ url: URL) throws -> Float {
        let input = try AVAudioFile(forReading: url)
        let format = input.processingFormat
        guard input.length > 0, format.commonFormat == .pcmFormatFloat32,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 48_000) else { return 1 }
        let channels = Int(format.channelCount)
        let window = max(1, Int(format.sampleRate * 0.05))

        // Pass 1: energy per channel, and loudness of every 50 ms window of the mix.
        var channelEnergy = [Double](repeating: 0, count: channels)
        var windows: [Float] = []
        var windowSum: Float = 0
        var windowCount = 0
        func readAll(_ body: (AVAudioPCMBuffer) throws -> Void) throws {
            input.framePosition = 0
            while input.framePosition < input.length {
                try input.read(into: buffer)
                if buffer.frameLength == 0 { break }
                try body(buffer)
            }
        }
        try readAll { buffer in
            guard let data = buffer.floatChannelData else { return }
            for c in 0..<channels {
                var sum: Double = 0
                for i in 0..<Int(buffer.frameLength) { let x = Double(data[c][i]); sum += x * x }
                channelEnergy[c] += sum
            }
        }
        let loudest = channelEnergy.max() ?? 0
        guard loudest > 0 else { return 1 }
        // Channels with at least a quarter of the loudest one's energy carry the voice.
        let used = (0..<channels).filter { channelEnergy[$0] >= loudest * 0.25 }

        func mono(_ data: UnsafePointer<UnsafeMutablePointer<Float>>, _ i: Int) -> Float {
            var v: Float = 0
            for c in used { v += data[c][i] }
            return v / Float(used.count)
        }
        try readAll { buffer in
            guard let data = buffer.floatChannelData else { return }
            for i in 0..<Int(buffer.frameLength) {
                let v = mono(data, i)
                windowSum += v * v
                windowCount += 1
                if windowCount == window {
                    windows.append(sqrt(windowSum / Float(window)))
                    windowSum = 0
                    windowCount = 0
                }
            }
        }
        guard !windows.isEmpty else { return 1 }
        // The louder windows are speech; the 90th percentile ignores pauses and single bangs.
        let sorted = windows.sorted()
        let speech = sorted[min(sorted.count - 1, Int(Double(sorted.count) * 0.9))]
        guard speech > 0.0005 else { return 1 }   // practically silent: nothing to lift
        let gain = min(maxGain, max(1, targetSpeechRMS / speech))
        // Already loud enough and plain mono: leave the file as it is.
        if gain < 1.25 && channels == 1 { return 1 }

        // Pass 2: mix, boost, limit, write.
        let temp = url.deletingLastPathComponent().appending(path: "leveled-" + url.lastPathComponent)
        try? FileManager.default.removeItem(at: temp)
        guard let monoFormat = AVAudioFormat(standardFormatWithSampleRate: format.sampleRate, channels: 1),
              let out = AVAudioPCMBuffer(pcmFormat: monoFormat, frameCapacity: buffer.frameCapacity) else { return 1 }
        do {
            let output = try AVAudioFile(forWriting: temp, settings: monoFormat.settings,
                                         commonFormat: .pcmFormatFloat32, interleaved: false)
            try readAll { buffer in
                guard let data = buffer.floatChannelData, let target = out.floatChannelData?[0] else { return }
                let n = Int(buffer.frameLength)
                for i in 0..<n { target[i] = softLimit(mono(data, i) * gain) }
                out.frameLength = AVAudioFrameCount(n)
                try output.write(from: out)
            }
        }
        try FileManager.default.removeItem(at: url)
        try FileManager.default.moveItem(at: temp, to: url)
        return gain
    }

    /// Leaves normal samples alone and bends peaks smoothly towards ±1 instead of clipping.
    private static func softLimit(_ x: Float) -> Float {
        let knee: Float = 0.7
        let a = abs(x)
        guard a > knee else { return x }
        let over = (a - knee) / (1 - knee)
        let y = knee + (1 - knee) * tanh(over)
        return x < 0 ? -y : y
    }
}

/// Remembers when the meeting audio was last audible (written from the tap thread, read from the mic thread).
final class EchoGate: @unchecked Sendable {
    private var lastLoud: CFAbsoluteTime = 0
    private let lock = NSLock()

    func meetingLevel(_ rms: Float) {
        guard rms > 0.01 else { return }
        lock.lock(); lastLoud = CFAbsoluteTimeGetCurrent(); lock.unlock()
    }

    var meetingQuiet: Bool {
        lock.lock(); defer { lock.unlock() }
        return CFAbsoluteTimeGetCurrent() - lastLoud > 0.5
    }
}

/// Live transcript text (about once a second).
@MainActor
final class LiveFeed: ObservableObject {
    @Published var liveMic = LiveText()
    @Published var liveSystem = LiveText()
    @Published var liveLines: [LiveLine] = []
}

/// Loudness of mic and meeting sound (many times a second), for the waveform only.
@MainActor
final class LiveLevels: ObservableObject {
    @Published var mic: Float = 0
    @Published var system: Float = 0
}

struct LiveLine: Identifiable, Equatable {
    var id = UUID()
    let source: TrackSource
    let text: String
    let time: Date
    /// Set shortly after the line appears, when the voice matches a remembered one.
    var speaker: LiveSpeaker?
}
