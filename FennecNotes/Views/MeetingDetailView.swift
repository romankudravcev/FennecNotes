import AppKit
import SwiftUI

/// Notes on the left, transcript on the right (as in the design).
struct MeetingDetailView: View {
    @ObservedObject var document: MeetingDocument
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.theme) private var theme
    @AppStorage("showTranscript") private var showTranscript = true
    /// In a narrow window notes and transcript take turns instead of sitting side by side.
    @State private var narrowShowsTranscript = false

    /// Below this width notes and transcript don't fit next to each other.
    static let sideBySideWidth: CGFloat = 720

    var body: some View {
        GeometryReader { proxy in
            let narrow = proxy.size.width < Self.sideBySideWidth
            Group {
                if narrow {
                    ZStack {
                        NotesPane(document: document, compact: true,
                                  transcriptVisible: narrowShowsTranscript,
                                  toggleTranscript: { withAnimation(.smooth(duration: 0.25)) { narrowShowsTranscript.toggle() } })
                        if narrowShowsTranscript {
                            TranscriptPane(document: document, compact: true,
                                           close: { withAnimation(.smooth(duration: 0.25)) { narrowShowsTranscript = false } })
                                .transition(.move(edge: .trailing))
                        }
                    }
                    .clipped()
                } else {
                    HSplitView {
                        NotesPane(document: document, compact: proxy.size.width < 900,
                                  transcriptVisible: showTranscript,
                                  toggleTranscript: { showTranscript.toggle() })
                            .frame(minWidth: 380, idealWidth: 560, maxHeight: .infinity)
                        if showTranscript {
                            TranscriptPane(document: document, compact: false, close: nil)
                                .frame(minWidth: 300, idealWidth: 400, maxHeight: .infinity)
                                .transition(.move(edge: .trailing).combined(with: .opacity))
                        }
                    }
                    .animation(.spring(response: 0.35, dampingFraction: 0.85), value: showTranscript)
                }
            }
        }
        .background(theme.bgApp)
        .onDisappear { document.saveNotes() }
        .alert("Gleichzeitig bearbeitet", isPresented: Binding(get: { document.conflictMessage != nil }, set: { if !$0 { document.conflictMessage = nil } })) {
            Button("OK", role: .cancel) {}
            Button("Im Finder zeigen") { library.revealInFinder(document.ref.url) }
        } message: {
            Text(document.conflictMessage ?? "")
        }
    }
}

// MARK: Notes

private struct NotesPane: View {
    @ObservedObject var document: MeetingDocument
    /// Narrow layout: smaller margins, icon-only controls.
    var compact: Bool
    var transcriptVisible: Bool
    var toggleTranscript: () -> Void
    @EnvironmentObject private var library: LibraryStore
    /// Not observed: the notes don't need to redraw while audio plays.
    @EnvironmentObject private var app: AppState
    private var player: MeetingAudioPlayer { app.player }
    @EnvironmentObject private var recording: RecordingController
    @Environment(\.theme) private var theme
    @StateObject private var editor = EditorController()

