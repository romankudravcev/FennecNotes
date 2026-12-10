import AppKit
import SwiftUI

/// The notes, with the transcript in a drawer on the right. A handle in the middle of the
/// right edge pulls it out: click to open or close, drag to resize, fling to the right to close.
struct MeetingDetailView: View {
    @ObservedObject var document: MeetingDocument
    @ObservedObject var editor: EditorController
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var app: AppState
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("showTranscript") private var showTranscript = true
    @AppStorage("transcriptWidth") private var storedWidth: Double = 380
    /// In a narrow window the drawer slides over the notes, so it starts closed there.
    @State private var narrowOpen = false
    /// Width under the pointer while the handle is dragged.
    @State private var dragWidth: CGFloat?
    @State private var dragStartWidth: CGFloat?
    /// Dragged far enough to the right that letting go closes the drawer.
    @State private var armedToClose = false

    /// Below this width the drawer slides over the notes instead of sitting next to them.
    static let sideBySideWidth: CGFloat = 720
    static let minDrawer: CGFloat = 280
    static let minNotes: CGFloat = 360
    /// Narrower than this when let go, and the drawer closes.
    static let closeBelow: CGFloat = 170

    private var drawerSpring: Animation {
        reduceMotion ? .smooth(duration: 0.2) : .spring(response: 0.38, dampingFraction: 0.84)
    }

