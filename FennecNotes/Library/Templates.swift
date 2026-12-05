import Foundation

/// A notes template: an ordered list of blocks. Automatic blocks are filled after the meeting.
struct NoteTemplate: Codable, Identifiable, Equatable {
    enum BlockKind: String, Codable, CaseIterable, Identifiable {
        case heading, summary, decisions, actionItems, openQuestions, participants, text, myNotes
        var id: String { rawValue }

        var label: String {
            switch self {
            case .heading: return String(localized: "Überschrift")
            case .summary: return String(localized: "Zusammenfassung")
            case .decisions: return String(localized: "Entscheidungen")
            case .actionItems: return String(localized: "Aufgaben als Checkliste")
            case .openQuestions: return String(localized: "Offene Fragen")
            case .participants: return String(localized: "Teilnehmende")
            case .text: return String(localized: "Fester Text")
            case .myNotes: return String(localized: "Meine Notizen")
            }
        }

        var isAutomatic: Bool { [.summary, .decisions, .actionItems, .openQuestions, .participants].contains(self) }
    }

    struct Block: Codable, Identifiable, Equatable {
        var id = UUID()
        var kind: BlockKind
        /// Heading text or fixed markdown. Placeholders: {title}, {date}.
        var text: String = ""
    }

    var id: String
    var name: String
    /// Folders (paths relative to the library root) whose new meetings use this template.
    var folders: [String] = []
    var blocks: [Block]

    static let defaultID = "standard"
}

enum TemplateRenderer {
    static func marker(_ kind: NoteTemplate.BlockKind) -> (open: String, close: String) {
        ("<!-- fennec:\(kind.rawValue) -->", "<!-- /fennec:\(kind.rawValue) -->")
    }

    /// Initial notes for a new meeting. Automatic blocks get markers so they can be filled in later
    /// without touching anything the user wrote.
    static func render(_ template: NoteTemplate, info: MeetingInfo) -> String {
        let date = info.createdAt.formatted(date: .abbreviated, time: .omitted)
        var parts: [String] = []
        for block in template.blocks {
            switch block.kind {
            case .heading:
                let text = block.text.isEmpty ? "{title} · {date}" : block.text
                parts.append("# " + text.replacingOccurrences(of: "{title}", with: info.title).replacingOccurrences(of: "{date}", with: date))
            case .text:
                parts.append(block.text.replacingOccurrences(of: "{title}", with: info.title).replacingOccurrences(of: "{date}", with: date))
            case .myNotes:
                parts.append("## \(NoteTemplate.BlockKind.myNotes.label)\n\n")
            default:
                let m = marker(block.kind)
                parts.append("## \(sectionTitle(block.kind))\n\(m.open)\n_\(String(localized: "Wird nach dem Meeting automatisch ausgefüllt."))_\n\(m.close)")
            }
        }
        return parts.joined(separator: "\n\n") + "\n"
    }

    /// Replaces the content of every automatic block that exists in `notes`.
    static func fill(_ notes: String, summary: SummaryData?, participants: [String]) -> String {
        var result = notes
        for kind in NoteTemplate.BlockKind.allCases where kind.isAutomatic {
            guard let body = content(kind, summary: summary, participants: participants) else { continue }
            let m = marker(kind)
            guard let start = result.range(of: m.open), let end = result.range(of: m.close, range: start.upperBound..<result.endIndex) else { continue }
            result.replaceSubrange(start.upperBound..<end.lowerBound, with: "\n" + body + "\n")
        }
        return result
    }

    /// Markdown for the whole summary, for notes that have no template blocks.
    static func summaryMarkdown(_ s: SummaryData) -> String {
        ["## \(String(localized: "Zusammenfassung"))\n" + s.overview,
         s.decisions.isEmpty ? nil : "## \(String(localized: "Entscheidungen"))\n" + s.decisions.map { "- \($0)" }.joined(separator: "\n"),
         s.actionItems.isEmpty ? nil : "## \(String(localized: "Aufgaben"))\n" + checklist(s.actionItems),
         s.openQuestions.isEmpty ? nil : "## \(String(localized: "Offene Fragen"))\n" + s.openQuestions.map { "- \($0)" }.joined(separator: "\n")]
            .compactMap { $0 }.joined(separator: "\n\n")
    }

    static func hasAutomaticBlocks(_ notes: String) -> Bool { notes.contains("<!-- fennec:") }

    private static func sectionTitle(_ kind: NoteTemplate.BlockKind) -> String {
        kind == .actionItems ? String(localized: "Aufgaben") : kind.label
    }

    private static func checklist(_ items: [SummaryData.ActionTask]) -> String {
        items.map { "- [ ] \($0.task)" + ($0.owner.isEmpty ? "" : " · \($0.owner)") }.joined(separator: "\n")
    }

    private static func content(_ kind: NoteTemplate.BlockKind, summary: SummaryData?, participants: [String]) -> String? {
        switch kind {
        case .participants:
            return participants.isEmpty ? nil : participants.map { "- \($0)" }.joined(separator: "\n")
        case .summary:
            return summary?.overview
        case .decisions:
            guard let s = summary else { return nil }
            return s.decisions.isEmpty ? "_\(String(localized: "Keine Entscheidungen erkannt."))_" : s.decisions.map { "- \($0)" }.joined(separator: "\n")
        case .actionItems:
            guard let s = summary else { return nil }
            return s.actionItems.isEmpty ? "_\(String(localized: "Keine Aufgaben erkannt."))_" : checklist(s.actionItems)
        case .openQuestions:
            guard let s = summary else { return nil }
            return s.openQuestions.isEmpty ? "_\(String(localized: "Keine offenen Fragen."))_" : s.openQuestions.map { "- \($0)" }.joined(separator: "\n")
        default:
            return nil
        }
    }

    // MARK: Built-in templates

    /// Written to the library once, in the app's language at that moment.
    static let builtIn: [NoteTemplate] = {
        func b(_ kind: NoteTemplate.BlockKind, _ text: String = "") -> NoteTemplate.Block { .init(kind: kind, text: text) }
        return [
            NoteTemplate(id: "standard", name: String(localized: "Standard"), blocks: [b(.heading), b(.summary), b(.decisions), b(.actionItems), b(.myNotes)]),
            NoteTemplate(id: "daily", name: "Daily Standup", folders: ["Daily Standups"],
                         blocks: [b(.heading), b(.summary), b(.text, String(localized: "## Blocker\n- ")), b(.actionItems), b(.myNotes)]),
            NoteTemplate(id: "sprint", name: String(localized: "Sprint-Planung"), folders: [String(localized: "Sprint & Planung")],
                         blocks: [b(.heading), b(.summary), b(.decisions), b(.actionItems),
                                  b(.text, String(localized: "## Kapazität\n| Person | Fokus | Tage |\n| --- | --- | --- |\n|  |  |  |")), b(.myNotes)]),
            NoteTemplate(id: "retro", name: "Retro", folders: ["Retros"],
                         blocks: [b(.heading), b(.text, String(localized: "## Was lief gut\n- \n\n## Was lief nicht gut\n- ")), b(.summary), b(.actionItems), b(.myNotes)]),
            NoteTemplate(id: "customer", name: String(localized: "Kundengespräch"), folders: [String(localized: "Kunden")],
                         blocks: [b(.heading), b(.participants), b(.summary), b(.decisions), b(.actionItems), b(.openQuestions), b(.myNotes)]),
            NoteTemplate(id: "oneonone", name: "1:1", folders: ["1:1s"],
                         blocks: [b(.heading), b(.summary), b(.actionItems), b(.myNotes)]),
        ]
    }()
}