    private var margin: CGFloat { compact ? 16 : 24 }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Text("Notizen").font(.display(16)).foregroundStyle(theme.text).lineLimit(1).fixedSize()
                if !compact, let id = document.info.templateID, let t = library.templates.first(where: { $0.id == id }) {
                    SettingsLink {
                        HStack(spacing: 5) {
                            Text("Vorlage: \(t.name)")
                            Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold))
                        }
                        .font(.inter(12, .semibold))
                        .foregroundStyle(theme.color("accent-text-strong"))
                        .padding(.horizontal, 10).frame(height: 28)
                        .background(theme.surfaceAccent, in: RoundedRectangle(cornerRadius: 7))
                        .overlay(RoundedRectangle(cornerRadius: 7).stroke(theme.color("border-accent")))
                    }
                    .buttonStyle(.plain)
                    .help("Vorlagen bearbeiten")
                }
                Spacer(minLength: 8)
                if compact {
                    // One button that flips between editing and preview.
                    Button { editor.preview.toggle() } label: {
                        Image(systemName: editor.preview ? "pencil" : "eye")
                            .font(.system(size: 13, weight: .medium))
                            .frame(width: 32, height: 32)
                            .foregroundStyle(theme.text)
                            .background(theme.bgSubtle, in: RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                    .help(editor.preview ? "Bearbeiten" : "Vorschau")
                } else {
                    SegmentedSwitch(selection: $editor.preview, off: "Bearbeiten", on: "Vorschau")
                }
                Button(action: toggleTranscript) {
                    Image(systemName: "sidebar.right")
                        .font(.system(size: 13, weight: .medium))
                        .frame(width: 32, height: 32)
                        .foregroundStyle(transcriptVisible ? theme.color("accent-text-strong") : theme.textMuted)
                        .background(transcriptVisible ? theme.surfaceAccent : theme.bgSubtle, in: RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
                .keyboardShortcut("t", modifiers: [.command, .option])
                .help(transcriptVisible ? "Transkript ausblenden (⌥⌘T)" : "Transkript einblenden (⌥⌘T)")
            }
            .padding(.horizontal, margin).padding(.top, compact ? 12 : 18).padding(.bottom, 10)

            // Scrolls sideways instead of squeezing when the window is narrow.
            ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                tool("textformat.size", "Überschrift") { editor.linePrefix("## ") }
                tool("bold", "Fett (⌘B)") { editor.wrap("**", "**") }
                tool("italic", "Kursiv (⌘I)") { editor.wrap("*", "*") }
                tool("checklist", "Checkliste") { editor.linePrefix("- [ ] ") }
                tool("list.bullet", "Liste") { editor.linePrefix("- ") }
                tool("tablecells", "Tabelle") { editor.insert("\n| Spalte | Spalte |\n| --- | --- |\n|  |  |\n") }
                tool("chevron.left.forwardslash.chevron.right", "Code") { editor.wrap("`", "`") }
                tool("link", "Link") { editor.wrap("[", "](https://)") }
                tool("photo", "Bild einfügen (auch per ⌘V oder Drag & Drop)") { pickImages() }
                tool("arrow.uturn.backward", "Rückgängig (⌘Z)") { editor.undo() }
                tool("arrow.uturn.forward", "Wiederholen (⇧⌘Z)") { editor.redo() }
                Button { insertQuote() } label: {
                    if compact { Image(systemName: "text.quote") } else { Text("Transkript-Zitat einfügen").lineLimit(1).fixedSize() }
                }
                    .font(.inter(12))
                    .buttonStyle(.plain)
                    .foregroundStyle(theme.color("accent-text-strong"))
                    .padding(.horizontal, 10).frame(height: 32)
                    .background(theme.surfaceAccent, in: RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(theme.color("border-accent")))
                    .disabled(document.segments.isEmpty)
                    .help("Fügt den gerade gespielten (oder letzten) Transkript-Abschnitt als Zitat ein")
            }
            .padding(.horizontal, margin - 4)
            }
            .disabled(editor.preview)
            .opacity(editor.preview ? 0.4 : 1)
            .padding(.bottom, 10)
            .overlay(alignment: .bottom) { Rectangle().fill(theme.color("divider")).frame(height: 1).padding(.horizontal, margin) }

            MarkdownEditor(text: document.notes, theme: theme, controller: editor,
                           assetFolder: document.ref.url,
                           onChange: { document.notesChanged($0) },
                           onLink: openLink,
                           onRegenerate: { recording.regenerateSummary(for: document) },
                           onImage: { data, ext in document.saveImage(data, ext: ext) })
                .padding(.top, 6)
        }
        .background(theme.surface)
    }

    private func tool(_ symbol: String, _ help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 13, weight: .medium)).frame(width: 32, height: 32).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(theme.text)
        .help(help)
    }

    private func pickImages() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = true
        panel.prompt = "Einfügen"
        guard panel.runModal() == .OK else { return }
        var markdown = ""
        for url in panel.urls {
            guard let data = try? Data(contentsOf: url) else { continue }
            if let path = document.saveImage(data, ext: url.pathExtension.isEmpty ? "png" : url.pathExtension) {
                markdown += "![\(url.deletingPathExtension().lastPathComponent)](\(path))\n"
            }
        }
        if !markdown.isEmpty { editor.insert("\n" + markdown) }
    }

    private func insertQuote() {
        let segment = document.segments.first { $0.id == player.activeSegment } ?? document.segments.last
        guard let segment else { return }
        editor.insert("\n> „\(segment.text)“\n> [\(document.displayName(for: segment)) · \(segment.start.timestamp) ▸ anhören](fennec://seek?t=\(Int(segment.start)))\n")
    }

    /// `fennec://seek?t=724` links (from transcript quotes) jump the player; other links open in the browser.
    private func openLink(_ url: URL) {
        if url.scheme == "fennec", let t = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "t" })?.value, let seconds = Double(t) {
            player.seek(to: seconds)
            player.play()
        } else if ["http", "https", "mailto"].contains(url.scheme ?? "") {
            NSWorkspace.shared.open(url)
        }
    }
}

