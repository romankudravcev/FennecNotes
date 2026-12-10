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
    private var diarizerReady = false
    /// Voice embedding per speaker label of the meeting track from the last `transcribe` call.
    private(set) var lastSpeakerEmbeddings: [String: [Float]] = [:]

    init(engine: TranscriptionEngine = ParakeetEngine()) {
        self.engine = engine
    }

    func prepare(progress: @escaping (String) -> Void) async throws {
        progress(String(localized: "Lade Spracherkennung (\(engine.name)) …"))
        try await engine.prepare()
        if !diarizerReady {
            progress(String(localized: "Lade Sprechererkennung …"))
            _ = try await DiarizerStore.shared.models()
            diarizerReady = true
        }
    }

    func transcribe(micURL: URL?, systemURL: URL?,
                    language: SupportedLanguage = LanguageRegistry.fallback,
                    vocabulary: [String] = [],
                    maxSpeakers: Int? = nil,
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
                // Only the meeting track has several voices; on the mic it's just you (plus echo).
                let diarized = try await speakerTurns(samples, maxSpeakers: source == .system ? maxSpeakers : nil)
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
                        speakerNames[turn.speaker] = "\(language.speakerPrefix) \(Self.letter(speakerNames.count))"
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

    struct Turn { var speaker: String; var start: Double; var end: Double }

    /// Seconds of audio added before and after each turn.
    private static let edgePadding = 0.25
    /// Pauses shorter than this between two parts of the same speaker are joined, so the
    /// model hears whole sentences instead of fragments.
    private static let joinGap = 1.0
    /// Longest joined turn. Longer audio is fine for the model (it works through it in
    /// overlapping windows), this just keeps timestamps and playback useful.
    private static let maxTurn = 90.0

    /// Two speakers of one meeting whose voices are at least this similar are the same person.
    /// Cross-meeting matching already treats 0.65 as "same voice"; inside one meeting, on the same
    /// line and codec, one person scores higher still, so this errs on the side of keeping people apart.
    static let sameSpeakerSimilarity: Float = 0.7
    /// A speaker with less than this much speech has a shaky voice print (a cough, a "ja",
    /// a burst of noise). It joins the closest other speaker if that one is at least loosely similar.
    private static let minSpeakerSeconds = 4.0
    private static let smallSpeakerSimilarity: Float = 0.5
    /// A turn this short between two turns of the same other person is a mislabelled bit of them.
    private static let maxStrayTurn = 1.0

    /// Diarisierung und Zusammenführen kurzer, aufeinanderfolgender Abschnitte desselben Sprechers.
    private func speakerTurns(_ samples: [Float], maxSpeakers: Int?) async throws -> ([Turn], [String: [Float]]) {
        var config = OfflineDiarizerConfig.default
        // One speaker at a time: overlapping turns would transcribe the same audio twice
        // and put the words under both names.
        config.postProcessing.exclusiveSegments = true
        // The invite says how many people can talk at most; more clusters than that are one
        // person split in two. Only an upper bound: people who don't show up are no problem.
        if let maxSpeakers, maxSpeakers >= 2 { config.clustering.maxSpeakers = maxSpeakers }
        let diarizer = try await DiarizerStore.makeManager(config: config)
        let result = try await diarizer.process(audio: samples)
        var voices = (result.speakerDatabase ?? [:]).filter { !$0.value.isEmpty && $0.value.allSatisfy(\.isFinite) }
        var raw = result.segments
            .map { Turn(speaker: "\($0.speakerId)", start: Double($0.startTimeSeconds), end: Double($0.endTimeSeconds)) }
            .sorted { $0.start < $1.start }

        // The diarizer sometimes splits one person into two (other mic distance, a laugh, a codec
        // change). Join speakers that sound the same, then those with too little speech to judge.
        let renames = Self.mergeSpeakers(turns: raw, voices: &voices)
        if !renames.isEmpty {
            raw = raw.map { var t = $0; t.speaker = renames[t.speaker] ?? t.speaker; return t }
        }
        raw = Self.absorbStrayTurns(raw)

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

    /// Joins speakers that are one person. Returns old label → label it was merged into, and
    /// updates `voices` to the speech-weighted average of the merged voices.
    static func mergeSpeakers(turns: [Turn], voices: inout [String: [Float]]) -> [String: String] {
        var seconds: [String: Double] = [:]
        for turn in turns { seconds[turn.speaker, default: 0] += turn.end - turn.start }
        var renames: [String: String] = [:]

        func merge(_ from: String, into to: String) {
            guard let a = voices[from], let b = voices[to], a.count == b.count else { return }
            // A speaker without turns still counts a little, so the average never collapses to zero.
            let wa = Float(max(seconds[from] ?? 0, 0.1)), wb = Float(max(seconds[to] ?? 0, 0.1))
            let total = wa + wb
            voices[to] = VoiceMath.normalized(zip(VoiceMath.normalized(a), VoiceMath.normalized(b))
                .map { ($0 * wa + $1 * wb) / total })
            voices[from] = nil
            seconds[to, default: 0] += seconds[from] ?? 0
            seconds[from] = nil
            for (key, value) in renames where value == from { renames[key] = to }
            renames[from] = to
        }

        // 1. Clearly the same voice: merge the most similar pair first, then look again.
        while true {
            let labels = voices.keys.sorted()
            var best: (String, String, Float)?
            for i in labels.indices {
                for j in labels.indices where j > i {
                    let s = VoiceMath.similarity(voices[labels[i]]!, voices[labels[j]]!)
                    if s >= sameSpeakerSimilarity, s > (best?.2 ?? -1) { best = (labels[i], labels[j], s) }
                }
            }
            guard case let (a, b, _)? = best else { break }
            // The one with more speech keeps its label.
            if (seconds[a] ?? 0) >= (seconds[b] ?? 0) { merge(b, into: a) } else { merge(a, into: b) }
        }

        // 2. Tiny speakers go to the closest bigger one, if it's at all similar.
        for label in voices.keys.sorted(by: { (seconds[$0] ?? 0) < (seconds[$1] ?? 0) })
        where (seconds[label] ?? 0) < minSpeakerSeconds && voices.count > 1 {
            guard let voice = voices[label] else { continue }
            let closest = voices.filter { $0.key != label && (seconds[$0.key] ?? 0) >= minSpeakerSeconds }
                .map { ($0.key, VoiceMath.similarity(voice, $0.value)) }
                .max { $0.1 < $1.1 }
            if case let (target, score)? = closest, score >= smallSpeakerSimilarity { merge(label, into: target) }
        }
        return renames
    }

    /// A short turn wedged between two turns of one other speaker, with hardly any gap,
    /// is almost always that speaker (a breath or laugh the diarizer gave to someone else).
    static func absorbStrayTurns(_ turns: [Turn]) -> [Turn] {
        guard turns.count >= 3 else { return turns }
        var result = turns
        for i in 1..<(result.count - 1) {
            let prev = result[i - 1], turn = result[i], next = result[i + 1]
            if prev.speaker == next.speaker, turn.speaker != prev.speaker,
               turn.end - turn.start <= maxStrayTurn,
               turn.start - prev.end < joinGap, next.start - turn.end < joinGap {
                result[i].speaker = prev.speaker
            }
        }
        return result
    }

    /// A, B, … Z, then A2, B2, … so labels never repeat.
    static func letter(_ index: Int) -> String {
        let char = String(Character(UnicodeScalar(UInt8(65 + index % 26))))
        return index < 26 ? char : char + "\(index / 26 + 1)"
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

/// Loads the speaker-recognition models once. Recording, live names and voice learning each get
/// their own manager (with their own settings) on the same models, instead of three copies in memory.
actor DiarizerStore {
    static let shared = DiarizerStore()
    private var loaded: OfflineDiarizerModels?
    private var loading: Task<OfflineDiarizerModels, Error>?

    func models() async throws -> OfflineDiarizerModels {
        if let loaded { return loaded }
        if let loading { return try await loading.value }
        try await ModelDownloadConsent.shared.require()
        let task = Task { try await Self.load() }
        loading = task
        defer { loading = nil }
        let models = try await task.value
        loaded = models
        return models
    }

    /// A manager on the shared models.
    static func makeManager(config: OfflineDiarizerConfig = .default) async throws -> OfflineDiarizerManager {
        let models = try await shared.models()
        let manager = OfflineDiarizerManager(config: config)
        manager.initialize(models: models)
        return manager
    }

    private static func load() async throws -> OfflineDiarizerModels {
        do {
            return try await OfflineDiarizerModels.load()
        } catch {
            // A damaged cache: FluidAudio's own loader clears it and downloads again.
            try await OfflineDiarizerManager().prepareModels(forceRedownload: true)
            return try await OfflineDiarizerModels.load()
        }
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
