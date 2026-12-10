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
        VStack(alignment: .leading, spacing: 12) {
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
        ScrollView {
            VStack(spacing: 16) {
                VStack(spacing: 8) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 20, weight: .medium))
                        .foregroundStyle(theme.accentText)
                        .padding(.bottom, 2)
                    (chat.scope == .meeting ? Text("Was möchtest du wissen?") : Text("Frag etwas zu deinen Meetings."))
                        .font(.display(17))
                        .foregroundStyle(theme.text)
                    Text(intro)
                        .font(.inter(12.5))
                        .foregroundStyle(theme.textMuted)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: 320)
                }
                VStack(spacing: 8) {
                    ForEach(suggestions, id: \.text) { suggestion in
                        SuggestionButton(text: suggestion.text, symbol: suggestion.symbol) { send(suggestion.text) }
                    }
                }
                if !assistant.provider.isLocal {
                    Label("Frage und passende Ausschnitte gehen an Anthropic (USA).", systemImage: "exclamationmark.icloud")
                        .font(.inter(11.5))
                        .foregroundStyle(theme.textMuted)
                }
            }
            .padding(.vertical, 16)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollIndicators(.never)
        .frame(maxHeight: .infinity)
    }

    private var intro: String {
        switch chat.scope {
        case .meeting:
            String(localized: "Ich lese Notizen, Zusammenfassung und Transkript von „\(document.info.title)“ und zeige dir, wo es gesagt wurde.")
        case .folder:
            String(localized: "Ich suche in allen Meetings im Ordner „\(folderName)“.")
        case .library:
            String(localized: "Ich suche in allen deinen Meetings.")
        }
    }

    private struct Suggestion {
        let text: String
        let symbol: String
    }

    private var suggestions: [Suggestion] {
        switch chat.scope {
        case .meeting:
            [Suggestion(text: String(localized: "Was wurde entschieden?"), symbol: "checkmark.seal"),
             Suggestion(text: String(localized: "Welche Aufgaben gibt es, und wer übernimmt sie?"), symbol: "checklist"),
             Suggestion(text: String(localized: "Welche Fragen sind offen geblieben?"), symbol: "questionmark.bubble"),
             Suggestion(text: String(localized: "Fass das Meeting in drei Sätzen zusammen."), symbol: "text.alignleft")]
        case .folder, .library:
            [Suggestion(text: String(localized: "Worüber haben wir zuletzt gesprochen?"), symbol: "clock.arrow.circlepath"),
             Suggestion(text: String(localized: "Welche Aufgaben sind noch offen?"), symbol: "checklist"),
             Suggestion(text: String(localized: "Was wurde bisher entschieden?"), symbol: "checkmark.seal")]
        }
    }

    private func send(_ text: String) {
        let question = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty, !chat.isResponding else { return }
        if assistant.needsClaudeConsent { askingConsent = question } else { chat.ask(question, app: app) }
    }
}
