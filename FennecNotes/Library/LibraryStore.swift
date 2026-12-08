import AppKit
import Foundation

enum AudioRetention: String, CaseIterable, Identifiable {
    case immediately, days7, days30, forever
    var id: String { rawValue }
    var label: String {
        switch self {
        case .immediately: return String(localized: "Direkt löschen")
        case .days7: return String(localized: "Nach 7 Tagen")
        case .days30: return String(localized: "Nach 30 Tagen")
        case .forever: return String(localized: "Für immer behalten")
        }
    }
    /// Short, for the segmented control in the settings.
    var shortLabel: String {
        switch self {
        case .immediately: return String(localized: "Nicht")
        case .days7: return String(localized: "7 Tage")
        case .days30: return String(localized: "30 Tage")
        case .forever: return String(localized: "Immer")
        }
    }

    var days: Int? {
        switch self {
        case .immediately: return 0
        case .days7: return 7
        case .days30: return 30
        case .forever: return nil
        }
    }
}

/// The library: a folder tree on disk. Folders are directories, meetings are `.fennec` directories.
/// Any sync service that syncs that folder syncs FennecNotes.
@MainActor
final class LibraryStore: ObservableObject {
    @Published private(set) var root: URL
    @Published private(set) var tree: [FolderNode] = []
    @Published private(set) var meetings: [MeetingRef] = []
    @Published private(set) var templates: [NoteTemplate] = []
    /// Remembered voices (see LibraryStore+Voices).
    @Published var voices: [VoiceProfile] = []
    @Published var lastError: String?
    /// Bumped whenever files change on disk; open documents compare against it.
    @Published private(set) var diskRevision = 0

    @Published var retention: AudioRetention = AudioRetention(rawValue: UserDefaults.standard.string(forKey: "audioRetention") ?? "") ?? .days7 {
        didSet { UserDefaults.standard.set(retention.rawValue, forKey: "audioRetention") }
    }
    /// Audio can be large; by default it stays on this Mac and only text syncs.
    @Published var syncAudio: Bool = UserDefaults.standard.bool(forKey: "syncAudio") {
        didSet { UserDefaults.standard.set(syncAudio, forKey: "syncAudio") }
    }

    private var watcher: FileWatcher?
    var location: LibraryLocation { SyncLocations.describe(root) }

    init() {
        root = SyncLocations.current
        open(root)
    }

    // MARK: Opening

    func open(_ url: URL) {
        root = url
        do {
            try prepare(url)
        } catch {
            lastError = String(localized: "Bibliothek konnte nicht geöffnet werden: \(error.localizedDescription)")
        }
        reload()
        watcher = FileWatcher { [weak self] _ in
            guard let self else { return }
            self.reload()
            self.diskRevision += 1
        }
        watcher?.start(url)
        cleanUpAudio()
    }

    func changeLocation(to newURL: URL, moveExisting: Bool) {
        do {
            if moveExisting {
                try SyncLocations.moveLibrary(from: root, to: newURL)
            } else {
                try FileManager.default.createDirectory(at: newURL, withIntermediateDirectories: true)
                SyncLocations.current = newURL
            }
            open(newURL)
        } catch {
            lastError = String(localized: "Speicherort konnte nicht geändert werden: \(error.localizedDescription)")
        }
    }

    var configURL: URL { root.appending(path: MeetingFiles.configFolder, directoryHint: .isDirectory) }
    private var templatesURL: URL { configURL.appending(path: "templates", directoryHint: .isDirectory) }

