import Foundation

/// meeting.json inside a `.fennec` meeting folder.
struct MeetingInfo: Codable, Hashable {
    var id: UUID
    var title: String
    var createdAt: Date
    var durationSeconds: Double = 0
    var source: String = "mic"            // "mic", "teams", "slack"
    var language: String?                  // "de", "en", …
    var templateID: String?
    var keepAudio = false                  // overrides the retention setting
    var audioDeleted = false
    var speakerNames: [String: String] = [:] // "Sprecher A" -> "Anna Weber"
    var participants: [String] = []        // from the calendar, when allowed
    var dismissedVoiceSuggestions: [String]? // speaker labels whose name suggestions were dismissed
}

/// summary.json — what the summary engine produced, kept so blocks can be re-rendered.
struct SummaryData: Codable, Equatable {
    struct ActionTask: Codable, Equatable { var task: String; var owner: String }
    var overview: String
    var decisions: [String]
    var actionItems: [ActionTask]
    var openQuestions: [String]
    var language: String
    var createdAt: Date
}

/// A meeting as listed in the UI. `url` is its `.fennec` folder.
struct MeetingRef: Identifiable, Hashable {
    var url: URL
    var info: MeetingInfo
    var id: URL { url }
    var folderURL: URL { url.deletingLastPathComponent() }
}

/// A directory in the library = a folder in the sidebar.
struct FolderNode: Identifiable, Hashable {
    var url: URL
    var name: String
    var children: [FolderNode]
    var meetingCount: Int        // direct meetings only
    var id: URL { url }
    var optionalChildren: [FolderNode]? { children.isEmpty ? nil : children }
    var totalCount: Int { meetingCount + children.reduce(0) { $0 + $1.totalCount } }
}

enum MeetingFiles {
    static let bundleExtension = "fennec"
    static let info = "meeting.json"
    static let notes = "notes.md"
    static let transcriptJSON = "transcript.json"
    static let transcriptMarkdown = "transcript.md"
    static let summary = "summary.json"
    static let speakers = "speakers.json"   // voice embedding per speaker label
    static let audioFolder = "audio"
    static let configFolder = "_FennecNotes"   // templates, themes, library.json
}
