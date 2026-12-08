import AppKit
import SwiftUI

/// "Fragen" in the transcript drawer: ask about this meeting, its folder or the whole library.
/// Timestamps in answers are links that play that moment.
struct AssistantPane: View {
    @ObservedObject var document: MeetingDocument
    @ObservedObject var chat: AssistantChat
    var compact: Bool
    @EnvironmentObject private var assistant: AssistantStore
    @EnvironmentObject private var app: AppState
    @Environment(\.theme) private var theme
    @State private var input = ""
    @State private var askingConsent: String?
    @FocusState private var inputFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            controls

            if chat.entries.isEmpty {
                emptyState
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 12) {
                            ForEach(chat.entries) { entry in
                                EntryView(entry: entry).id(entry.id)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    .onChange(of: chat.entries.last?.text) { _, _ in
                        if let last = chat.entries.last?.id { proxy.scrollTo(last, anchor: .bottom) }
                    }
                    .onChange(of: chat.entries.count) { _, _ in
                        if let last = chat.entries.last?.id {
                            withAnimation(.smooth(duration: 0.25)) { proxy.scrollTo(last, anchor: .bottom) }
                        }
                    }
                }
            }

            inputBar
        }
        .environment(\.openURL, OpenURLAction { url in
            follow(url)
            return .handled
        })
        .alert("Frage an Claude senden?", isPresented: Binding(get: { askingConsent != nil }, set: { _ in })) {
            Button("Senden") {
                let question = askingConsent
                askingConsent = nil
                assistant.claudeConsent = true
                if let question { send(question) }
            }
            Button("Abbrechen", role: .cancel) { askingConsent = nil }
        } message: {
            Text(AssistantStore.claudeTransferNotice)
        }
    }

    // MARK: Scope and model

    private var controls: some View {
        HStack(spacing: 8) {
            Menu {
                Picker("Suchen in", selection: $chat.scope) {
                    Text("Dieses Meeting").tag(AssistantScope.meeting)
                    Text("Ordner „\(folderName)“").tag(AssistantScope.folder)
                    Text("Alle Meetings").tag(AssistantScope.library)
                }
                .pickerStyle(.inline)
            } label: {
                Label(scopeLabel, systemImage: chat.scope == .meeting ? "doc.text" : "folder")
                    .font(.inter(12, .medium))
            }
            .menuStyle(.button)
            .buttonStyle(.borderless)
            .fixedSize()
            .help("Worin gesucht wird")

            Spacer(minLength: 4)

            Menu {
                Picker("Modell", selection: $assistant.provider) {
                    ForEach(AssistantProvider.allCases) { provider in
                        Label(provider.label, systemImage: provider.symbol).tag(provider)
                    }
                }
                .pickerStyle(.inline)
                Divider()
                Button("Assistent einrichten …") { app.openSettings(.assistant) }
            } label: {
                Label(compact ? "" : assistant.modelDescription, systemImage: assistant.provider.symbol)
                    .font(.inter(12))
                    .lineLimit(1)
            }
            .menuStyle(.button)
            .buttonStyle(.borderless)
            .fixedSize()
            .foregroundStyle(theme.textMuted)
            .help("Welches Modell antwortet")

            if !chat.entries.isEmpty {
                Button { chat.clear() } label: { Image(systemName: "trash") }
                    .buttonStyle(.borderless)
                    .foregroundStyle(theme.textMuted)
                    .help("Unterhaltung leeren")
            }
        }
    }

    private var folderName: String {
        let url = document.ref.folderURL.standardizedFileURL
        return url == app.library.root.standardizedFileURL ? String(localized: "Notizen") : url.lastPathComponent
    }

    private var scopeLabel: String {
        switch chat.scope {
        case .meeting: String(localized: "Dieses Meeting")
        case .folder: folderName
        case .library: String(localized: "Alle Meetings")
        }
    }

    // MARK: Empty state

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 14) {
            Spacer(minLength: 0)
            Image(systemName: "sparkles").font(.system(size: 22)).foregroundStyle(theme.accentText)
            (chat.scope == .meeting ? Text("Frag etwas zu diesem Meeting.") : Text("Frag etwas zu deinen Meetings."))
                .font(.display(15)).foregroundStyle(theme.text)
            VStack(alignment: .leading, spacing: 6) {
                ForEach(suggestions, id: \.self) { suggestion in
                    Button { send(suggestion) } label: {
                        Text(suggestion)
                            .font(.inter(12.5))
                            .multilineTextAlignment(.leading)
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .foregroundStyle(theme.textSecondary)
                            .background(theme.bgSubtle, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
            Label(assistant.provider.isLocal ? String(localized: "Läuft auf deinem Mac. Nichts verlässt das Gerät.")
                                             : String(localized: "Frage und passende Ausschnitte gehen an Anthropic (USA)."),
                  systemImage: assistant.provider.isLocal ? "lock" : "exclamationmark.icloud")
                .font(.inter(11.5))
                .foregroundStyle(theme.textMuted)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var suggestions: [String] {
        switch chat.scope {
        case .meeting:
            [String(localized: "Was wurde entschieden?"),
             String(localized: "Welche Aufgaben gibt es, und wer übernimmt sie?"),
             String(localized: "Welche Fragen sind offen geblieben?")]
        case .folder, .library:
            [String(localized: "Worüber haben wir zuletzt gesprochen?"),
             String(localized: "Welche Aufgaben sind noch offen?"),
             String(localized: "Was wurde bisher entschieden?")]
        }
    }

    // MARK: Input

    private var inputBar: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField("Frage stellen …", text: $input, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.inter(13))
                .lineLimit(1...5)
                .focused($inputFocused)
                .onSubmit { send(input) }
                .padding(.vertical, 2)
            Button {
                if chat.isResponding { chat.stop() } else { send(input) }
            } label: {
                Image(systemName: chat.isResponding ? "stop.circle.fill" : "arrow.up.circle.fill")
                    .font(.system(size: 20))
                    .foregroundStyle(chat.isResponding || !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? theme.accentText : theme.textMuted)
            }
            .buttonStyle(.plain)
            .help(chat.isResponding ? Text("Anhalten") : Text("Senden (↩)"))
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(inputFocused ? theme.accent.opacity(0.6) : theme.border))
    }

    private func send(_ text: String) {
        let question = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty, !chat.isResponding else { return }
        if assistant.provider == .claude, !assistant.claudeConsent, assistant.hasClaudeKey {
            askingConsent = question
            return
        }
        input = ""
        chat.ask(question, app: app)
    }

    // MARK: Links

    /// `fennec://seek?t=…` plays this meeting from there; `fennec://open?id=…&t=…` opens another meeting first.
    private func follow(_ url: URL) {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let seconds = items.first { $0.name == "t" }?.value.flatMap(Double.init)
        switch (url.scheme ?? "", url.host() ?? "") {
        case ("fennec", "seek"):
            if let seconds { play(at: seconds) }
        case ("fennec", "open"):
            guard let id = items.first(where: { $0.name == "id" })?.value.flatMap(UUID.init(uuidString:)),
                  let ref = app.ref(for: id) else { return }
            if id == document.info.id {
                if let seconds { play(at: seconds) }
                return
            }
            app.open(ref, newTab: true)
            if let seconds {
                // The player loads the other meeting's audio when it opens.
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(400))
                    play(at: seconds)
                }
            }
        case ("http", _), ("https", _), ("mailto", _):
            NSWorkspace.shared.open(url)
        default:
            break
        }
    }

    private func play(at seconds: Double) {
        app.player.seek(to: seconds)
        if app.player.hasAudio { app.player.play() }
    }
}

