import Foundation

/// Own terms for speech recognition, kept as a plain text file in the library so it syncs
/// and can be edited anywhere: `_FennecNotes/vocabulary.txt`, one term per line.
extension LibraryStore {
    var vocabularyURL: URL { configURL.appending(path: "vocabulary.txt") }

    var vocabularyText: String {
        (try? FileIO.read(vocabularyURL)).flatMap { String(data: $0, encoding: .utf8) } ?? ""
    }

    var vocabularyTerms: [String] { Vocabulary.parse(vocabularyText) }

    func saveVocabulary(_ text: String) {
        guard text != vocabularyText else { return }
        do {
            try FileIO.write(Data(text.utf8), to: vocabularyURL)
        } catch {
            lastError = String(localized: "Begriffe konnten nicht gespeichert werden: \(error.localizedDescription)")
        }
    }

    /// Everything recognition should know for this meeting.
    func vocabulary(for meeting: MeetingRef) -> [String] {
        let includePeople = UserDefaults.standard.object(forKey: "vocabularyIncludesPeople") as? Bool ?? true
        let people = includePeople ? meeting.info.participants + voices.map(\.name) : []
        return Vocabulary.terms(custom: vocabularyTerms, people: people)
    }
}
