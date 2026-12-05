import FluidAudioKit
import Foundation

enum TrackSource: String, Codable { case mic, system }

struct TranscriptSegment: Identifiable, Codable, Hashable {
    var id = UUID()
    var speaker: String
    var source: TrackSource
    var start: Double
    var end: Double
    var text: String
}

/// Austauschbare Spracherkennung (Parakeet heute, WhisperKit/SpeechAnalyzer später).
protocol TranscriptionEngine: AnyObject {
    var name: String { get }
    func prepare() async throws
    func transcribe(_ samples16kMono: [Float]) async throws -> String
    /// Terms to spell right in the following `transcribe` calls; empty turns it off.
    func useVocabulary(_ terms: [String]) async throws
}

/// Parakeet TDT v3 über FluidAudio: mehrsprachig (u. a. DE/EN), erkennt die Sprache selbst.
final class ParakeetEngine: TranscriptionEngine {
    let name = "Parakeet v3 (FluidAudio)"
    private var manager: AsrManager?

    func prepare() async throws {
        guard manager == nil else { return }
        let models = try await ModelStore.shared.asr()
        let manager = AsrManager(config: .default)
        try await manager.loadModels(models)
        self.manager = manager
    }

    func transcribe(_ samples16kMono: [Float]) async throws -> String {
        guard let manager else { throw CoreAudioError.message(String(localized: "ASR-Modell nicht geladen")) }
        // Jeder Abschnitt ist unabhängig, deshalb ein frischer Decoder-Zustand pro Aufruf.
        var state = TdtDecoderState.make(decoderLayers: await manager.decoderLayerCount)
        let result = try await manager.transcribe(samples16kMono, decoderState: &state)
        let text = await VocabularyBooster.shared.correct(result.text, timings: result.tokenTimings ?? [],
                                                          audio: samples16kMono)
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func useVocabulary(_ terms: [String]) async throws {
        try await VocabularyBooster.shared.configure(terms: terms)
    }
}

struct TranscriptionStats {
    var audioSeconds: Double = 0
    var processingSeconds: Double = 0
    var realtimeFactor: Double { audioSeconds > 0 ? processingSeconds / audioSeconds : 0 }
}

/// Diarisierung + Transkription beider Spuren. Mikro-Spur = "Ich", System-Spur = Sprecher A, B, …
final class MeetingTranscriber {
    static let sampleRate = 16_000.0

    let engine: TranscriptionEngine
    private var diarizer: OfflineDiarizerManager?
    /// Voice embedding per speaker label of the meeting track from the last `transcribe` call.
    private(set) var lastSpeakerEmbeddings: [String: [Float]] = [:]

    init(engine: TranscriptionEngine = ParakeetEngine()) {
        self.engine = engine
    }

    func prepare(progress: @escaping (String) -> Void) async throws {
        progress(String(localized: "Lade Spracherkennung (\(engine.name)) …"))
        try await engine.prepare()
        if diarizer == nil {
            progress(String(localized: "Lade Sprechererkennung …"))
            try await ModelDownloadConsent.shared.require()
            let diarizer = OfflineDiarizerManager(config: .default)
            try await diarizer.prepareModels()
            self.diarizer = diarizer
        }
    }

