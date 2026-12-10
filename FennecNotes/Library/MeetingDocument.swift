import Foundation

/// The meeting currently open in the window: notes, transcript and summary, saved back to its `.fennec` folder.
/// Handles edits arriving from other devices through the sync service.
@MainActor
final class MeetingDocument: ObservableObject {
    @Published private(set) var ref: MeetingRef
    @Published var notes: String = ""
    @Published private(set) var segments: [TranscriptSegment] = []
    @Published private(set) var summary: SummaryData?
    @Published var conflictMessage: String?
    /// Speaker label → voices it might be, for speakers that weren't recognised for sure.
    @Published private(set) var voiceSuggestions: [String: [VoiceSuggestion]] = [:]
    /// The last two speakers put together, so it can be undone while the meeting is open.
    @Published private(set) var lastMerge: SpeakerMerge?

    struct SpeakerMerge: Equatable {
        /// The label that went away and the one it went into.
        let from: String
        let into: String
        /// Names shown for both at the time, for the undo bar.
        let fromName: String
        let intoName: String
        fileprivate let segments: [TranscriptSegment]
        fileprivate let names: [String: String]
        fileprivate let dismissed: [String]?
    }

    private let library: LibraryStore
    private var notesOnDisk = ""
    private var notesDiskDate: Date?
    private var saveTask: Task<Void, Never>?

    var info: MeetingInfo { ref.info }
    var notesURL: URL { ref.url.appending(path: MeetingFiles.notes) }

    init(_ ref: MeetingRef, library: LibraryStore) {
        self.ref = ref
        self.library = library
        load()
    }

    func load() {
        notesOnDisk = (try? FileIO.readString(notesURL)) ?? ""
        notesDiskDate = FileIO.modificationDate(notesURL)
        notes = notesOnDisk
        loadTranscriptAndSummary()
    }

    func refreshVoiceSuggestions() {
        let fresh = library.voiceSuggestions(for: ref)
        if fresh != voiceSuggestions { voiceSuggestions = fresh }
    }

    func dismissVoiceSuggestions(for label: String) {
        library.dismissVoiceSuggestions(for: label, in: ref)
        if let updated = library.meetings.first(where: { $0.info.id == ref.info.id }) { ref = updated }
        refreshVoiceSuggestions()
    }

    private func loadTranscriptAndSummary() {
        defer { refreshVoiceSuggestions() }
        if let data = try? FileIO.read(ref.url.appending(path: MeetingFiles.transcriptJSON)) {
            segments = (try? JSONDecoder.iso.decode([TranscriptSegment].self, from: data)) ?? []
        } else {
            segments = []
        }
        if let data = try? FileIO.read(ref.url.appending(path: MeetingFiles.summary)) {
            summary = try? JSONDecoder.iso.decode(SummaryData.self, from: data)
        } else {
            summary = nil
        }
    }

