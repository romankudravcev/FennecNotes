import Foundation

/// One meeting's text as the assistant reads it.
struct MeetingMaterial: Sendable {
    var id: UUID
    var title: String
    var date: Date
    var durationSeconds: Double
    var participants: [String]
    var speakerNames: [String: String]
    var notes: String
    var segments: [TranscriptSegment]
    var summary: SummaryData?

    init(info: MeetingInfo, notes: String, segments: [TranscriptSegment], summary: SummaryData?) {
        id = info.id
        title = info.title
        date = info.createdAt
        durationSeconds = info.durationSeconds
        participants = info.participants
        speakerNames = info.speakerNames
        self.notes = notes
        self.segments = segments
        self.summary = summary
    }

    /// Reads a meeting from its `.fennec` folder. Safe to call off the main thread.
    static func load(_ ref: MeetingRef) -> MeetingMaterial {
        let notes = (try? FileIO.readString(ref.url.appending(path: MeetingFiles.notes))) ?? ""
        let segments = (try? FileIO.read(ref.url.appending(path: MeetingFiles.transcriptJSON)))
            .flatMap { try? JSONDecoder.iso.decode([TranscriptSegment].self, from: $0) } ?? []
        let summary = (try? FileIO.read(ref.url.appending(path: MeetingFiles.summary)))
            .flatMap { try? JSONDecoder.iso.decode(SummaryData.self, from: $0) }
        return MeetingMaterial(info: ref.info, notes: notes, segments: segments, summary: summary)
    }
}

/// A meeting an answer can cite as `[M2 12:34]`.
struct CitedMeeting: Codable, Hashable, Sendable {
    var id: UUID
    var title: String
}

/// What goes to the model: the passages that fit, and which meetings they came from.
struct AssistantContext: Sendable {
    var text: String
    /// Meetings in the order they are numbered in the text (M1, M2, …).
    var meetings: [CitedMeeting]
    var passagesUsed: Int
    var passagesTotal: Int
    var isComplete: Bool { passagesUsed == passagesTotal }
}

/// Splits meetings into passages (summary, notes, stretches of transcript) and picks the ones that
/// match the question best until the model's budget is full. Everything is included when it fits.
/// The search is keyword based (BM25, with word beginnings matching so "Budget" finds "Budgetplanung").
enum ContextBuilder {
    private struct Passage {
        enum Kind: Int { case summary = 0, notes = 1, transcript = 2 }
        var meeting: Int
        var kind: Kind
        var position: Int
        var text: String
        var terms: [String]
    }

    /// `numbered`: several meetings, so timestamps are written as `[M2 12:34]`.
    static func build(_ meetings: [MeetingMaterial], query: String, budget: Int, numbered: Bool) -> AssistantContext {
        let meetings = meetings.sorted { $0.date < $1.date }
        var passages: [Passage] = []
        for (index, meeting) in meetings.enumerated() {
            passages += Self.passages(of: meeting, index: index, numbered: numbered)
        }
        let headers = meetings.enumerated().map { header(of: $1, index: $0, numbered: numbered) }

        var chosen = Set<Int>()
        let total = passages.reduce(0) { $0 + $1.text.count + 1 } + headers.reduce(0) { $0 + $1.count + 2 }
        if total <= budget {
            chosen = Set(passages.indices)
        } else {
            var used = 0
            var usedMeetings = Set<Int>()
            for index in rank(passages, query: query) {
                let passage = passages[index]
                var cost = passage.text.count + 1
                if !usedMeetings.contains(passage.meeting) { cost += headers[passage.meeting].count + 2 }
                guard used + cost <= budget else { continue }
                used += cost
                usedMeetings.insert(passage.meeting)
                chosen.insert(index)
            }
        }

        // Back into reading order: by meeting, then summary, notes, transcript in time order.
        var text = ""
        for meetingIndex in meetings.indices {
            let mine = passages.indices.filter { chosen.contains($0) && passages[$0].meeting == meetingIndex }
            guard !mine.isEmpty else { continue }
            text += headers[meetingIndex] + "\n"
            var lastKind: Passage.Kind?
            var lastPosition = -1
            for index in mine.sorted(by: { (passages[$0].kind.rawValue, passages[$0].position) < (passages[$1].kind.rawValue, passages[$1].position) }) {
                let passage = passages[index]
                if passage.kind != lastKind {
                    text += "\n" + heading(passage.kind) + "\n"
                } else if passage.kind == .transcript, passage.position != lastPosition + 1 {
                    text += "[…]\n"
                }
                text += passage.text + "\n"
                lastKind = passage.kind
                lastPosition = passage.position
            }
            text += "\n"
        }
        return AssistantContext(text: text.isEmpty ? "(no material)" : text,
                                meetings: meetings.map { CitedMeeting(id: $0.id, title: $0.title) },
                                passagesUsed: chosen.count, passagesTotal: passages.count)
    }

