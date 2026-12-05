import AppKit
import Foundation

enum RecordingSource: Equatable {
    case micOnly
    case app(MeetingApp)

    var label: String {
        switch self {
        case .micOnly: return String(localized: "Nur Mikrofon")
        case .app(let app): return String(localized: "\(app.displayName) + Mikrofon")
        }
    }
}

struct LiveText: Equatable {
    var confirmed = ""
    var volatile = ""
    var isEmpty: Bool { confirmed.isEmpty && volatile.isEmpty }
}

enum Phase: Equatable {
    case idle
    case countdown(MeetingApp, Int)
    case recording(RecordingSource, Date)
    case processing(String)
}

enum Storage {
    static var root: URL {
        URL.applicationSupportDirectory.appending(path: "FennecNotes/Sessions", directoryHint: .isDirectory)
    }

    static func newSessionDirectory() throws -> URL {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        let dir = root.appending(path: formatter.string(from: Date()), directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
}

/// Steuert den Phase-0-Ablauf: Erkennen → Countdown → Aufnehmen → Transkribieren → Zusammenfassen.
@MainActor
final class SpikeModel: ObservableObject {
    @Published var phase: Phase = .idle
    @Published var autoRecord = true
    @Published var voiceProcessing = false
    @Published var notes = ""
    @Published var micLevel: Float = 0
    @Published var systemLevel: Float = 0
    @Published var segments: [TranscriptSegment] = []
    @Published var summaryMarkdown = ""
    @Published var log: [String] = []
    @Published private(set) var lastSession: URL?
    @Published var liveMic = LiveText()
    @Published var liveSystem = LiveText()
    @Published var liveEnabled = true

    let detector = MeetingDetector()
    private let mic = MicRecorder()
    private let tap = ProcessTapRecorder()
    private let transcriber = MeetingTranscriber()
    private let summarizer = AppleSummaryEngine()
    private var countdownTask: Task<Void, Never>?
    private var skippedApp: MeetingApp?
    private var liveMicTrack: LiveTrack?
    private var liveSystemTrack: LiveTrack?

    init() {
        mic.onLevel = { [weak self] level in DispatchQueue.main.async { self?.micLevel = level } }
        tap.onLevel = { [weak self] level in DispatchQueue.main.async { self?.systemLevel = level } }
        detector.onMeetingStarted = { [weak self] app in self?.meetingStarted(app) }
        detector.onMeetingEnded = { [weak self] app in self?.meetingEnded(app) }
        detector.start()
        write("FennecNotes Phase 0 gestartet. Apple-Sprachmodell: \(AppleSummaryEngine.availabilityDescription)")
        write("Daten liegen in \(Storage.root.path)")
        preloadModels()
    }

    /// Lädt die Sprachmodelle schon beim Start, damit die Live-Transkription sofort loslegt.
    private func preloadModels() {
        Task {
            let start = Date()
            do {
                _ = try await ModelStore.shared.asr()
                write("Sprachmodell geladen nach \(String(format: "%.1f", Date().timeIntervalSince(start))) s")
            } catch {
                write("❌ Sprachmodell konnte nicht geladen werden: \(error.localizedDescription)")
            }
        }
    }

    // MARK: - Live-Transkription

    private func startLive(system: Bool) {
        liveMic = LiveText()
        liveSystem = LiveText()
        guard liveEnabled else { return }

        let micTrack = LiveTrack(source: .mic)
        micTrack.onUpdate = { [weak self] confirmed, volatile in
            DispatchQueue.main.async { self?.liveMic = LiveText(confirmed: confirmed, volatile: volatile) }
        }
        mic.onBuffer = { [weak micTrack] buffer in micTrack?.feed(buffer) }
        liveMicTrack = micTrack

        var tracks = [micTrack]
        if system {
            let systemTrack = LiveTrack(source: .system)
            systemTrack.onUpdate = { [weak self] confirmed, volatile in
                DispatchQueue.main.async { self?.liveSystem = LiveText(confirmed: confirmed, volatile: volatile) }
            }
            tap.onBuffer = { [weak systemTrack] buffer in systemTrack?.feed(buffer) }
            liveSystemTrack = systemTrack
            tracks.append(systemTrack)
        }

        for track in tracks {
            Task {
                do { try await track.start() }
                catch { write("❌ Live-Transkription (\(track.source.rawValue)) fehlgeschlagen: \(error.localizedDescription)") }
            }
        }
    }

    /// Beendet die Live-Erkenner. Läuft nebenher, die Nachbearbeitung wartet nicht darauf.
    private func stopLive() {
        mic.onBuffer = nil
        tap.onBuffer = nil
        let tracks = [liveMicTrack, liveSystemTrack].compactMap { $0 }
        liveMicTrack = nil
        liveSystemTrack = nil
        for track in tracks {
            Task { _ = await track.finish() }
        }
    }

    // MARK: - Meeting-Erkennung + Countdown

    private func meetingStarted(_ app: MeetingApp) {
        write("Meeting erkannt: \(app.displayName) benutzt das Mikrofon")
        guard autoRecord, phase == .idle else { return }
        countdownTask = Task {
            for remaining in (1...3).reversed() {
                phase = .countdown(app, remaining)
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled { return }
            }
            startRecording(.app(app))
        }
    }

    private func meetingEnded(_ app: MeetingApp) {
        write("Meeting beendet: \(app.displayName)")
        if skippedApp == app { skippedApp = nil }
        if case .countdown(app, _) = phase { cancelCountdown() }
        if case .recording(.app(app), _) = phase { stopRecording() }
    }

    func cancelCountdown() {
        countdownTask?.cancel()
        countdownTask = nil
        if case .countdown(let app, _) = phase {
            skippedApp = app
            write("Aufnahme für \(app.displayName) abgelehnt")
        }
        phase = .idle
    }

    func recordNow() {
        guard case .countdown(let app, _) = phase else { return }
        countdownTask?.cancel()
        startRecording(.app(app))
    }

    // MARK: - Aufnahme

    func startRecording(_ source: RecordingSource) {
        Task {
            guard await MicRecorder.requestPermission() else {
                write("❌ Kein Mikrofonzugriff. Systemeinstellungen → Datenschutz → Mikrofon")
                phase = .idle
                return
            }
            do {
                let dir = try Storage.newSessionDirectory()
                lastSession = dir
                segments = []
                summaryMarkdown = ""

                let wantsSystem: Bool
                if case .app = source { wantsSystem = true } else { wantsSystem = false }
                startLive(system: wantsSystem)

                try mic.start(fileURL: dir.appending(path: "mic.wav"), voiceProcessing: voiceProcessing)
                write("🎙 Mikrofon-Aufnahme läuft")

                if case .app(let app) = source {
                    let processes = AudioProcesses.list().filter { app.matches($0.bundleID) }
                    if processes.isEmpty {
                        write("⚠️ Keine Audio-Prozesse von \(app.displayName) gefunden, nur Mikrofon")
                    } else {
                        try tap.start(processObjectIDs: processes.map(\.id), fileURL: dir.appending(path: "system.wav"))
                        write("🔊 Tap auf \(processes.count) Prozess(e): \(processes.map(\.bundleID).joined(separator: ", "))")
                    }
                }
                phase = .recording(source, Date())
            } catch {
                write("❌ Aufnahme fehlgeschlagen: \(error.localizedDescription)")
                stopLive()
                mic.stop()
                tap.stop()
                phase = .idle
            }
        }
    }

    func stopRecording() {
        mic.stop()
        tap.stop()
        stopLive()
        micLevel = 0
        systemLevel = 0
        write("⏹ Aufnahme beendet")
        guard let dir = lastSession else { phase = .idle; return }
        process(dir)
    }

    // MARK: - Verarbeitung

    func reprocessLast() {
        guard let dir = lastSession else { return }
        process(dir)
    }

    func process(_ dir: URL) {
        phase = .processing("Starte …")
        let notes = self.notes
        Task {
            do {
                let progress: (String) -> Void = { text in Task { @MainActor in self.phase = .processing(text) } }

                let loadStart = Date()
                try await transcriber.prepare(progress: progress)
                write("Modelle bereit nach \(String(format: "%.1f", Date().timeIntervalSince(loadStart))) s")

                let micURL = dir.appending(path: "mic.wav")
                let systemURL = dir.appending(path: "system.wav")

                // Erst grob transkribieren, Sprache erkennen, dann Labels in der richtigen Sprache.
                var (result, stats) = try await transcriber.transcribe(micURL: micURL, systemURL: systemURL, progress: progress)
                let language = LanguageRegistry.detect(result.map(\.text).joined(separator: " "))
                if language != LanguageRegistry.fallback {
                    result = result.map { segment in
                        var s = segment
                        if s.source == .mic { s.speaker = language.meLabel }
                        else { s.speaker = s.speaker.replacingOccurrences(of: LanguageRegistry.fallback.speakerPrefix, with: language.speakerPrefix) }
                        return s
                    }
                }
                segments = result
                write(String(format: "📝 %d Segmente, %.0f s Audio in %.1f s verarbeitet (Echtzeitfaktor %.2f), Sprache: %@",
                             result.count, stats.audioSeconds, stats.processingSeconds, stats.realtimeFactor, language.displayName))

                try result.markdown.write(to: dir.appending(path: "transcript.md"), atomically: true, encoding: .utf8)
                try JSONEncoder().encode(result).write(to: dir.appending(path: "segments.json"))
                if !notes.isEmpty {
                    try notes.write(to: dir.appending(path: "notes.md"), atomically: true, encoding: .utf8)
                }

                if AppleSummaryEngine.isAvailable, !result.isEmpty {
                    let summaryStart = Date()
                    let summary = try await summarizer.summarize(transcript: result.plainText, notes: notes,
                                                                 language: language, progress: progress)
                    summaryMarkdown = summary.markdown(language: language)
                    try summaryMarkdown.write(to: dir.appending(path: "summary.md"), atomically: true, encoding: .utf8)
                    write("✨ Zusammenfassung nach \(String(format: "%.1f", Date().timeIntervalSince(summaryStart))) s")
                } else if !AppleSummaryEngine.isAvailable {
                    write("⚠️ Apple-Sprachmodell \(AppleSummaryEngine.availabilityDescription), keine Zusammenfassung")
                }
            } catch {
                write("❌ Verarbeitung fehlgeschlagen: \(error.localizedDescription)")
            }
            phase = .idle
        }
    }

    func revealLastSession() {
        guard let dir = lastSession else { return }
        NSWorkspace.shared.activateFileViewerSelecting([dir])
    }

    // MARK: - Log

    func write(_ line: String) {
        let time = Date().formatted(date: .omitted, time: .standard)
        log.append("\(time)  \(line)")
        print(line)
    }
}