// MARK: Transcript

private struct TranscriptPane: View {
    @ObservedObject var document: MeetingDocument
    var compact: Bool
    /// Set in the narrow layout, where the transcript covers the notes: goes back to them.
    var close: (() -> Void)?
    @EnvironmentObject private var recording: RecordingController
    @EnvironmentObject private var player: MeetingAudioPlayer
    @Environment(\.theme) private var theme
    @State private var renamingSpeaker: String?
    @State private var nameInput = ""

    private var isLive: Bool {
        recording.isRecording && recording.meeting?.info.id == document.info.id
    }

    private var speakers: [String] {
        var seen: [String] = []
        for s in document.segments where !seen.contains(s.speaker) { seen.append(s.speaker) }
        return seen
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                if let close {
                    Button(action: close) {
                        HStack(spacing: 4) {
                            Image(systemName: "chevron.left").font(.system(size: 11, weight: .semibold))
                            Text("Notizen").font(.inter(13, .medium))
                        }
                        .foregroundStyle(theme.accentText)
                        .padding(.horizontal, 8).frame(height: 28)
                        .background(theme.bgSubtle, in: RoundedRectangle(cornerRadius: 7))
                    }
                    .buttonStyle(.plain)
                    .help("Zurück zu den Notizen (⌥⌘T)")
                }
                Text(isLive ? "Live-Transkript" : "Transkript").font(.display(16)).foregroundStyle(theme.text)
                    .lineLimit(1)
                if isLive { Circle().fill(theme.record).frame(width: 8, height: 8) }
                Spacer()
            }

