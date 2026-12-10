import SwiftUI

/// The "Fragen" tab (⌘K): questions about all meetings or one folder, for when you don't remember
/// in which meeting something was said. Answers name the meetings they come from as chips;
/// a click opens the meeting, a timestamp plays that moment.
struct AskView: View {
    @ObservedObject var chat: AssistantChat
    @EnvironmentObject private var app: AppState
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var assistant: AssistantStore
    @Environment(\.theme) private var theme
    @State private var askingConsent: String?

    /// Width of the text column; wider lines get hard to read.
    private static let column: CGFloat = 700

    var body: some View {
        GeometryReader { proxy in
            let side = max(24, (proxy.size.width - Self.column) / 2)
            ZStack(alignment: .top) {
                VStack(spacing: 0) {
                    topBar
                        .padding(.horizontal, chat.entries.isEmpty ? 16 : side - 8).padding(.top, 10)
                    if chat.entries.isEmpty {
                        ScrollView {
                            welcome
                                .frame(maxWidth: Self.column)
                                .padding(.horizontal, 24)
                                .frame(maxWidth: .infinity, minHeight: max(0, proxy.size.height - 50))
                        }
                        .scrollBounceBehavior(.basedOnSize)
                    } else {
                        ChatMessages(chat: chat, maxContentWidth: Self.column, spacing: 22)
                            .padding(.horizontal, 24)
                        composer
                            .frame(maxWidth: Self.column)
                            .padding(.horizontal, 24).padding(.top, 8).padding(.bottom, 20)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(theme.bgApp)
        .environment(\.openURL, OpenURLAction { url in
            AssistantLinks.follow(url, app: app, currentMeetingID: nil)
            return .handled
        })
        .claudeConsentAlert($askingConsent) { chat.ask($0, app: app) }
        .animation(.smooth(duration: 0.25), value: chat.entries.isEmpty)
    }

    /// Where it searches on the left, history and new conversation on the right.
    private var topBar: some View {
        HStack(spacing: 8) {
            if !chat.entries.isEmpty {
                Image(systemName: "sparkles")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(theme.accentText)
                    .symbolEffect(.pulse, isActive: chat.isResponding)
                Text(scopeLabel)
                    .font(.inter(12.5, .medium))
                    .foregroundStyle(theme.textSecondary)
                    .lineLimit(1)
            }
            Spacer()
            ChatHistoryButton(chat: chat)
            ChatResetButton(chat: chat)
        }
        .frame(height: 32)
        .animation(.smooth(duration: 0.2), value: chat.history.isEmpty)
    }

    // MARK: Welcome

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 24) {
            VStack(alignment: .leading, spacing: 10) {
                Image(systemName: "sparkles")
                    .font(.system(size: 24, weight: .medium))
                    .foregroundStyle(theme.accentText)
                    .padding(.bottom, 4)
                Text("Frag deine Meetings").font(.display(26)).foregroundStyle(theme.text)
                Text(intro)
                    .font(.inter(14))
                    .foregroundStyle(theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            composer

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 260), spacing: 8)], alignment: .leading, spacing: 8) {
                ForEach(suggestions) { suggestion in
                    SuggestionButton(text: suggestion.text, symbol: suggestion.symbol) { send(suggestion.text) }
                }
            }

            Label(privacy, systemImage: assistant.provider.isLocal ? "lock" : "exclamationmark.icloud")
                .font(.inter(11.5))
                .foregroundStyle(theme.textMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 32)
    }

    private var intro: String {
        let count = meetingsInScope.count
        return String(localized: "Durchsucht Notizen, Zusammenfassungen und Transkripte von \(count) Meetings. Jede Antwort zeigt, aus welchem Meeting sie stammt.")
    }

    private var privacy: String {
        assistant.provider.isLocal ? String(localized: "Läuft auf deinem Mac. Nichts verlässt das Gerät.")
                                   : String(localized: "Frage und passende Ausschnitte gehen an Anthropic (USA).")
    }

    private struct Suggestion: Identifiable {
        let text: String
        let symbol: String
        var id: String { text }
    }

    private var suggestions: [Suggestion] {
        [Suggestion(text: String(localized: "In welchem Meeting ging es um das Budget?"), symbol: "magnifyingglass"),
         Suggestion(text: String(localized: "Worüber haben wir zuletzt gesprochen?"), symbol: "clock.arrow.circlepath"),
         Suggestion(text: String(localized: "Welche Aufgaben sind noch offen, und wer übernimmt sie?"), symbol: "checklist"),
         Suggestion(text: String(localized: "Was wurde in den letzten zwei Wochen entschieden?"), symbol: "checkmark.seal")]
    }

    // MARK: Composer and scope

    private var composer: some View {
        ChatComposer(chat: chat, placeholder: "Was wurde wann gesagt? Frag einfach …", large: true,
                     focusRequests: app.askFocusRequests, send: send) {
            ComposerChip(symbol: chat.scope == .folder ? "folder" : "tray.full", label: scopeLabel,
                         help: Text("Worin gesucht wird")) {
                Picker("Suchen in", selection: folderSelection) {
                    Label("Alle Meetings", systemImage: "tray.full").tag(URL?.none)
                    if !folders.isEmpty {
                        Section("Ordner") {
                            ForEach(folders) { folder in
                                Text(verbatim: "\(folder.name) (\(folder.count))").tag(URL?.some(folder.url))
                            }
                        }
                    }
                }
                .pickerStyle(.inline)
            }
        }
    }

    /// nil: all meetings; else the folder (with its subfolders).
    private var folderSelection: Binding<URL?> {
        Binding(
            get: { chat.scope == .folder ? chat.folder : nil },
            set: { url in
                chat.folder = url
                chat.scope = url == nil ? .library : .folder
            })
    }

    private struct FolderChoice: Identifiable {
        let url: URL
        let name: String
        let count: Int
        var id: URL { url }
    }

    /// Every folder, as "Kunden › Nordwerk", in tree order.
    private var folders: [FolderChoice] {
        func walk(_ nodes: [FolderNode]) -> [FolderChoice] {
            nodes.flatMap { node in
                [FolderChoice(url: node.url, name: library.relativePath(node.url).replacingOccurrences(of: "/", with: " › "),
                              count: node.totalCount)] + walk(node.children)
            }
        }
        return walk(library.tree)
    }

    private var scopeLabel: String {
        guard chat.scope == .folder, let folder = chat.folder else { return String(localized: "Alle Meetings") }
        return library.relativePath(folder).replacingOccurrences(of: "/", with: " › ")
    }

    private var meetingsInScope: [MeetingRef] {
        chat.scope == .folder ? library.meetings(in: chat.folder, recursive: true) : library.meetings
    }

    private func send(_ text: String) {
        let question = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty, !chat.isResponding else { return }
        if assistant.needsClaudeConsent { askingConsent = question } else { chat.ask(question, app: app) }
    }
}
