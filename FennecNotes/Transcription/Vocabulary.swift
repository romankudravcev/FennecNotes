import FluidAudioKit
import Foundation

/// The user's own words (names, products, jargon) that speech recognition should spell right.
enum Vocabulary {
    /// One term per line. Lines starting with # are comments.
    static func parse(_ text: String) -> [String] {
        text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }
    }

    /// Terms for one meeting: the user's list plus the people it can know about
    /// (calendar participants, remembered voices). For people the first name is added too,
    /// since that's how they're usually addressed.
    static func terms(custom: [String], people: [String]) -> [String] {
        var result: [String] = []
        var seen: Set<String> = []
        func add(_ term: String) {
            let term = term.trimmingCharacters(in: .whitespaces)
            // Very short terms match ordinary words too often.
            guard term.count >= 3, seen.insert(term.lowercased()).inserted else { return }
            result.append(term)
        }
        custom.forEach(add)
        for person in people {
            // Calendar entries are sometimes e-mail addresses; use the part before the @.
            let name = person.contains("@")
                ? String(person.split(separator: "@")[0]).replacingOccurrences(of: ".", with: " ").capitalized
                : person
            add(name)
            if let first = name.split(separator: " ").first, first.count < name.count { add(String(first)) }
        }
        return result
    }
}

/// Corrects transcripts towards the vocabulary: a small separate model checks whether a term
/// was actually said where the transcript has a similar-looking word, and only then replaces it.
actor VocabularyBooster {
    static let shared = VocabularyBooster()

    /// How alike a transcribed word must look to a term before it may be replaced.
    /// Above FluidAudio's default (0.5), because meetings are mostly German and the checking
    /// model is trained on English; a wrong replacement is worse than a missed one.
    private static let minSimilarity: Float = 0.65

    private var ctcModels: CtcModels?
    private var session: VocabularyBoostingSession?
    private var sessionTerms: [String] = []

    var isActive: Bool { session != nil }

    /// Prepares boosting for these terms; an empty list turns it off.
    /// The first time this downloads the checking model (about 100 MB).
    func configure(terms: [String]) async throws {
        guard !terms.isEmpty else {
            session = nil
            sessionTerms = []
            return
        }
        guard terms != sessionTerms || session == nil else { return }
        if ctcModels == nil {
            try await ModelDownloadConsent.shared.require()
            ctcModels = try await CtcModels.downloadAndLoad(variant: .ctc110m)
        }
        guard let ctcModels else { return }
        let vocabulary = CustomVocabularyContext(terms: terms.map { CustomVocabularyTerm(text: $0) })
        session = try await VocabularyBoostingSession(
            vocabulary: vocabulary, ctcModels: ctcModels,
            thresholds: .init(minSimilarity: Self.minSimilarity))
        sessionTerms = terms
    }

    /// The transcript with vocabulary corrections, or unchanged when nothing matched.
    func correct(_ text: String, timings: [TokenTiming], audio: [Float]) async -> String {
        guard let session, !timings.isEmpty else { return text }
        guard session.hasCTCRescoringCandidates(text: text, tokenTimings: timings) else { return text }
        guard let output = await session.rescore(text: text, tokenTimings: timings, audioSamples: audio),
              output.wasModified else { return text }
        return output.text
    }
}