            if isLive {
                LiveTextBox(title: LanguageRegistry.fallback.meLabel, color: theme.color("speaker-me"), feed: recording.feed, mic: true)
                if case .recording(.app, _) = recording.phase {
                    LiveTextBox(title: "Meeting", color: theme.color("speaker-2"), feed: recording.feed, mic: false)
                }
            } else if document.segments.isEmpty {
                Spacer()
                Text(processingText).font(.inter(13)).foregroundStyle(theme.textMuted).frame(maxWidth: .infinity)
                Spacer()
            } else {
                speakerChips
                ForEach(document.voiceSuggestions.keys.sorted(), id: \.self) { label in
                    VoiceSuggestionBar(label: label, color: speakerStyle(label).0,
                                       options: document.voiceSuggestions[label] ?? [],
                                       pick: { document.renameSpeaker(label, to: $0) },
                                       dismiss: { document.dismissVoiceSuggestions(for: label) })
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 6) {
                            ForEach(document.segments) { segment in
                                let style = speakerStyle(segment.speaker)
                                SegmentRow(segment: segment, name: document.displayName(for: segment), color: style.0,
                                           active: player.activeSegment == segment.id, playing: player.isPlaying && player.activeSegment == segment.id,
                                           canPlay: player.hasAudio) { player.play(segment) }
                                    .id(segment.id)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    .onChange(of: player.activeSegment) { _, id in
                        guard let id else { return }
                        withAnimation(.smooth(duration: 0.3)) { proxy.scrollTo(id, anchor: .center) }
                    }
                    .onAppear { player.setTimeline(document.segments) }
                    .onChange(of: document.segments.map(\.id)) { _, _ in player.setTimeline(document.segments) }
                }
                PlayerBar(document: document)
            }
        }
        .padding(.horizontal, compact ? 16 : 24).padding(.vertical, compact ? 12 : 18)
        .background(theme.bgApp)
        .alert("Sprecher benennen", isPresented: Binding(get: { renamingSpeaker != nil }, set: { if !$0 { renamingSpeaker = nil } })) {
            TextField("Name", text: $nameInput)
            // Voices it might be, as one-click answers.
            ForEach(renamingSpeaker.flatMap { document.voiceSuggestions[$0] } ?? []) { option in
                Button("\(option.name) (\(option.percent) %)") {
                    if let label = renamingSpeaker { document.renameSpeaker(label, to: option.name) }
                    renamingSpeaker = nil
                }
            }
            Button("Speichern") {
                if let label = renamingSpeaker { document.renameSpeaker(label, to: nameInput) }
                renamingSpeaker = nil
            }
            Button("Abbrechen", role: .cancel) { renamingSpeaker = nil }
        } message: {
            Text("Gilt für alle Abschnitte von „\(renamingSpeaker ?? "")“ in diesem Meeting. Die Stimme wird gemerkt und in späteren Meetings automatisch erkannt.")
        }
    }

    private var processingText: String {
        if case .processing(let text) = recording.phase, recording.meeting?.info.id == document.info.id { return text }
        return document.info.source == "manual" ? "Diese Notiz hat kein Transkript." : "Noch kein Transkript."
    }

    private var speakerChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(speakers, id: \.self) { label in
                    let style = speakerStyle(label)
                    let named = document.info.speakerNames[label]
                    Button {
                        nameInput = named ?? ""
                        renamingSpeaker = label
                    } label: {
                        if named == nil && !isMe(label) {
                            // Unnamed speakers look like the design's "suggestion" chip.
                            HStack(spacing: 6) {
                                Text(label)
                                Text("Benennen").font(.inter(11, .semibold))
                                    .padding(.horizontal, 7).padding(.vertical, 2)
                                    .foregroundStyle(theme.bgApp)
                                    .background(style.0, in: Capsule())
                            }
                            .font(.inter(12, .semibold))
                            .foregroundStyle(style.0)
                            .padding(.leading, 10).padding(.trailing, 4).padding(.vertical, 3)
                            .overlay(Capsule().strokeBorder(style.0.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [3, 2])))
                        } else {
                            Chip(text: named ?? label, color: style.0, background: style.1)
                        }
                    }
                    .buttonStyle(.plain)
                    .help("Sprecher benennen")
                }
            }
        }
    }

    private func isMe(_ label: String) -> Bool { LanguageRegistry.all.map(\.meLabel).contains(label) }

    /// (text color, chip background) per speaker, from the speaker tokens.
    private func speakerStyle(_ speaker: String) -> (Color, Color) {
        if isMe(speaker) { return (theme.color("speaker-me"), theme.color("speaker-me-bg")) }
        let others = speakers.filter { !isMe($0) }
        switch (others.firstIndex(of: speaker) ?? 0) % 3 {
        case 0: return (theme.color("speaker-2"), theme.color("speaker-2-bg"))
        case 1: return (theme.color("speaker-3"), theme.color("speaker-3-bg"))
        default: return (theme.color("speaker-4"), theme.color("speaker-4-border").opacity(0.35))
        }
    }
}

