import FluidAudioKit
import Foundation

/// A remembered voice: the average speaker embedding of everything said under this name.
/// Stored in the library (`_FennecNotes/voices.json`), so it syncs like the rest.
struct VoiceProfile: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    /// Unit-length 256-dim speaker embedding.
    var embedding: [Float]
    /// How many meetings fed into the average.
    var samples: Int = 1
    var updatedAt = Date()
}

/// A remembered voice that might be the speaker, offered to pick from.
struct VoiceSuggestion: Hashable, Identifiable {
    var name: String
    var similarity: Float
    var id: String { name }
    var percent: Int { Int((max(0, min(1, similarity)) * 100).rounded()) }
}

enum VoiceMath {
    /// Two voices count as the same person from this cosine similarity on.
    /// Same speaker across meetings usually lands at 0.7–0.9, different people below 0.5.
    static let matchThreshold: Float = 0.65
    /// The best match must beat the second best by this much, otherwise it's too close to call.
    static let margin: Float = 0.06
    /// Live phrases are short, so their voice is less certain; a little lower bar,
    /// and anything between this and `suggestThreshold` is shown with a question mark.
    static let liveThreshold: Float = 0.6
    /// From here on a profile is offered as a suggestion when no clear match was found.
    static let suggestThreshold: Float = 0.45

    /// Profiles that sound like this voice, best first (at most three).
    static func suggestions(for embedding: [Float], from profiles: [VoiceProfile]) -> [VoiceSuggestion] {
        profiles
            .map { VoiceSuggestion(name: $0.name, similarity: similarity(embedding, $0.embedding)) }
            .filter { $0.similarity >= suggestThreshold }
            .sorted { $0.similarity > $1.similarity }
            .prefix(3)
            .map { $0 }
    }

    static func normalized(_ v: [Float]) -> [Float] {
        let length = sqrt(v.reduce(0) { $0 + $1 * $1 })
        guard length > 0, length.isFinite else { return v }
        return v.map { $0 / length }
    }

    static func similarity(_ a: [Float], _ b: [Float]) -> Float {
        guard a.count == b.count, !a.isEmpty else { return -1 }
        return zip(normalized(a), normalized(b)).reduce(0) { $0 + $1.0 * $1.1 }
    }

    static func average(_ vectors: [[Float]]) -> [Float]? {
        let valid = vectors.filter { !$0.isEmpty && $0.allSatisfy(\.isFinite) }.map(normalized)
        guard let first = valid.first else { return nil }
        var sum = [Float](repeating: 0, count: first.count)
        for v in valid where v.count == sum.count { for i in sum.indices { sum[i] += v[i] } }
        return normalized(sum)
    }

    /// Assigns names to speaker labels. Each profile is used at most once per meeting,
    /// strongest matches first.
    static func match(_ speakers: [String: [Float]], against profiles: [VoiceProfile]) -> [String: String] {
        var candidates: [(label: String, profile: VoiceProfile, score: Float)] = []
        for (label, embedding) in speakers {
            let scores = profiles.map { ($0, similarity(embedding, $0.embedding)) }.sorted { $0.1 > $1.1 }
            guard let best = scores.first, best.1 >= matchThreshold else { continue }
            if scores.count > 1, best.1 - scores[1].1 < margin { continue }
            candidates.append((label: label, profile: best.0, score: best.1))
        }
        var result: [String: String] = [:]
        var used: Set<UUID> = []
        for c in candidates.sorted(by: { $0.score > $1.score }) where result[c.label] == nil && !used.contains(c.profile.id) {
            result[c.label] = c.profile.name
            used.insert(c.profile.id)
        }
        return result
    }
}

/// Who is speaking in a live phrase, as far as the remembered voices can tell.
struct LiveSpeaker: Equatable {
    var name: String
    /// False when the voice only roughly matches or another profile is nearly as close.
    var sure: Bool
}

/// Names meeting speakers during the recording from their remembered voices.
actor LiveSpeakerID {
    private let profiles: [VoiceProfile]
    private var diarizer: OfflineDiarizerManager?

    init(profiles: [VoiceProfile]) {
        self.profiles = profiles
    }

    var isUseful: Bool { !profiles.isEmpty }

    func prepare() async {
        guard !profiles.isEmpty, diarizer == nil else { return }
        let manager = OfflineDiarizerManager(config: .default)
        do {
            try await ModelDownloadConsent.shared.require()
            try await manager.prepareModels()
            diarizer = manager
        } catch {
            diarizer = nil   // live names are a nicety; the final transcript still recognises voices
        }
    }

    func identify(_ samples: [Float]) async -> LiveSpeaker? {
        guard let diarizer else { return nil }
        let seconds = Double(samples.count) / MeetingTranscriber.sampleRate
        guard seconds >= 1.0 else { return nil }
        guard let voice = try? await diarizer.embedSpans(audioSource: ArrayAudioSampleSource(samples: samples),
                                                         spans: [0..<seconds]).first,
              voice.allSatisfy(\.isFinite) else { return nil }
        let options = VoiceMath.suggestions(for: voice, from: profiles)
        guard let best = options.first else { return nil }
        let runnerUp = options.count > 1 ? options[1].similarity : -1
        let sure = best.similarity >= VoiceMath.liveThreshold && best.similarity - runnerUp >= VoiceMath.margin
        return LiveSpeaker(name: best.name, sure: sure)
    }
}

/// Computes a voice embedding for parts of a recording that's already on disk,
/// for meetings recorded before voices were stored.
final class SpeakerEmbedder: @unchecked Sendable {
    static let shared = SpeakerEmbedder()
    private var diarizer: OfflineDiarizerManager?

    func embedding(audio url: URL, spans: [Range<Double>]) async throws -> [Float]? {
        guard !spans.isEmpty else { return nil }
        if diarizer == nil {
            try await ModelDownloadConsent.shared.require()
            let manager = OfflineDiarizerManager(config: .default)
            try await manager.prepareModels()
            diarizer = manager
        }
        guard let diarizer else { return nil }
        let samples = try await AudioConverter().resampleAudioFile(url)
        let total = Double(samples.count) / MeetingTranscriber.sampleRate
        let valid = spans.filter { $0.lowerBound < total }.map { $0.lowerBound..<min($0.upperBound, total) }
        guard !valid.isEmpty else { return nil }
        let vectors = try await diarizer.embedSpans(audioSource: ArrayAudioSampleSource(samples: samples), spans: valid)
        return VoiceMath.average(vectors)
    }
}