    var body: some View {
        GeometryReader { proxy in
            let total = proxy.size.width
            let narrow = total < Self.sideBySideWidth
            let isOpen = narrow ? narrowOpen : showTranscript
            let maxWidth = narrow ? max(Self.minDrawer, total - 44) : max(Self.minDrawer, total - Self.minNotes)
            let restWidth = min(max(CGFloat(storedWidth), Self.minDrawer), maxWidth)
            // Visible width of the drawer: follows the pointer while dragging, with a little
            // rubber band past the widest it may get.
            let width: CGFloat = {
                guard let drag = dragWidth else { return isOpen ? restWidth : 0 }
                return drag > maxWidth ? maxWidth + (drag - maxWidth) * 0.18 : drag
            }()
            // The pane keeps at least its smallest width and slides in, instead of squeezing.
            let paneWidth = max(width, min(restWidth, Self.minDrawer))
            let notesWidth = narrow ? total : total - width

            ZStack(alignment: .trailing) {
                NotesPane(document: document, editor: editor, compact: notesWidth < 560)
                    .padding(.trailing, narrow ? 0 : width)

                if narrow {
                    // Dim the notes under the drawer; a click on them closes it.
                    Color.black.opacity(0.18 * Double(min(width / max(paneWidth, 1), 1)))
                        .allowsHitTesting(width > 0)
                        .onTapGesture { setOpen(false, narrow: true) }
                }

                TranscriptPane(document: document, compact: narrow || width < 340)
                    .frame(width: paneWidth)
                    .frame(maxHeight: .infinity)
                    .background(theme.bgApp)
                    .overlay(alignment: .leading) { Rectangle().fill(theme.border).frame(width: 1) }
                    .compositingGroup()
                    .shadow(color: .black.opacity(narrow && width > 0 ? 0.16 : 0), radius: 16, x: -4)
                    .offset(x: paneWidth - width)
                    .opacity(width > 0 ? 1 : 0)
                    .allowsHitTesting(width > 0)
                    .accessibilityHidden(width == 0)

                TranscriptHandle(meetingID: document.info.id, open: isOpen, dragging: dragWidth != nil,
                                 armedToClose: armedToClose)
                    .offset(x: -max(width - TranscriptHandle.width / 2, 6))
                    .onTapGesture { setOpen(!isOpen, narrow: narrow) }
                    .gesture(
                        DragGesture(minimumDistance: 2, coordinateSpace: .global)
                            .onChanged { drag in
                                let start = dragStartWidth ?? (isOpen ? restWidth : 0)
                                if dragStartWidth == nil { dragStartWidth = start }
                                let next = max(0, start - drag.translation.width)
                                dragWidth = next
                                let armed = next < Self.closeBelow
                                if armed != armedToClose {
                                    armedToClose = armed
                                    NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                                }
                            }
                            .onEnded { drag in
                                let start = dragStartWidth ?? 0
                                let landed = max(0, start - drag.translation.width)
                                // A quick flick counts where it was heading, not where it stopped.
                                let heading = max(0, start - drag.predictedEndTranslation.width)
                                let keep = landed >= Self.closeBelow && heading >= Self.closeBelow * 0.6
                                withAnimation(drawerSpring) {
                                    if keep { storedWidth = Double(min(max(landed, Self.minDrawer), maxWidth)) }
                                    setOpen(keep, narrow: narrow, animated: false)
                                    dragWidth = nil
                                }
                                dragStartWidth = nil
                                armedToClose = false
                            }
                    )
                    .zIndex(2)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipped()
            .onChange(of: app.transcriptToggleRequests) { _, _ in setOpen(!isOpen, narrow: narrow) }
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

    private func setOpen(_ open: Bool, narrow: Bool, animated: Bool = true) {
        let apply = { if narrow { narrowOpen = open } else { showTranscript = open } }
        if animated { withAnimation(drawerSpring, apply) } else { apply() }
    }
}

// MARK: Drawer handle

/// The grip on the drawer's edge, halfway down. Shows a microphone; while this meeting is being
/// recorded or played it turns into a moving waveform, so you notice even with the drawer shut.
/// On hover it hints which way it goes.
private struct TranscriptHandle: View {
    let meetingID: UUID
    var open: Bool
    var dragging: Bool
    var armedToClose: Bool
    @EnvironmentObject private var recording: RecordingController
    @EnvironmentObject private var player: MeetingAudioPlayer
    @Environment(\.theme) private var theme
    @State private var hovering = false

    static let width: CGFloat = 24

    private var live: Bool { recording.isRecording && recording.meeting?.info.id == meetingID }
    private var active: Bool { live || player.isPlaying }
    private var expanded: Bool { hovering || dragging }

    private var symbol: String {
        if dragging { return armedToClose ? "xmark" : "arrow.left.and.right" }
        if hovering { return open ? "chevron.compact.right" : "chevron.compact.left" }
        return active ? "waveform" : "mic.fill"
    }

    private var tint: Color {
        if dragging && armedToClose { return theme.textMuted }
        if live { return theme.record }
        if active || expanded { return theme.color("accent-text-strong") }
        return theme.textMuted
    }

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(tint)
            .contentTransition(.symbolEffect(.replace.downUp))
            .symbolEffect(.variableColor.iterative.dimInactiveLayers, isActive: active && !expanded)
            .frame(width: Self.width, height: expanded ? 64 : 52)
            .background {
                Capsule(style: .continuous)
                    .fill(expanded ? theme.surfaceAccent : theme.surface)
                    .shadow(color: .black.opacity(expanded ? 0.16 : 0.09), radius: expanded ? 8 : 4, y: 2)
            }
            .overlay {
                Capsule(style: .continuous)
                    .strokeBorder(live ? theme.record.opacity(0.55) : (expanded ? theme.color("border-accent") : theme.borderStrong))
            }
            .overlay(alignment: .top) {
                // Recording into this note while the drawer is shut: a small breathing dot.
                if live && !open {
                    LiveDot(color: theme.record).offset(y: -3)
                }
            }
            .scaleEffect(dragging ? 1.06 : 1)
            .contentShape(Rectangle().inset(by: -6))
            .onHover { hovering = $0 }
            .pointerStyle(open ? PointerStyle.columnResize : PointerStyle.link)
            .animation(.spring(response: 0.3, dampingFraction: 0.7), value: expanded)
            .animation(.smooth(duration: 0.2), value: armedToClose)
            .help(open ? LocalizedStringKey("Transkript schließen – ziehen ändert die Breite (⌥⌘T)") : "Transkript öffnen – oder herausziehen (⌥⌘T)")
            .accessibilityElement()
            .accessibilityLabel(open ? Text("Transkript schließen") : Text("Transkript öffnen"))
            .accessibilityAddTraits(.isButton)
    }
}

private struct LiveDot: View {
    var color: Color
    @State private var on = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Circle().fill(color).frame(width: 7, height: 7)
            .background(Circle().fill(color.opacity(0.35)).frame(width: 13, height: 13).scaleEffect(on ? 1.25 : 0.7).opacity(on ? 0 : 1))
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeOut(duration: 1.2).repeatForever(autoreverses: false)) { on = true }
            }
    }
}

// MARK: Notes

private struct NotesPane: View {
    @ObservedObject var document: MeetingDocument
    @ObservedObject var editor: EditorController
    /// Narrow layout: smaller margins, icon-only quote button.
    var compact: Bool
    /// Not observed: the notes don't need to redraw while audio plays.
    @EnvironmentObject private var app: AppState
    private var player: MeetingAudioPlayer { app.player }
    @EnvironmentObject private var recording: RecordingController
    @Environment(\.theme) private var theme
    @State private var toolbarWidth: CGFloat = 0