private struct SegmentRow: View {
    let segment: TranscriptSegment
    let name: String
    let color: Color
    let active: Bool
    let playing: Bool
    let canPlay: Bool
    let play: () -> Void
    @Environment(\.theme) private var theme
    @State private var hovering = false

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Text(segment.start.timestamp)
                .font(.mono(12))
                .foregroundStyle(theme.textMuted)
                .frame(width: 44, alignment: .leading)
                .padding(.top, 3)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(name).font(.inter(14, .semibold)).foregroundStyle(color)
                    if canPlay {
                        Button(action: play) {
                            Image(systemName: playing ? "pause.fill" : "play.fill")
                                .font(.system(size: 8))
                                .frame(width: 22, height: 22)
                                .foregroundStyle(active ? theme.onAccent : theme.textSecondary)
                                .background(active ? theme.accent : theme.surface, in: Circle())
                                .overlay(Circle().stroke(active ? .clear : theme.borderStrong))
                        }
                        .buttonStyle(.plain)
                        .opacity(hovering || active ? 1 : 0)
                        .help(playing ? "Pause" : "Ab \(segment.start.timestamp) abspielen")
                    }
                }
                .frame(minHeight: 24)
                Text(segment.text).font(.inter(14)).foregroundStyle(theme.text).lineSpacing(3).textSelection(.enabled)
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(active ? theme.surfaceAccent : .clear, in: RoundedRectangle(cornerRadius: 8))
        .overlay(alignment: .leading) {
            // Accent bar on the left edge marks the part being played.
            Capsule().fill(theme.accent).frame(width: 3).padding(.vertical, 6)
                .opacity(playing ? 1 : 0)
        }
        .animation(.smooth(duration: 0.3), value: active)
        .animation(.smooth(duration: 0.3), value: playing)
        .onHover { hovering = $0 }
        .draggable("> „\(segment.text)“\n> [\(name) · \(segment.start.timestamp) ▸ anhören](fennec://seek?t=\(Int(segment.start)))\n")
    }
}

/// "Who is Speaker A?" with the remembered voices that sound like them.
private struct VoiceSuggestionBar: View {
    let label: String
    let color: Color
    let options: [VoiceSuggestion]
    let pick: (String) -> Void
    let dismiss: () -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "person.wave.2").font(.system(size: 12)).foregroundStyle(color)
            (Text("Wer ist ") + Text(label).foregroundColor(color).fontWeight(.semibold) + Text("?"))
                .font(.inter(12)).foregroundStyle(theme.textSecondary)
                .lineLimit(1).fixedSize()
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(options) { option in
                        Button { pick(option.name) } label: {
                            HStack(spacing: 5) {
                                Text(option.name).font(.inter(12, .semibold)).foregroundStyle(theme.text)
                                Text("\(option.percent) %").font(.mono(11)).foregroundStyle(theme.textMuted)
                            }
                            .padding(.horizontal, 9).padding(.vertical, 4)
                            .background(theme.surface, in: Capsule())
                            .overlay(Capsule().stroke(theme.borderStrong))
                        }
                        .buttonStyle(.plain)
                        .help("\(label) ist \(option.name)")
                    }
                }
            }
            Button(action: dismiss) {
                Image(systemName: "xmark").font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(theme.textMuted).frame(width: 20, height: 20)
            }
            .buttonStyle(.plain)
            .help("Keiner davon")
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(theme.surfaceAccent.opacity(0.6), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(theme.border))
    }
}

