import Foundation
import NaturalLanguage

/// Alles Sprachspezifische an einer Stelle. Neue Sprache = neuer Eintrag in `LanguageRegistry.all`.
struct SupportedLanguage: Identifiable, Hashable {
    let id: String              // ISO-Code, z. B. "de"
    let nlLanguage: NLLanguage
    let displayName: String
    let meLabel: String         // Label für den Mikrofon-Track
    let speakerPrefix: String   // "Sprecher A", "Speaker A", …
    let chunkInstructions: String
    let summaryInstructions: String
}

enum LanguageRegistry {
    static let german = SupportedLanguage(
        id: "de",
        nlLanguage: .german,
        displayName: "Deutsch",
        meLabel: "Ich",
        speakerPrefix: "Sprecher",
        chunkInstructions: """
        Du fasst einen Ausschnitt eines Meeting-Transkripts zusammen. Antworte auf Deutsch in kurzen \
        Stichpunkten. Behalte Namen, Zahlen, Entscheidungen und Aufgaben bei. Erfinde nichts.
        """,
        summaryInstructions: """
        Du erstellst Meeting-Protokolle. Antworte ausschließlich auf Deutsch. Nutze nur Informationen aus \
        dem Transkript und den Notizen. Notizen des Nutzers zeigen, was ihm wichtig war. Erfinde nichts.
        """
    )

    static let english = SupportedLanguage(
        id: "en",
        nlLanguage: .english,
        displayName: "English",
        meLabel: "Me",
        speakerPrefix: "Speaker",
        chunkInstructions: """
        You summarize an excerpt of a meeting transcript. Answer in English with short bullet points. \
        Keep names, numbers, decisions and tasks. Do not invent anything.
        """,
        summaryInstructions: """
        You write meeting minutes. Answer only in English. Use only information from the transcript and \
        the notes. The user's notes show what mattered to them. Do not invent anything.
        """
    )

    static let all: [SupportedLanguage] = [german, english]
    static let fallback = german

    /// Erkennt die überwiegende Sprache, beschränkt auf die unterstützten Sprachen.
    static func detect(_ text: String) -> SupportedLanguage {
        let recognizer = NLLanguageRecognizer()
        recognizer.languageConstraints = all.map(\.nlLanguage)
        recognizer.processString(text)
        guard let dominant = recognizer.dominantLanguage else { return fallback }
        return all.first { $0.nlLanguage == dominant } ?? fallback
    }
}