    private var margin: CGFloat { compact ? 16 : 24 }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // In preview the toolbar folds away: nothing to format while reading.
            // Reading mode has nothing to format, so the toolbar goes.
            if !editor.preview {
                toolbar
                    .padding(.top, compact ? 8 : 10).padding(.bottom, 8)
                    .overlay(alignment: .bottom) {
                        // A hairline that fades out at both ends instead of a hard rule.
                        LinearGradient(colors: [theme.color("divider").opacity(0), theme.color("divider"), theme.color("divider"), theme.color("divider").opacity(0)],
                                       startPoint: .leading, endPoint: .trailing)
                            .frame(height: 1)
                            .padding(.horizontal, margin - 8)
                    }
            }

            MarkdownEditor(text: document.notes, theme: theme, controller: editor,
                           assetFolder: document.ref.url,
                           onChange: { document.notesChanged($0) },
                           onLink: openLink,
                           onRegenerate: { recording.regenerateSummary(for: document) },
                           onImage: { data, ext in document.saveImage(data, ext: ext) })
                .padding(.top, 6)
        }
        .clipped()
        .background(theme.surface)
    }

    /// Formatting tools in small groups, history on the far right.
    /// Scrolls sideways instead of squeezing when the pane is narrow.
    private var toolbar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 2) {
                ToolButton(symbol: "textformat.size", help: "Überschrift") { editor.linePrefix("## ") }
                ToolButton(symbol: "bold", help: "Fett (⌘B)") { editor.wrap("**", "**") }
                ToolButton(symbol: "italic", help: "Kursiv (⌘I)") { editor.wrap("*", "*") }
                ToolSeparator()
                ToolButton(symbol: "checklist", help: "Checkliste") { editor.linePrefix("- [ ] ") }
                ToolButton(symbol: "list.bullet", help: "Liste") { editor.linePrefix("- ") }
                ToolButton(symbol: "tablecells", help: "Tabelle") { editor.insert(String(localized: "\n| Spalte | Spalte |\n| --- | --- |\n|  |  |\n")) }
                ToolSeparator()
                ToolButton(symbol: "chevron.left.forwardslash.chevron.right", help: "Code") { editor.wrap("`", "`") }
                ToolButton(symbol: "link", help: "Link") { editor.wrap("[", "](https://)") }
                ToolButton(symbol: "photo", help: "Bild einfügen (auch per ⌘V oder Drag & Drop)") { pickImages() }
                if !document.segments.isEmpty {
                    ToolSeparator()
                    ToolButton(symbol: "text.quote", label: compact ? nil : "Zitat", accent: true,
                               help: "Fügt den gerade gespielten (oder letzten) Transkript-Abschnitt als Zitat ein") { insertQuote() }
                }
                Spacer(minLength: 12)
                ToolButton(symbol: "arrow.uturn.backward", help: "Rückgängig (⌘Z)") { editor.undo() }
                ToolButton(symbol: "arrow.uturn.forward", help: "Wiederholen (⇧⌘Z)") { editor.redo() }
            }
            .padding(.horizontal, margin - 6)
            .frame(minWidth: toolbarWidth, alignment: .leading)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { toolbarWidth = $0 }
    }

    private func pickImages() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = true
        panel.prompt = String(localized: "Einfügen")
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
        editor.insert("\n> „\(segment.text)“\n> [\(document.displayName(for: segment)) · \(segment.start.timestamp) ▸ \(String(localized: "anhören"))](fennec://seek?t=\(Int(segment.start)))\n")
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

/// A quiet toolbar button: icon (and an optional word), soft background on hover.
private struct ToolButton: View {
    let symbol: String
    var label: LocalizedStringKey? = nil
    var accent = false
    let help: LocalizedStringKey
    let action: () -> Void
    @Environment(\.theme) private var theme
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: symbol).font(.system(size: 12.5, weight: .medium))
                if let label { Text(label).font(.inter(12, .medium)).lineLimit(1).fixedSize() }
            }
            .foregroundStyle(accent ? theme.color("accent-text-strong") : (hovering ? theme.text : theme.textSecondary))
            .padding(.horizontal, label == nil ? 0 : 9)
            .frame(minWidth: 30, minHeight: 30)
            .background(background, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(ToolPressStyle())
        .onHover { hovering = $0 }
        .animation(.smooth(duration: 0.15), value: hovering)
        .help(help)
    }

    private var background: Color {
        if accent { return hovering ? theme.surfaceAccent : theme.surfaceAccent.opacity(0.6) }
        return hovering ? theme.bgSubtle : .clear
    }
}