    // MARK: Passages

    private static func header(of meeting: MeetingMaterial, index: Int, numbered: Bool) -> String {
        let date = meeting.date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).year().hour().minute())
        var line = numbered ? "### M\(index + 1): \(meeting.title)" : "### \(meeting.title)"
        line += " (\(date)"
        if meeting.durationSeconds > 0 { line += ", \(Int(meeting.durationSeconds / 60)) min" }
        line += ")"
        if !meeting.participants.isEmpty { line += "\nParticipants: " + meeting.participants.joined(separator: ", ") }
        return line
    }

    private static func heading(_ kind: Passage.Kind) -> String {
        switch kind {
        case .summary: "Summary (generated):"
        case .notes: "The user's notes:"
        case .transcript: "Transcript:"
        }
    }

    private static func passages(of meeting: MeetingMaterial, index: Int, numbered: Bool) -> [Passage] {
        var result: [Passage] = []
        func add(_ kind: Passage.Kind, _ text: String) {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }
            let position = result.filter { $0.kind == kind }.count
            result.append(Passage(meeting: index, kind: kind, position: position, text: trimmed, terms: terms(of: trimmed)))
        }

        if let summary = meeting.summary {
            var text = summary.overview
            if !summary.decisions.isEmpty { text += "\nDecisions:\n" + summary.decisions.map { "- \($0)" }.joined(separator: "\n") }
            if !summary.actionItems.isEmpty {
                text += "\nAction items:\n" + summary.actionItems.map { "- \($0.task)" + ($0.owner.isEmpty ? "" : " (\($0.owner))") }.joined(separator: "\n")
            }
            if !summary.openQuestions.isEmpty { text += "\nOpen questions:\n" + summary.openQuestions.map { "- \($0)" }.joined(separator: "\n") }
            add(.summary, text)
        }

        // The summary is usually also in the notes (filled into the template); don't send it twice.
        var notes = meeting.notes
        if let overview = meeting.summary?.overview, !overview.isEmpty { notes = notes.replacingOccurrences(of: overview, with: "") }
        for chunk in chunks(of: notes, size: 1_200) { add(.notes, chunk) }

        // Transcript in stretches of about 900 characters, never splitting a line.
        var current = ""
        for segment in meeting.segments {
            let name = meeting.speakerNames[segment.speaker] ?? segment.speaker
            let stamp = numbered ? "M\(index + 1) \(segment.start.timestamp)" : segment.start.timestamp
            let line = "[\(stamp)] \(name): \(segment.text)"
            if !current.isEmpty, current.count + line.count > 900 {
                add(.transcript, current)
                current = ""
            }
            current += (current.isEmpty ? "" : "\n") + line
        }
        add(.transcript, current)
        return result
    }

    private static func chunks(of text: String, size: Int) -> [String] {
        var chunks: [String] = []
        var current = ""
        for paragraph in text.components(separatedBy: "\n\n") {
            if !current.isEmpty, current.count + paragraph.count > size {
                chunks.append(current)
                current = ""
            }
            current += (current.isEmpty ? "" : "\n\n") + paragraph
        }
        if !current.isEmpty { chunks.append(current) }
        return chunks
    }

    // MARK: Ranking

    /// Passage indices, best first. Ties (and questions without usable words, like "Fass zusammen")
    /// go by summary before notes before transcript, newer meetings first.
    private static func rank(_ passages: [Passage], query: String) -> [Int] {
        let queryTerms = Array(Set(terms(of: query)))
        let count = Double(passages.count)
        let averageLength = max(1, Double(passages.reduce(0) { $0 + $1.terms.count }) / max(count, 1))

        // How often each query word (or a word starting with it) appears in each passage.
        var frequencies = [[Int]](repeating: [], count: passages.count)
        var documentFrequency = [Int](repeating: 0, count: queryTerms.count)
        for (p, passage) in passages.enumerated() {
            let counts = queryTerms.map { term in passage.terms.reduce(0) { $0 + (matches($1, term) ? 1 : 0) } }
            frequencies[p] = counts
            for (t, c) in counts.enumerated() where c > 0 { documentFrequency[t] += 1 }
        }

        let k1 = 1.2, b = 0.75
        var scores = [Double](repeating: 0, count: passages.count)
        for p in passages.indices {
            let length = Double(passages[p].terms.count)
            for t in queryTerms.indices {
                let tf = Double(frequencies[p][t])
                guard tf > 0 else { continue }
                let idf = log(1 + (count - Double(documentFrequency[t]) + 0.5) / (Double(documentFrequency[t]) + 0.5))
                scores[p] += idf * tf * (k1 + 1) / (tf + k1 * (1 - b + b * length / averageLength))
            }
            // Summaries are dense: a match there is worth a little more.
            if passages[p].kind == .summary { scores[p] *= 1.3 }
        }

        return passages.indices.sorted { a, b in
            if scores[a] != scores[b] { return scores[a] > scores[b] }
            let pa = passages[a], pb = passages[b]
            if pa.kind != pb.kind { return pa.kind.rawValue < pb.kind.rawValue }
            if pa.meeting != pb.meeting { return pa.meeting > pb.meeting }   // newer first
            return pa.position < pb.position
        }
    }

    private static func matches(_ word: String, _ term: String) -> Bool {
        term.count >= 4 ? word.hasPrefix(term) : word == term
    }

    private static func terms(of text: String) -> [String] {
        text.lowercased()
            .folding(options: .diacriticInsensitive, locale: nil)
            .split { !$0.isLetter && !$0.isNumber }
            .map(String.init)
            .filter { $0.count >= 2 && !stopwords.contains($0) }
    }

    private static let stopwords: Set<String> = [
        // Deutsch
        "der", "die", "das", "den", "dem", "des", "ein", "eine", "einen", "einem", "einer", "und", "oder", "aber",
        "ist", "sind", "war", "waren", "wird", "werden", "wurde", "wurden", "hat", "haben", "hatte", "hatten",
        "ich", "du", "er", "sie", "es", "wir", "ihr", "mich", "mir", "uns", "euch", "ihm", "ihn", "ihnen",
        "was", "wer", "wie", "wo", "wann", "warum", "welche", "welcher", "welches", "wieso", "weshalb",
        "zu", "zum", "zur", "im", "in", "an", "am", "auf", "aus", "bei", "mit", "von", "vom", "fur", "uber", "um",
        "nicht", "noch", "auch", "nur", "schon", "so", "da", "dass", "denn", "dann", "als", "wenn", "ob",
        "gibt", "gab", "sein", "kann", "konnen", "soll", "sollen", "muss", "mussen", "gesagt", "meeting", "meetings",
        // English
        "the", "a", "an", "and", "or", "but", "is", "are", "was", "were", "be", "been", "has", "have", "had",
        "i", "you", "he", "she", "it", "we", "they", "me", "us", "them", "my", "our", "your", "their",
        "what", "who", "how", "where", "when", "why", "which", "to", "of", "in", "on", "at", "by", "for", "with",
        "from", "about", "not", "also", "only", "did", "do", "does", "said", "there", "this", "that",
    ]
}