// MARK: Entries

private struct EntryView: View {
    let entry: AssistantChat.Entry
    @Environment(\.theme) private var theme
    @State private var hovering = false

    var body: some View {
        switch entry.role {
        case .question:
            HStack {
                Spacer(minLength: 32)
                Text(entry.text)
                    .font(.inter(13))
                    .textSelection(.enabled)
                    .foregroundStyle(theme.text)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(theme.surfaceAccent, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        case .answer:
            VStack(alignment: .leading, spacing: 6) {
                let visible = AssistantChat.visibleText(entry.text)
                if entry.isPending && visible.isEmpty && entry.error == nil {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        (entry.text.contains("<think>") ? Text("Denkt nach …") : Text("Liest die Meetings …"))
                            .font(.inter(12.5)).foregroundStyle(theme.textMuted)
                    }
                }
                if !visible.isEmpty {
                    Text(Self.render(visible, entry: entry))
                        .font(.inter(13))
                        .lineSpacing(2)
                        .textSelection(.enabled)
                        .foregroundStyle(theme.text)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if let error = entry.error {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .font(.inter(12.5))
                        .foregroundStyle(theme.record)
                        .textSelection(.enabled)
                }
                HStack(spacing: 8) {
                    if let caption = entry.caption {
                        Text(caption).font(.inter(11)).foregroundStyle(theme.textMuted).lineLimit(1)
                    }
                    Spacer()
                    if !visible.isEmpty && !entry.isPending {
                        Button {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(visible, forType: .string)
                        } label: { Image(systemName: "doc.on.doc") }
                            .buttonStyle(.borderless)
                            .foregroundStyle(theme.textMuted)
                            .opacity(hovering ? 1 : 0)
                            .help("Antwort kopieren")
                    }
                }
            }
            .onHover { hovering = $0 }
        }
    }

    /// Markdown (bold, lists as plain lines, links) with timestamps turned into links:
    /// `[12:34]` plays this meeting, `[M2 12:34]` opens meeting 2 and shows its title.
    static func render(_ text: String, entry: AssistantChat.Entry) -> AttributedString {
        let pattern = #"\[(?:M(\d+)[ ,·]*)?(\d{1,2}:\d{2}(?::\d{2})?)\](?!\()"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return AttributedString(text) }
        let ns = text as NSString
        var markdown = ""
        var last = 0
        for match in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            markdown += ns.substring(with: NSRange(location: last, length: match.range.location - last))
            last = match.range.location + match.range.length
            let stamp = ns.substring(with: match.range(at: 2))
            let seconds = stamp.split(separator: ":").reduce(0) { $0 * 60 + (Int($1) ?? 0) }
            if match.range(at: 1).location != NSNotFound,
               let number = Int(ns.substring(with: match.range(at: 1))), entry.meetings.indices.contains(number - 1) {
                let meeting = entry.meetings[number - 1]
                let title = meeting.title.replacingOccurrences(of: "]", with: ")").replacingOccurrences(of: "[", with: "(")
                markdown += "[\(title) · \(stamp)](fennec://open?id=\(meeting.id.uuidString)&t=\(seconds))"
            } else {
                markdown += "[\(stamp)](fennec://seek?t=\(seconds))"
            }
        }
        markdown += ns.substring(from: last)
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: markdown, options: options)) ?? AttributedString(text)
    }
}