    private func prepare(_ url: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: url.appending(path: MeetingFiles.configFolder + "/templates"), withIntermediateDirectories: true)
        let libraryFile = url.appending(path: MeetingFiles.configFolder + "/library.json")
        if !fm.fileExists(atPath: libraryFile.path) {
            try FileIO.write(Data(#"{"format": 1, "app": "FennecNotes"}"#.utf8), to: libraryFile)
            // A fresh library starts empty; folders are the user's to make.
        }
        let existing = (try? fm.contentsOfDirectory(atPath: url.appending(path: MeetingFiles.configFolder + "/templates").path)) ?? []
        if existing.filter({ $0.hasSuffix(".json") }).isEmpty {
            for template in TemplateRenderer.builtIn { try saveTemplateFile(template, in: url) }
        }
    }

    // MARK: Scanning

    func reload() {
        let fm = FileManager.default
        var all: [MeetingRef] = []

        func scan(_ dir: URL) -> [FolderNode] {
            guard let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else { return [] }
            var folders: [FolderNode] = []
            for item in items {
                let isDir = (try? item.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
                guard isDir, item.lastPathComponent != MeetingFiles.configFolder else { continue }
                if item.pathExtension == MeetingFiles.bundleExtension {
                    if let info = loadInfo(item) { all.append(MeetingRef(url: item, info: info)) }
                } else {
                    let children = scan(item)
                    let direct = (try? fm.contentsOfDirectory(atPath: item.path))?.filter { $0.hasSuffix("." + MeetingFiles.bundleExtension) }.count ?? 0
                    folders.append(FolderNode(url: item, name: item.lastPathComponent, children: children, meetingCount: direct))
                }
            }
            return folders.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }

        tree = scan(root)
        meetings = all.sorted { $0.info.createdAt > $1.info.createdAt }
        loadVoices()
        templates = loadTemplates()
    }

    private func loadInfo(_ bundle: URL) -> MeetingInfo? {
        let url = bundle.appending(path: MeetingFiles.info)
        guard let data = try? FileIO.read(url) else { return nil }
        return try? JSONDecoder.iso.decode(MeetingInfo.self, from: data)
    }

    func meetings(in folder: URL?, recursive: Bool) -> [MeetingRef] {
        guard let folder else { return meetings }
        let prefix = folder.standardizedFileURL.path + "/"
        return meetings.filter {
            recursive ? $0.url.standardizedFileURL.path.hasPrefix(prefix) : $0.folderURL.standardizedFileURL == folder.standardizedFileURL
        }
    }

    func relativePath(_ url: URL) -> String {
        let base = root.standardizedFileURL.path
        let path = url.standardizedFileURL.path
        return path.hasPrefix(base) ? String(path.dropFirst(base.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/")) : path
    }

    // MARK: Folders

    @discardableResult
    func createFolder(named name: String, in parent: URL?) -> URL? {
        let url = FileIO.uniqueURL((parent ?? root).appending(path: FileIO.safeName(name), directoryHint: .isDirectory))
        do {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            reload()
            return url
        } catch {
            lastError = error.localizedDescription
            return nil
        }
    }

    @discardableResult
    func renameFolder(_ url: URL, to name: String) -> URL? {
        let safe = FileIO.safeName(name)
        guard !safe.isEmpty, safe != url.lastPathComponent else { return nil }
        let target = FileIO.uniqueURL(url.deletingLastPathComponent().appending(path: safe, directoryHint: .isDirectory))
        var moved = false
        perform { try FileIO.move(url, to: target); moved = true }
        if moved { remapTemplateFolders(from: url, to: target) }
        return moved ? target : nil
    }

    /// Moves a folder (with everything in it) into another folder, or to the top level for `nil`.
    /// Returns the new location, or nil if nothing moved (same place, or into itself).
    @discardableResult
    func moveFolder(_ url: URL, into parent: URL?) -> URL? {
        let source = url.standardizedFileURL
        let destination = (parent ?? root).standardizedFileURL
        // Compared as paths: URL equality depends on a trailing slash.
        guard source.path != root.standardizedFileURL.path,
              destination.path != source.deletingLastPathComponent().standardizedFileURL.path,
              destination.path != source.path,
              !destination.path.hasPrefix(source.path + "/")
        else { return nil }
        let target = FileIO.uniqueURL(destination.appending(path: source.lastPathComponent, directoryHint: .isDirectory))
        var moved = false
        perform { try FileIO.move(source, to: target); moved = true }
        if moved { remapTemplateFolders(from: source, to: target) }
        return moved ? target : nil
    }

    /// Template folder assignments are relative paths, so they follow a renamed or moved folder.
    private func remapTemplateFolders(from old: URL, to new: URL) {
        let oldPath = relativePath(old), newPath = relativePath(new)
        guard !oldPath.isEmpty, oldPath != newPath else { return }
        var changed = false
        for var template in templates {
            let folders = template.folders.map { path -> String in
                if path == oldPath { return newPath }
                if path.hasPrefix(oldPath + "/") { return newPath + String(path.dropFirst(oldPath.count)) }
                return path
            }
            guard folders != template.folders else { continue }
            template.folders = folders
            do { try saveTemplateFile(template, in: root); changed = true } catch { lastError = error.localizedDescription }
        }
        if changed { templates = loadTemplates() }
    }

    /// Moves to the Trash (recoverable), never deletes outright.
    func trash(_ url: URL) {
        perform { try FileManager.default.trashItem(at: url, resultingItemURL: nil) }
    }

    @discardableResult
    func move(_ meeting: MeetingRef, to folder: URL?) -> Bool {
        // Already there: moving would only rename it to "… 2".
        guard (folder ?? root).standardizedFileURL.path != meeting.folderURL.standardizedFileURL.path else { return false }
        let target = FileIO.uniqueURL((folder ?? root).appending(path: meeting.url.lastPathComponent, directoryHint: .isDirectory))
        var moved = false
        perform { try FileIO.move(meeting.url, to: target); moved = true }
        return moved
    }

    private func perform(_ body: () throws -> Void) {
        do { try body() } catch { lastError = error.localizedDescription }
        reload()
    }

    // MARK: Meetings

    func createMeeting(title: String, source: String, in folder: URL?, participants: [String] = []) throws -> MeetingRef {
        let info = MeetingInfo(id: UUID(), title: title, createdAt: Date(), source: source,
                               templateID: template(for: folder).id, participants: participants)
        let stamp = Self.folderDateFormatter.string(from: info.createdAt)
        let url = FileIO.uniqueURL((folder ?? root).appending(path: "\(stamp) \(FileIO.safeName(title)).\(MeetingFiles.bundleExtension)", directoryHint: .isDirectory))
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try writeInfo(info, to: url)
        try FileIO.write(TemplateRenderer.render(template(for: folder), info: info), to: url.appending(path: MeetingFiles.notes))
        reload()
        return MeetingRef(url: url, info: info)
    }

    func writeInfo(_ info: MeetingInfo, to bundle: URL) throws {
        try FileIO.write(try JSONEncoder.pretty.encode(info), to: bundle.appending(path: MeetingFiles.info))
    }

    func updateInfo(_ meeting: MeetingRef, _ change: (inout MeetingInfo) -> Void) {
        var info = loadInfo(meeting.url) ?? meeting.info
        change(&info)
        perform { try writeInfo(info, to: meeting.url) }
    }

    func rename(_ meeting: MeetingRef, to title: String) {
        updateInfo(meeting) { $0.title = title }
        let stamp = Self.folderDateFormatter.string(from: meeting.info.createdAt)
        let target = FileIO.uniqueURL(meeting.folderURL.appending(path: "\(stamp) \(FileIO.safeName(title)).\(MeetingFiles.bundleExtension)", directoryHint: .isDirectory))
        if target.lastPathComponent != meeting.url.lastPathComponent {
            perform { try FileIO.move(meeting.url, to: target) }
        }
    }

    static let folderDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH.mm"
        return f
    }()

    // MARK: Audio

    /// Audio syncs only when enabled; otherwise it stays in a local cache keyed by meeting id.
    func audioFolder(for info: MeetingInfo, bundle: URL) -> URL {
        if syncAudio { return bundle.appending(path: MeetingFiles.audioFolder, directoryHint: .isDirectory) }
        return URL.applicationSupportDirectory.appending(path: "FennecNotes/Audio/\(info.id.uuidString)", directoryHint: .isDirectory)
    }

    func audioFiles(for meeting: MeetingRef) -> [URL] {
        let candidates = [audioFolder(for: meeting.info, bundle: meeting.url),
                          meeting.url.appending(path: MeetingFiles.audioFolder, directoryHint: .isDirectory),
                          URL.applicationSupportDirectory.appending(path: "FennecNotes/Audio/\(meeting.info.id.uuidString)", directoryHint: .isDirectory)]
        for folder in candidates {
            let files = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
                .filter { ["m4a", "wav", "caf"].contains($0.pathExtension.lowercased()) }
            if !files.isEmpty { return files.sorted { $0.lastPathComponent < $1.lastPathComponent } }
        }
        return []
    }

    /// Deletes audio older than the retention setting. Text, notes and summaries always stay.
    func cleanUpAudio() {
        guard let days = retention.days, days > 0 else { return }
        let cutoff = Date().addingTimeInterval(-Double(days) * 86_400)
        for meeting in meetings where !meeting.info.keepAudio && !meeting.info.audioDeleted && meeting.info.createdAt < cutoff {
            deleteAudio(meeting)
        }
    }

    func deleteAudio(_ meeting: MeetingRef) {
        for file in audioFiles(for: meeting) { try? FileManager.default.removeItem(at: file) }
        updateInfo(meeting) { $0.audioDeleted = true }
    }

    // MARK: Templates

    private func loadTemplates() -> [NoteTemplate] {
        let files = (try? FileManager.default.contentsOfDirectory(at: templatesURL, includingPropertiesForKeys: nil)) ?? []
        let loaded = files.filter { $0.pathExtension == "json" }
            .compactMap { try? JSONDecoder().decode(NoteTemplate.self, from: FileIO.read($0)) }
        let list = loaded.isEmpty ? TemplateRenderer.builtIn : loaded
        return list.sorted { a, b in
            if (a.id == NoteTemplate.defaultID) != (b.id == NoteTemplate.defaultID) { return a.id == NoteTemplate.defaultID }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
    }

    func template(for folder: URL?) -> NoteTemplate {
        let path = folder.map(relativePath) ?? ""
        // The deepest matching folder wins, so "Kunden/Nordwerk" can override "Kunden".
        let match = templates
            .flatMap { t in t.folders.map { (t, $0) } }
            .filter { !path.isEmpty && (path == $0.1 || path.hasPrefix($0.1 + "/")) }
            .max { $0.1.count < $1.1.count }
        return match?.0 ?? templates.first { $0.id == NoteTemplate.defaultID } ?? TemplateRenderer.builtIn[0]
    }

    func saveTemplate(_ template: NoteTemplate) {
        perform { try saveTemplateFile(template, in: root) }
    }

    func deleteTemplate(_ template: NoteTemplate) {
        trash(templatesURL.appending(path: "\(template.id).json"))
    }

    private func saveTemplateFile(_ template: NoteTemplate, in library: URL) throws {
        let url = library.appending(path: MeetingFiles.configFolder + "/templates/\(template.id).json")
        try FileIO.write(try JSONEncoder.pretty.encode(template), to: url)
    }

    // MARK: Search

    private var searchCache: [URL: (date: Date, text: String)] = [:]

    /// Title, participants, speaker names, notes and transcript of a meeting, cached until its files change.
    private func searchableText(_ meeting: MeetingRef) -> String {
        let notes = meeting.url.appending(path: MeetingFiles.notes)
        let transcript = meeting.url.appending(path: MeetingFiles.transcriptMarkdown)
        let date = [FileIO.modificationDate(notes), FileIO.modificationDate(transcript), FileIO.modificationDate(meeting.url.appending(path: MeetingFiles.info))]
            .compactMap { $0 }.max() ?? .distantPast
        if let cached = searchCache[meeting.url], cached.date == date { return cached.text }
        let parts = [meeting.info.title] + meeting.info.participants + Array(meeting.info.speakerNames.values)
            + [(try? String(contentsOf: notes, encoding: .utf8)) ?? "", (try? String(contentsOf: transcript, encoding: .utf8)) ?? ""]
        let text = parts.joined(separator: "\n")
        searchCache[meeting.url] = (date, text)
        return text
    }

    /// Every word of the query must appear somewhere (case and accent insensitive).
    func matches(_ meeting: MeetingRef, query: String) -> Bool {
        let words = query.split(separator: " ").map(String.init).filter { !$0.isEmpty }
        guard !words.isEmpty else { return true }
        let text = searchableText(meeting)
        return words.allSatisfy { text.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
    }

    /// A short excerpt around the first hit outside the title, for the result list.
    func snippet(_ meeting: MeetingRef, query: String) -> String? {
        guard let word = query.split(separator: " ").first.map(String.init), !word.isEmpty,
              meeting.info.title.range(of: word, options: [.caseInsensitive, .diacriticInsensitive]) == nil else { return nil }
        let text = searchableText(meeting)
        guard let hit = text.range(of: word, options: [.caseInsensitive, .diacriticInsensitive]) else { return nil }
        let start = text.index(hit.lowerBound, offsetBy: -40, limitedBy: text.startIndex) ?? text.startIndex
        let end = text.index(hit.upperBound, offsetBy: 70, limitedBy: text.endIndex) ?? text.endIndex
        let excerpt = text[start..<end].replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: #"<!--[^>]*-->"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        return (start > text.startIndex ? "… " : "") + excerpt + (end < text.endIndex ? " …" : "")
    }

    // MARK: Export

    func revealInFinder(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
}