private struct ToolSeparator: View {
    @Environment(\.theme) private var theme
    var body: some View {
        Capsule().fill(theme.border).frame(width: 1, height: 16).padding(.horizontal, 5)
    }
}

private struct ToolPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.92 : 1)
            .animation(.snappy(duration: 0.12), value: configuration.isPressed)
    }
}


// MARK: Transcript

private struct TranscriptPane: View {
    @ObservedObject var document: MeetingDocument
    var compact: Bool
    @EnvironmentObject private var recording: RecordingController
    @EnvironmentObject private var player: MeetingAudioPlayer
    @EnvironmentObject private var assistant: AssistantStore
    @Environment(\.theme) private var theme
    /// The drawer shows the questions chat instead of the transcript.
    @AppStorage("drawerAsks") private var asking = false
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
            HStack(spacing: 16) {
                Button { asking = false } label: {
                    HStack(spacing: 8) {
                        (isLive ? Text("Live-Transkript") : Text("Transkript")).lineLimit(1)
                        if isLive { Circle().fill(theme.record).frame(width: 8, height: 8) }
                    }
                }
                .buttonStyle(DrawerTabStyle(selected: !asking))
                Button { asking = true } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "sparkles").font(.system(size: 13, weight: .semibold))
                        Text("Fragen").lineLimit(1)
                    }
                }
                .buttonStyle(DrawerTabStyle(selected: asking))
                .help("Fragen zu diesem Meeting stellen")
                Spacer()
                if asking { ChatResetButton(chat: assistant.chat(for: document.info.id)) }
            }
            .frame(minHeight: 26)

            if asking {
                AssistantPane(document: document, chat: assistant.chat(for: document.info.id))
            } else if isLive {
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
        // Extra room on the left for the drawer handle that sits on this edge.
        .padding(.leading, compact ? 22 : 28).padding(.trailing, compact ? 16 : 22)
        .padding(.vertical, compact ? 12 : 18)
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
        return document.info.source == "manual" ? String(localized: "Diese Notiz hat kein Transkript.") : String(localized: "Noch kein Transkript.")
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

/// "Transkript | Fragen" at the top of the drawer: the chosen one in full color, the other muted.
private struct DrawerTabStyle: ButtonStyle {
    var selected: Bool

    func makeBody(configuration: Configuration) -> some View {
        DrawerTabLabel(label: configuration.label, pressed: configuration.isPressed, selected: selected)
    }
}

private struct DrawerTabLabel<Content: View>: View {
    let label: Content
    let pressed: Bool
    let selected: Bool
    @Environment(\.theme) private var theme
    @State private var hovering = false

    var body: some View {
        label
            .font(.display(16))
            .foregroundStyle(selected ? theme.text : (hovering ? theme.textSecondary : theme.textMuted))
            .opacity(pressed ? 0.7 : 1)
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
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
                        .help(playing ? LocalizedStringKey("Pause") : "Ab \(segment.start.timestamp) abspielen")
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
        .draggable("> „\(segment.text)“\n> [\(name) · \(segment.start.timestamp) ▸ \(String(localized: "anhören"))](fennec://seek?t=\(Int(segment.start)))\n")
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
                (document.info.audioDeleted ? Text("Audio wurde gemäß Einstellung gelöscht.") : Text("Kein Audio auf diesem Gerät."))
                    .font(.inter(12)).foregroundStyle(theme.textMuted)
                Spacer()
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(theme.border))
    }

    private var retentionHint: String {
        if document.info.keepAudio { return String(localized: "Audio wird behalten") }
        guard let days = library.retention.days, days > 0 else { return String(localized: "Audio wird behalten") }
        let remaining = days - (Calendar.current.dateComponents([.day], from: document.info.createdAt, to: Date()).day ?? 0)
        return String(localized: "Audio wird in \(max(remaining, 0)) Tagen gelöscht")
    }

    /// Compact form for narrow panes, e.g. "7 T." or "∞".
    private var retentionShort: String {
        if document.info.keepAudio { return String(localized: "Behalten") }
        guard let days = library.retention.days, days > 0 else { return String(localized: "Behalten") }
        let remaining = days - (Calendar.current.dateComponents([.day], from: document.info.createdAt, to: Date()).day ?? 0)
        return String(localized: "\(max(remaining, 0)) T.")
    }

    private var retentionIcon: String {
        retentionShort == String(localized: "Behalten") ? "lock" : "clock.arrow.circlepath"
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