    /// Called by the editor on every change; saves after a short pause.
    func notesChanged(_ text: String) {
        guard text != notes else { return }
        notes = text
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled else { return }
            self?.saveNotes()
        }
    }

    func saveNotes() {
        saveTask?.cancel()
        guard notes != notesOnDisk else { return }
        // Someone else (another Mac, via the sync service) changed the file since we read it:
        // keep their version as a conflict copy, then write ours.
        if let diskDate = FileIO.modificationDate(notesURL), let known = notesDiskDate, diskDate > known,
           let theirs = try? FileIO.readString(notesURL), theirs != notesOnDisk, theirs != notes {
            let stamp = Date().formatted(.dateTime.year().month().day().hour().minute()).replacingOccurrences(of: ":", with: ".")
            let copy = FileIO.uniqueURL(ref.url.appending(path: "notes – Konflikt \(stamp).md"))
            try? FileIO.write(theirs, to: copy)
            conflictMessage = String(localized: "Die Notizen wurden gleichzeitig auf einem anderen Gerät geändert. Diese Version wurde als „\(copy.lastPathComponent)“ im Meeting-Ordner gesichert.")
        }
        do {
            try FileIO.write(notes, to: notesURL)
            notesOnDisk = notes
            notesDiskDate = FileIO.modificationDate(notesURL)
        } catch {
            library.lastError = String(localized: "Notizen konnten nicht gespeichert werden: \(error.localizedDescription)")
        }
    }

    /// Called when the file watcher saw changes. Takes over remote edits if we have no unsaved typing.
    func diskChanged() {
        if let moved = library.meetings.first(where: { $0.info.id == ref.info.id }) {
            ref = moved
        }
        guard let diskDate = FileIO.modificationDate(notesURL), diskDate != notesDiskDate else {
            loadTranscriptAndSummary()
            return
        }
        let theirs = (try? FileIO.readString(notesURL)) ?? notesOnDisk
        if notes == notesOnDisk {
            notes = theirs
        }
        notesOnDisk = theirs
        notesDiskDate = diskDate
        loadTranscriptAndSummary()
    }

    // MARK: Results from the recording pipeline

    func setTranscript(_ segments: [TranscriptSegment]) {
        self.segments = segments
        do {
            try FileIO.write(try JSONEncoder.pretty.encode(segments), to: ref.url.appending(path: MeetingFiles.transcriptJSON))
            try FileIO.write(segments.markdown, to: ref.url.appending(path: MeetingFiles.transcriptMarkdown))
        } catch {
            library.lastError = String(localized: "Transkript konnte nicht gespeichert werden: \(error.localizedDescription)")
        }
    }

    func setSummary(_ summary: SummaryData) {
        self.summary = summary
        try? FileIO.write(try JSONEncoder.pretty.encode(summary), to: ref.url.appending(path: MeetingFiles.summary))
        applySummaryToNotes()
    }

    /// Fills the template's automatic blocks; notes without blocks get the summary appended once.
    func applySummaryToNotes() {
        guard let summary else { return }
        if TemplateRenderer.hasAutomaticBlocks(notes) {
            notes = TemplateRenderer.fill(notes, summary: summary, participants: info.participants)
        } else if !notes.contains(summary.overview) {
            notes += (notes.hasSuffix("\n") || notes.isEmpty ? "\n" : "\n\n") + TemplateRenderer.summaryMarkdown(summary) + "\n"
        }
        saveNotes()
    }

    /// Quick notes from the overlay go to the end of "Meine Notizen", with a link that jumps to that moment.
    /// The heading is in the app's language; notes made in the other language keep theirs.
    func appendQuickNote(_ text: String, at seconds: Double) {
        let line = "- [\(seconds.timestamp)](fennec://seek?t=\(Int(seconds))) \(text)"
        let ownHeading = "## \(NoteTemplate.BlockKind.myNotes.label)"
        let found = [ownHeading, "## Meine Notizen", "## My notes"].lazy.compactMap { self.notes.range(of: $0) }.first
        if let heading = found {
            if let next = notes.range(of: "\n## ", range: heading.upperBound..<notes.endIndex) {
                notes.insert(contentsOf: line + "\n", at: notes.index(after: next.lowerBound))
            } else {
                notes = notes.trimmingCharacters(in: .newlines) + "\n" + line + "\n"
            }
        } else {
            notes = notes.trimmingCharacters(in: .newlines) + "\n\n" + ownHeading + "\n" + line + "\n"
        }
        saveNotes()
    }

    /// Stores an image in the meeting folder (`images/…`, so it syncs along) and returns its relative path.
    func saveImage(_ data: Data, ext: String) -> String? {
        let folder = ref.url.appending(path: "images", directoryHint: .isDirectory)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let stamp = Date().formatted(.iso8601.year().month().day().time(includingFractionalSeconds: false))
                .replacingOccurrences(of: ":", with: "-")
            // No spaces, so the markdown link works without escaping.
            let url = folder.appending(path: "bild-\(stamp)-\(UUID().uuidString.prefix(6).lowercased()).\(ext.lowercased())")
            try FileIO.write(data, to: url)
            return "images/" + url.lastPathComponent
        } catch {
            library.lastError = String(localized: "Bild konnte nicht gespeichert werden: \(error.localizedDescription)")
            return nil
        }
    }

    func renameSpeaker(_ label: String, to name: String) {
        let name = name.trimmingCharacters(in: .whitespaces)
        // The name another speaker of this meeting already has: the recognition split one person
        // in two, so the two become one.
        if !name.isEmpty, let other = info.speakerNames.first(where: { $0.key != label && $0.value.caseInsensitiveCompare(name) == .orderedSame })?.key,
           segments.contains(where: { $0.speaker == other }) {
            mergeSpeaker(label, into: other)
            return
        }
        library.updateInfo(ref) { $0.speakerNames[label] = name.isEmpty ? nil : name }
        if let updated = library.meetings.first(where: { $0.info.id == ref.info.id }) { ref = updated }
        if !name.isEmpty { rememberVoice(of: label, as: name) }
        refreshVoiceSuggestions()
    }

    /// Remembers the speaker's voice under the name, so later meetings recognise them.
    /// Older meetings have no stored voices yet; then the voice is taken from the audio.
    private func rememberVoice(of label: String, as name: String) {
        // Only people on the meeting track; "Ich" is the mic.
        let theirs = segments.filter { $0.speaker == label && $0.source == .system }
        guard !theirs.isEmpty else { return }
        if let stored = library.speakerEmbeddings(for: ref)[label] {
            library.learnVoice(name: name, embedding: stored)
            return
        }
        guard let audio = library.audioFiles(for: ref).first(where: { $0.deletingPathExtension().lastPathComponent == "system" }) else { return }
        // The longest parts give the cleanest voice; a couple of minutes is plenty.
        var spans: [Range<Double>] = []
        var total = 0.0
        for segment in theirs.sorted(by: { $0.end - $0.start > $1.end - $1.start }) where segment.end - segment.start >= 1 {
            spans.append(segment.start..<segment.end)
            total += segment.end - segment.start
            if total > 120 { break }
        }
        guard !spans.isEmpty else { return }
        let meeting = ref
        Task { [weak self] in
            let embedding = try? await SpeakerEmbedder.shared.embedding(audio: audio, spans: spans)
            guard let self else { return }
            guard let embedding else {
                self.library.lastError = String(localized: "Die Stimme von „\(name)“ konnte nicht gelernt werden.")
                return
            }
            var stored = self.library.speakerEmbeddings(for: meeting)
            stored[label] = embedding
            self.library.setSpeakerEmbeddings(stored, for: meeting)
            self.library.learnVoice(name: name, embedding: embedding)
        }
    }

    func displayName(for segment: TranscriptSegment) -> String {
        info.speakerNames[segment.speaker] ?? segment.speaker
    }

    func displayName(forSpeaker label: String) -> String {
        info.speakerNames[label] ?? label
    }

    // MARK: Merging speakers

    /// The speaker recognition sometimes hears one person as two. Gives every part of `label` to
    /// `target`; `target` keeps its name, or takes `label`'s if it had none. Undo with `undoMerge()`.
    func mergeSpeaker(_ label: String, into target: String) {
        guard label != target, segments.contains(where: { $0.speaker == label }) else { return }
        let undo = SpeakerMerge(from: label, into: target,
                                fromName: displayName(forSpeaker: label), intoName: displayName(forSpeaker: target),
                                segments: segments, names: info.speakerNames, dismissed: info.dismissedVoiceSuggestions)
        setTranscript(segments.map { segment in
            var segment = segment
            if segment.speaker == label { segment.speaker = target }
            return segment
        })
        library.updateInfo(ref) { info in
            if info.speakerNames[target] == nil, let name = info.speakerNames[label] { info.speakerNames[target] = name }
            info.speakerNames[label] = nil
            // The label is gone; don't offer names for it any more.
            var dismissed = info.dismissedVoiceSuggestions ?? []
            if !dismissed.contains(label) { dismissed.append(label) }
            info.dismissedVoiceSuggestions = dismissed
        }
        if let updated = library.meetings.first(where: { $0.info.id == ref.info.id }) { ref = updated }
        lastMerge = undo
        refreshVoiceSuggestions()
    }

    func undoMerge() {
        guard let merge = lastMerge else { return }
        setTranscript(merge.segments)
        library.updateInfo(ref) { info in
            info.speakerNames = merge.names
            info.dismissedVoiceSuggestions = merge.dismissed
        }
        if let updated = library.meetings.first(where: { $0.info.id == ref.info.id }) { ref = updated }
        lastMerge = nil
        refreshVoiceSuggestions()
    }

    func dismissMergeUndo() {
        lastMerge = nil
    }
}
