import Foundation
import FoundationModels

@Generable
struct ActionItem {
    @Guide(description: "The task, phrased as a short imperative sentence")
    var task: String
    @Guide(description: "Person responsible, if mentioned in the transcript; otherwise an empty string")
    var owner: String
}

@Generable
struct MeetingSummary {
    @Guide(description: "Summary of the meeting in 3 to 6 sentences")
    var overview: String
    @Guide(description: "Decisions that were made")
    var decisions: [String]
    @Guide(description: "Tasks and action items")
    var actionItems: [ActionItem]
    @Guide(description: "Questions that remained open")
    var openQuestions: [String]
}

extension MeetingSummary {
    func markdown(language: SupportedLanguage) -> String {
        let de = language.id == "de"
        var out = "# \(de ? "Zusammenfassung" : "Summary")\n\n\(overview)\n"
        if !decisions.isEmpty {
            out += "\n## \(de ? "Entscheidungen" : "Decisions")\n" + decisions.map { "- \($0)" }.joined(separator: "\n") + "\n"
        }
        if !actionItems.isEmpty {
            out += "\n## \(de ? "Aufgaben" : "Action items")\n" + actionItems.map {
                "- [ ] \($0.task)" + ($0.owner.isEmpty ? "" : " (\($0.owner))")
            }.joined(separator: "\n") + "\n"
        }
        if !openQuestions.isEmpty {
            out += "\n## \(de ? "Offene Fragen" : "Open questions")\n" + openQuestions.map { "- \($0)" }.joined(separator: "\n") + "\n"
        }
        return out
    }
}

/// Zusammenfassung mit Apples On-Device-Modell. Lange Transkripte werden in Abschnitten
/// zusammengefasst und dann zusammengeführt, weil das Kontextfenster klein ist.
final class AppleSummaryEngine {
    /// Grobe Abschnittsgröße in Zeichen (~1.500–2.000 Tokens).
    var chunkCharacters = 6_000

    static var availabilityDescription: String {
        let availability = SystemLanguageModel.default.availability
        if case .available = availability { return String(localized: "verfügbar") }
        return String(localized: "nicht verfügbar (\(String(describing: availability)))")
    }

    static var isAvailable: Bool {
        if case .available = SystemLanguageModel.default.availability { return true }
        return false
    }

    func summarize(transcript: String, notes: String, language: SupportedLanguage,
                   progress: @escaping (String) -> Void) async throws -> MeetingSummary {
        let chunks = Self.chunk(transcript, maxCharacters: chunkCharacters)
        var material = transcript

        if chunks.count > 1 {
            var partials: [String] = []
            for (index, chunk) in chunks.enumerated() {
                progress(String(localized: "Fasse Abschnitt \(index + 1)/\(chunks.count) zusammen …"))
                let session = LanguageModelSession(instructions: language.chunkInstructions)
                let response = try await session.respond(to: chunk)
                partials.append(response.content)
            }
            material = partials.enumerated().map { "Teil \($0.offset + 1):\n\($0.element)" }.joined(separator: "\n\n")
        }

        progress(String(localized: "Erstelle Zusammenfassung …"))
        let session = LanguageModelSession(instructions: language.summaryInstructions)
        var prompt = "Transkript:\n\(material)"
        if !notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            prompt += "\n\nNotizen des Nutzers:\n\(notes)"
        }
        let response = try await session.respond(to: prompt, generating: MeetingSummary.self)
        return response.content
    }

    static func chunk(_ text: String, maxCharacters: Int) -> [String] {
        var chunks: [String] = []
        var current = ""
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            if current.count + line.count + 1 > maxCharacters, !current.isEmpty {
                chunks.append(current)
                current = ""
            }
            current += line + "\n"
        }
        if !current.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { chunks.append(current) }
        return chunks
    }
}