    func transcribe(micURL: URL?, systemURL: URL?,
                    language: SupportedLanguage = LanguageRegistry.fallback,
                    vocabulary: [String] = [],
                    progress: @escaping (String) -> Void) async throws -> ([TranscriptSegment], TranscriptionStats) {
        let started = Date()
        var stats = TranscriptionStats()
        var segments: [TranscriptSegment] = []
        lastSpeakerEmbeddings = [:]

        // Own terms are a bonus: if the checking model can't load (e.g. offline on first use),
        // the transcript is made without them.
        if !vocabulary.isEmpty { progress(String(localized: "Lade eigene Begriffe …")) }
        do { try await engine.useVocabulary(vocabulary) }
        catch { try? await engine.useVocabulary([]) }

        for (url, source) in [(micURL, TrackSource.mic), (systemURL, TrackSource.system)] {
            guard let url, FileManager.default.fileExists(atPath: url.path) else { continue }
            progress(String(localized: "Konvertiere \(url.lastPathComponent) …"))
            let samples = try await AudioConverter().resampleAudioFile(url)
            let duration = Double(samples.count) / Self.sampleRate
            stats.audioSeconds = max(stats.audioSeconds, duration)
            guard duration > 1 else { continue }

            progress(String(localized: "Sprecher erkennen (\(url.lastPathComponent)) …"))
            // A silent or nearly silent track (e.g. nobody spoke into the mic) is skipped, not an error.
            let turns: [Turn]
            let voices: [String: [Float]]
            do {
                let diarized = try await speakerTurns(samples)
                turns = diarized.0
                voices = diarized.1
            } catch {
                progress(String(localized: "Keine Sprache in \(source == .mic ? String(localized: "Mikrofon") : String(localized: "Meeting-Ton")) gefunden"))
                continue
            }

            var speakerNames: [String: String] = [:]
            for (index, turn) in turns.enumerated() {
                // OverlayView.progress(from:) reads this step: it has to keep ": n/m" at the end.
                progress(String(localized: "Transkribiere \(source == .mic ? String(localized: "Mikrofon") : String(localized: "Meeting-Ton")): \(index + 1)/\(turns.count)"))
                // A little extra audio on both sides so first and last syllables aren't clipped,
                // but never into the neighbouring turn.
                let before = index > 0 ? turns[index - 1].end : 0
                let after = index + 1 < turns.count ? turns[index + 1].start : duration
                let from = max(turn.start - Self.edgePadding, min(before, turn.start))
                let to = min(turn.end + Self.edgePadding, max(after, turn.end))
                let text = try await engine.transcribe(slice(samples, from: from, to: to))
                guard !text.isEmpty else { continue }

                let speaker: String
                if source == .mic {
                    speaker = language.meLabel
                } else {
                    if speakerNames[turn.speaker] == nil {
                        let letter = String(Character(UnicodeScalar(UInt8(65 + speakerNames.count % 26))))
                        speakerNames[turn.speaker] = "\(language.speakerPrefix) \(letter)"
                    }
                    speaker = speakerNames[turn.speaker]!
                }
                segments.append(TranscriptSegment(speaker: speaker, source: source,
                                                  start: turn.start, end: turn.end, text: text))
            }
            if source == .system {
                for (id, label) in speakerNames {
                    if let voice = voices[id], !voice.isEmpty, voice.allSatisfy(\.isFinite) {
                        lastSpeakerEmbeddings[label] = VoiceMath.normalized(voice)
                    }
                }
            }
        }

        stats.processingSeconds = Date().timeIntervalSince(started)
        return (segments.sorted { $0.start < $1.start }, stats)
    }

    // MARK: - Helpers

    private struct Turn { var speaker: String; var start: Double; var end: Double }

    /// Seconds of audio added before and after each turn.
    private static let edgePadding = 0.25
    /// Pauses shorter than this between two parts of the same speaker are joined, so the
    /// model hears whole sentences instead of fragments.
    private static let joinGap = 1.0
    /// Longest joined turn. Longer audio is fine for the model (it works through it in
    /// overlapping windows), this just keeps timestamps and playback useful.
    private static let maxTurn = 90.0

    /// Diarisierung und Zusammenführen kurzer, aufeinanderfolgender Abschnitte desselben Sprechers.
    private func speakerTurns(_ samples: [Float]) async throws -> ([Turn], [String: [Float]]) {
        guard let diarizer else { throw CoreAudioError.message(String(localized: "Sprechererkennung nicht geladen")) }
        let result = try await diarizer.process(audio: samples)
        let voices = result.speakerDatabase ?? [:]
        let raw = result.segments
            .map { Turn(speaker: "\($0.speakerId)", start: Double($0.startTimeSeconds), end: Double($0.endTimeSeconds)) }
            .sorted { $0.start < $1.start }

        var merged: [Turn] = []
        for turn in raw {
            if var last = merged.last, last.speaker == turn.speaker,
               turn.start - last.end < Self.joinGap, turn.end - last.start < Self.maxTurn {
                last.end = max(last.end, turn.end)
                merged[merged.count - 1] = last
            } else {
                merged.append(turn)
            }
        }
        // No hard cut every 30 s any more: that split words in the middle. Parakeet handles
        // long turns itself in overlapping windows and stitches them together cleanly.
        let turns = merged.filter { $0.end - $0.start >= 0.5 }
        return (turns, voices)
    }

    private func slice(_ samples: [Float], from start: Double, to end: Double) -> [Float] {
        let lower = max(0, Int(start * Self.sampleRate))
        let upper = min(samples.count, Int(end * Self.sampleRate))
        guard lower < upper else { return [Float](repeating: 0, count: Int(Self.sampleRate)) }
        var chunk = Array(samples[lower..<upper])
        if chunk.count < Int(Self.sampleRate) {   // mindestens 1 s, sonst lehnen manche Modelle ab
            chunk += [Float](repeating: 0, count: Int(Self.sampleRate) - chunk.count)
        }
        return chunk
    }
}

extension Array where Element == TranscriptSegment {
    var plainText: String {
        map { "[\($0.start.timestamp)] \($0.speaker): \($0.text)" }.joined(separator: "\n")
    }

    var markdown: String {
        "# \(String(localized: "Transkript"))\n\n" + map { "**[\($0.start.timestamp)] \($0.speaker):** \($0.text)" }.joined(separator: "\n\n") + "\n"
    }
}

extension Double {
    var timestamp: String {
        let total = Int(self)
        return String(format: "%02d:%02d", total / 60, total % 60)
    }
}
