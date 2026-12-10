import SwiftUI

/// The questions about one meeting, in the window that the AI button in the notes' bottom right
/// corner opens: ask about this meeting or its folder. Everything about the question (where to
/// search, which model) sits in the input field's bottom row, so the window shows little more
/// than the conversation. Questions about all meetings have a tab of their own (⌘K); the scope
/// menu leads there.
struct AssistantPane: View {
    @ObservedObject var document: MeetingDocument
    @ObservedObject var chat: AssistantChat
    /// Put the cursor into the input field when the pane appears.
    var autofocus = false
    @EnvironmentObject private var assistant: AssistantStore
    @EnvironmentObject private var app: AppState
    @Environment(\.theme) private var theme
    @State private var askingConsent: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if chat.entries.isEmpty {
                emptyState
            } else {
                ChatMessages(chat: chat, currentMeetingID: document.info.id)
            }
            ChatComposer(chat: chat, placeholder: placeholder, autofocus: autofocus, send: send) {
                ComposerChip(symbol: scopeSymbol, label: scopeLabel, help: Text("Worin gesucht wird")) {
                    Picker("Suchen in", selection: $chat.scope) {
                        Label("Dieses Meeting", systemImage: "doc.text").tag(AssistantScope.meeting)
                        Label("Ordner „\(folderName)“", systemImage: "folder").tag(AssistantScope.folder)
                        Label("Alle Meetings", systemImage: "tray.full").tag(AssistantScope.library)
                    }
                    .pickerStyle(.inline)
                    Divider()
                    Button("Im Tab „Fragen“ öffnen (⌘K)") { app.openAsk() }
                }
            }
        }
        .environment(\.openURL, OpenURLAction { url in
            AssistantLinks.follow(url, app: app, currentMeetingID: document.info.id)
            return .handled
        })
        .claudeConsentAlert($askingConsent) { chat.ask($0, app: app) }
    }

    private var placeholder: LocalizedStringKey {
        chat.scope == .meeting ? "Frag etwas zu diesem Meeting …" : "Frag etwas zu deinen Meetings …"
    }

    private var folderName: String {
        let url = document.ref.folderURL.standardizedFileURL
        return url == app.library.root.standardizedFileURL ? String(localized: "Notizen") : url.lastPathComponent
    }

    private var scopeSymbol: String {
        switch chat.scope {
        case .meeting: "doc.text"
        case .folder: "folder"
        case .library: "tray.full"
        }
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
        VStack(alignment: .leading, spacing: 12) {
            Spacer(minLength: 0)
            Image(systemName: "sparkles").font(.system(size: 20)).foregroundStyle(theme.accentText)
            (chat.scope == .meeting ? Text("Frag etwas zu diesem Meeting.") : Text("Frag etwas zu deinen Meetings."))
                .font(.display(15)).foregroundStyle(theme.text)
            VStack(alignment: .leading, spacing: 6) {
                ForEach(suggestions, id: \.self) { suggestion in
                    SuggestionButton(text: suggestion) { send(suggestion) }
                }
            }
            if !assistant.provider.isLocal {
                Label("Frage und passende Ausschnitte gehen an Anthropic (USA).", systemImage: "exclamationmark.icloud")
                    .font(.inter(11.5))
                    .foregroundStyle(theme.textMuted)
            }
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

    private func send(_ text: String) {
        let question = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty, !chat.isResponding else { return }
        if assistant.needsClaudeConsent { askingConsent = question } else { chat.ask(question, app: app) }
    }
}