private struct PlayerBar: View {
    @ObservedObject var document: MeetingDocument
    @EnvironmentObject private var player: MeetingAudioPlayer
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 12) {
            if player.hasAudio {
                Button { player.toggle() } label: {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 11))
                        .frame(width: 32, height: 32)
                        .foregroundStyle(theme.onPrimary)
                        .background(theme.primary, in: Circle())
                }
                .buttonStyle(.plain)
                // Redrawn every frame while playing, so the bar glides instead of jumping.
                TimelineView(.animation(paused: !player.isPlaying)) { _ in
                    let _ = player.positionChanged
                    let now = player.playhead
                    HStack(spacing: 12) {
                        ProgressTrack(value: player.duration > 0 ? now / player.duration : 0) { fraction in
                            player.seek(to: fraction * player.duration)
                        }
                        .frame(minWidth: 80)
                        Text("\(now.timestamp) / \(player.duration.timestamp)")
                            .font(.mono(12)).foregroundStyle(theme.textMuted).fixedSize()
                    }
                }
                // Shrinks with the pane: full sentence → short badge → icon only.
                ViewThatFits(in: .horizontal) {
                    Text(retentionHint).lineLimit(1).fixedSize()
                    Label(retentionShort, systemImage: retentionIcon).lineLimit(1).fixedSize()
                    Image(systemName: retentionIcon)
                }
                .font(.inter(12)).foregroundStyle(theme.textMuted)
                .layoutPriority(1)
                .help(retentionHint)
            } else {
                Image(systemName: "waveform.slash").foregroundStyle(theme.textMuted)
                Text(document.info.audioDeleted ? "Audio wurde gemäß Einstellung gelöscht." : "Kein Audio auf diesem Gerät.")
                    .font(.inter(12)).foregroundStyle(theme.textMuted)
                Spacer()
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(theme.border))
    }

    private var retentionHint: String {
        if document.info.keepAudio { return "Audio wird behalten" }
        guard let days = library.retention.days, days > 0 else { return "Audio wird behalten" }
        let remaining = days - (Calendar.current.dateComponents([.day], from: document.info.createdAt, to: Date()).day ?? 0)
        return "Audio wird in \(max(remaining, 0)) Tagen gelöscht"
    }

    /// Compact form for narrow panes, e.g. "7 T." or "∞".
    private var retentionShort: String {
        if document.info.keepAudio { return "Behalten" }
        guard let days = library.retention.days, days > 0 else { return "Behalten" }
        let remaining = days - (Calendar.current.dateComponents([.day], from: document.info.createdAt, to: Date()).day ?? 0)
        return "\(max(remaining, 0)) T."
    }

    private var retentionIcon: String {
        retentionShort == "Behalten" ? "lock" : "clock.arrow.circlepath"
    }
}

/// Thin track with accent fill, as in the design. Click or drag to seek.
private struct ProgressTrack: View {
    let value: Double
    let seek: (Double) -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(theme.border).frame(height: 4)
                Capsule().fill(theme.accent).frame(width: max(0, min(1, value)) * geo.size.width, height: 4)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { g in
                seek(max(0, min(1, g.location.x / max(geo.size.width, 1))))
            })
        }
        .frame(height: 20)
    }
}

private struct LiveTextBox: View {
    let title: String
    let color: Color
    @ObservedObject var feed: LiveFeed
    let mic: Bool
    private var text: LiveText { mic ? feed.liveMic : feed.liveSystem }
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.inter(14, .semibold)).foregroundStyle(color)
            ScrollViewReader { proxy in
                ScrollView {
                    (Text(text.confirmed).foregroundColor(theme.text) + Text(text.volatile.isEmpty ? "" : " " + text.volatile).foregroundColor(theme.textMuted))
                        .font(.inter(14))
                        .lineSpacing(3)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                    Color.clear.frame(height: 1).id("end")
                }
                .onChange(of: text) { _, _ in proxy.scrollTo("end", anchor: .bottom) }
            }
            .overlay { if text.isEmpty { Text("Warte auf Sprache …").font(.inter(13)).foregroundStyle(theme.textMuted) } }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(theme.border))
    }
}
