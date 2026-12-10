import AppKit
import SwiftUI

// The pieces both question chats share: the one in the transcript drawer (about one meeting)
// and the "Fragen" tab (about a folder or all meetings).

// MARK: Sending

extension AssistantStore {
    /// Claude is set up but the user hasn't yet agreed that questions and excerpts go to Anthropic.
    var needsClaudeConsent: Bool { provider == .claude && !claudeConsent && hasClaudeKey }
}

extension View {
    /// Asks once before the first question goes to Claude; `send` gets the question on "Senden".
    func claudeConsentAlert(_ question: Binding<String?>, send: @escaping (String) -> Void) -> some View {
        modifier(ClaudeConsentAlert(question: question, send: send))
    }
}

private struct ClaudeConsentAlert: ViewModifier {
    @Binding var question: String?
    let send: (String) -> Void
    @EnvironmentObject private var assistant: AssistantStore

    func body(content: Content) -> some View {
        content.alert("Frage an Claude senden?", isPresented: Binding(get: { question != nil }, set: { _ in })) {
            Button("Senden") {
                let asked = question
                question = nil
                assistant.claudeConsent = true
                if let asked { send(asked) }
            }
            Button("Abbrechen", role: .cancel) { question = nil }
        } message: {
            Text(AssistantStore.claudeTransferNotice)
        }
    }
}

// MARK: Composer

/// The input field with everything about the question below it: where to search (a chip on the
/// left), which model answers, and the send button. Keeps the area above it free for the answers.
struct ChatComposer<Scope: View>: View {
    @ObservedObject var chat: AssistantChat
    var placeholder: LocalizedStringKey
    /// The bigger version in the "Fragen" tab.
    var large = false
    /// Bump to put the cursor into the field.
    var focusRequests = 0
    /// Puts the cursor into the field when it appears.
    var autofocus = false
    var send: (String) -> Void
    @ViewBuilder var scope: () -> Scope
    @Environment(\.theme) private var theme
    @State private var input = ""
    @FocusState private var focused: Bool

    private var canSend: Bool { !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: large ? 10 : 6) {
            TextField(placeholder, text: $input, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.inter(large ? 14.5 : 13))
                .lineLimit(1...(large ? 8 : 5))
                .focused($focused)
                .onSubmit(submit)
                .padding(.horizontal, 2).padding(.top, 2)
            HStack(spacing: 2) {
                scope()
                ModelChip(showsName: large)
                Spacer(minLength: 6)
                Button {
                    if chat.isResponding { chat.stop() } else { submit() }
                } label: {
                    Image(systemName: chat.isResponding ? "stop.fill" : "arrow.up")
                        .font(.system(size: large ? 12.5 : 11, weight: .bold))
                        .foregroundStyle(chat.isResponding || canSend ? theme.onAccent : theme.textMuted)
                        .frame(width: large ? 28 : 24, height: large ? 28 : 24)
                        .background(chat.isResponding || canSend ? theme.accent : theme.bgSubtle, in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .disabled(!chat.isResponding && !canSend)
                .help(chat.isResponding ? Text("Anhalten") : Text("Senden (↩)"))
                .animation(.smooth(duration: 0.15), value: canSend)
            }
        }
        .padding(.leading, large ? 14 : 10).padding(.trailing, large ? 10 : 8)
        .padding(.top, large ? 12 : 9).padding(.bottom, large ? 10 : 7)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: large ? 16 : 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: large ? 16 : 12, style: .continuous)
            .strokeBorder(focused ? theme.accent.opacity(0.6) : theme.border))
        .shadow(color: .black.opacity(large ? 0.06 : 0), radius: 10, y: 4)
        .onChange(of: focusRequests) { _, _ in focused = true }
        .onAppear {
            // A beat later, so it also works while the view is still sliding in.
            if large || autofocus { DispatchQueue.main.async { focused = true } }
        }
    }

    private func submit() {
        let question = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty, !chat.isResponding else { return }
        input = ""
        send(question)
    }
}

/// A small, quiet menu button in the composer's bottom row: icon, label and a little chevron.
struct ComposerChip<Content: View>: View {
    let symbol: String
    var label: String?
    let help: Text
    @ViewBuilder var content: () -> Content
    @Environment(\.theme) private var theme
    @State private var hovering = false

    var body: some View {
        Menu(content: content) {
            HStack(spacing: 5) {
                Image(systemName: symbol).font(.system(size: 11, weight: .medium))
                if let label {
                    Text(label).font(.inter(11.5, .medium)).lineLimit(1).truncationMode(.middle)
                        .frame(maxWidth: 200)
                }
                Image(systemName: "chevron.down").font(.system(size: 7.5, weight: .bold)).opacity(0.7)
            }
            .foregroundStyle(hovering ? theme.text : theme.textSecondary)
            .padding(.horizontal, 8).frame(height: 24)
            .background(hovering ? theme.bgSubtle : .clear, in: Capsule())
            .contentShape(Capsule())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .onHover { hovering = $0 }
        .help(help)
    }
}

/// Which model answers. In the drawer only its icon; the name is in the tooltip and the menu.
private struct ModelChip: View {
    var showsName: Bool
    @EnvironmentObject private var assistant: AssistantStore
    @EnvironmentObject private var app: AppState

    var body: some View {
        ComposerChip(symbol: assistant.provider.symbol,
                     label: showsName ? assistant.modelDescription : nil,
                     help: Text("Antwortet: \(assistant.modelDescription). \(privacy)")) {
            Picker("Modell", selection: $assistant.provider) {
                ForEach(AssistantProvider.allCases) { provider in
                    Label(provider.label, systemImage: provider.symbol).tag(provider)
                }
            }
            .pickerStyle(.inline)
            Divider()
            Button("Assistent einrichten …") { app.openSettings(.assistant) }
        }
    }

    private var privacy: String {
        assistant.provider.isLocal ? String(localized: "Läuft auf deinem Mac. Nichts verlässt das Gerät.")
                                   : String(localized: "Frage und passende Ausschnitte gehen an Anthropic (USA).")
    }
}

/// Starts over: clears the conversation (and stops an answer that is still coming).
struct ChatResetButton: View {
    @ObservedObject var chat: AssistantChat
    @Environment(\.theme) private var theme
    @State private var hovering = false

    var body: some View {
        if !chat.entries.isEmpty {
            Button { withAnimation(.smooth(duration: 0.2)) { chat.clear() } } label: {
                Image(systemName: "square.and.pencil")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(hovering ? theme.text : theme.textMuted)
                    .frame(width: 26, height: 26)
                    .background(hovering ? theme.bgSubtle : .clear, in: RoundedRectangle(cornerRadius: 7))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
            .help("Neue Unterhaltung")
            .transition(.opacity)
        }
    }
}

// MARK: Suggestions

/// A question to ask with one click, in the empty chat.
struct SuggestionButton: View {
    let text: String
    var symbol: String?
    let action: () -> Void
    @Environment(\.theme) private var theme
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                if let symbol {
                    Image(systemName: symbol).font(.system(size: 11.5)).foregroundStyle(theme.accentText)
                }
                Text(text)
                    .font(.inter(12.5))
                    .multilineTextAlignment(.leading)
                    .foregroundStyle(hovering ? theme.text : theme.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 11).padding(.vertical, 8)
            .background(hovering ? theme.surfaceAccent : theme.bgSubtle, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

// MARK: Messages

/// The conversation, scrolled to the newest answer while it comes in.
struct ChatMessages: View {
    @ObservedObject var chat: AssistantChat
    /// The meeting shown next to the chat: `[12:34]` plays it.
    var currentMeetingID: UUID?
    /// In the wide tab the text sits in a readable column; the scroll bar stays at the edge.
    var maxContentWidth: CGFloat?
    var spacing: CGFloat = 14

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: spacing) {
                    ForEach(chat.entries) { entry in
                        ChatEntryView(entry: entry, currentMeetingID: currentMeetingID).id(entry.id)
                    }
                }
                .padding(.vertical, 4)
                .frame(maxWidth: maxContentWidth ?? .infinity)
                .frame(maxWidth: .infinity)
            }
            .scrollIndicators(.automatic)
            .onChange(of: chat.entries.last?.text) { _, _ in
                if let last = chat.entries.last?.id { proxy.scrollTo(last, anchor: .bottom) }
            }
            .onChange(of: chat.entries.count) { _, _ in
                if let last = chat.entries.last?.id {
                    withAnimation(.smooth(duration: 0.25)) { proxy.scrollTo(last, anchor: .bottom) }
                }
            }
            .onAppear {
                if let last = chat.entries.last?.id { proxy.scrollTo(last, anchor: .bottom) }
            }
        }
    }
}

private struct ChatEntryView: View {
    let entry: AssistantChat.Entry
    var currentMeetingID: UUID?
    @EnvironmentObject private var app: AppState
    @Environment(\.theme) private var theme
    @Environment(\.openURL) private var openURL
    @State private var hovering = false

    var body: some View {
        switch entry.role {
        case .question:
            HStack {
                Spacer(minLength: 40)
                Text(entry.text)
                    .font(.inter(13))
                    .textSelection(.enabled)
                    .foregroundStyle(theme.text)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(theme.surfaceAccent, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
        case .answer:
            answer
        }
    }

    private var answer: some View {
        let visible = AssistantChat.visibleText(entry.text)
        let sources = entry.isPending ? [] : Self.citedMeetings(in: visible, entry: entry)
            .filter { $0.id != currentMeetingID }
        return VStack(alignment: .leading, spacing: 8) {
            if entry.isPending && visible.isEmpty && entry.error == nil {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    (entry.text.contains("<think>") ? Text("Denkt nach …")
                        : entry.scope == .meeting ? Text("Liest das Meeting …") : Text("Durchsucht die Meetings …"))
                        .font(.inter(12.5)).foregroundStyle(theme.textMuted)
                }
                .padding(.vertical, 2)
            }
            if !visible.isEmpty {
                Text(Self.render(visible, entry: entry, currentMeetingID: currentMeetingID))
                    .font(.inter(13))
                    .lineSpacing(3)
                    .textSelection(.enabled)
                    .foregroundStyle(theme.text)
                    .tint(theme.accentText)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let error = entry.error {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.inter(12.5))
                    .foregroundStyle(theme.record)
                    .textSelection(.enabled)
            }
            if !sources.isEmpty {
                FlowLayout(spacing: 6, lineSpacing: 6) {
                    ForEach(sources, id: \.self) { meeting in
                        SourceChip(id: meeting.id, title: meeting.title) {
                            if let url = URL(string: "fennec://open?id=\(meeting.id.uuidString)") { openURL(url) }
                        }
                    }
                }
            }
            if !entry.isPending, !visible.isEmpty || entry.caption != nil {
                // Secondary facts only while the pointer is on the answer, so the chat stays calm.
                HStack(spacing: 8) {
                    if let caption = entry.caption {
                        Text(caption).font(.inter(11)).foregroundStyle(theme.textMuted).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    if !visible.isEmpty {
                        Button {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(visible, forType: .string)
                        } label: { Image(systemName: "doc.on.doc").font(.system(size: 11)) }
                            .buttonStyle(.borderless)
                            .foregroundStyle(theme.textMuted)
                            .help("Antwort kopieren")
                    }
                }
                .opacity(hovering ? 1 : 0)
                .animation(.smooth(duration: 0.15), value: hovering)
            }
        }
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
    }

    struct Source: Hashable {
        let id: UUID
        let title: String
    }

    /// The meetings an answer cites as `[M2 12:34]`, in the order they first appear.
    static func citedMeetings(in text: String, entry: AssistantChat.Entry) -> [Source] {
        guard let regex = try? NSRegularExpression(pattern: #"\[M(\d+)\b"#) else { return [] }
        let ns = text as NSString
        var seen = Set<Int>()
        var result: [Source] = []
        for match in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            guard let number = Int(ns.substring(with: match.range(at: 1))), entry.meetings.indices.contains(number - 1),
                  seen.insert(number).inserted else { continue }
            let meeting = entry.meetings[number - 1]
            result.append(Source(id: meeting.id, title: meeting.title))
        }
        return result
    }

    /// Markdown (bold, lists as plain lines, links) with timestamps turned into links:
    /// `[12:34]` plays the meeting next to the chat, `[M2 12:34]` opens meeting 2 and shows its title.
    static func render(_ text: String, entry: AssistantChat.Entry, currentMeetingID: UUID?) -> AttributedString {
        let pattern = #"\[(?:M(\d+)[ ,·]*)?(\d{1,2}:\d{2}(?::\d{2})?)\](?!\()"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return AttributedString(text) }
        let ns = text as NSString
        var markdown = ""
        var last = 0
        func link(to meeting: (id: UUID, title: String), stamp: String, seconds: Int, showTitle: Bool) -> String {
            let title = meeting.title.replacingOccurrences(of: "]", with: ")").replacingOccurrences(of: "[", with: "(")
            return "[\(showTitle ? "\(title) · \(stamp)" : stamp)](fennec://open?id=\(meeting.id.uuidString)&t=\(seconds))"
        }
        for match in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            markdown += ns.substring(with: NSRange(location: last, length: match.range.location - last))
            last = match.range.location + match.range.length
            let stamp = ns.substring(with: match.range(at: 2))
            let seconds = stamp.split(separator: ":").reduce(0) { $0 * 60 + (Int($1) ?? 0) }
            if match.range(at: 1).location != NSNotFound,
               let number = Int(ns.substring(with: match.range(at: 1))), entry.meetings.indices.contains(number - 1) {
                markdown += link(to: entry.meetings[number - 1], stamp: stamp, seconds: seconds, showTitle: true)
            } else if currentMeetingID != nil {
                markdown += "[\(stamp)](fennec://seek?t=\(seconds))"
            } else if entry.meetings.count == 1 {
                // Only one meeting was read, so a plain timestamp can only mean that one.
                markdown += link(to: entry.meetings[0], stamp: stamp, seconds: seconds, showTitle: false)
            } else {
                markdown += ns.substring(with: match.range)
            }
        }
        markdown += ns.substring(from: last)
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: markdown, options: options)) ?? AttributedString(text)
    }
}

/// A meeting an answer relies on: its title and date. A click opens it.
private struct SourceChip: View {
    let id: UUID
    let title: String
    let action: () -> Void
    @EnvironmentObject private var app: AppState
    @Environment(\.theme) private var theme
    @State private var hovering = false

    var body: some View {
        let ref = app.ref(for: id)
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: ref?.info.source == "manual" ? "doc.text" : "waveform")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(theme.accentText)
                Text(ref?.info.title ?? title)
                    .font(.inter(11.5, .medium))
                    .foregroundStyle(hovering ? theme.text : theme.textSecondary)
                    .lineLimit(1)
                if let date = ref?.info.createdAt {
                    Text(date.formatted(.dateTime.day().month(.abbreviated)))
                        .font(.inter(11))
                        .foregroundStyle(theme.textMuted)
                        .lineLimit(1)
                        .fixedSize()
                }
            }
            .padding(.horizontal, 8).frame(height: 24)
            .frame(maxWidth: 260, alignment: .leading)
            .background(hovering ? theme.surfaceAccent : theme.bgSubtle, in: Capsule())
            .overlay(Capsule().strokeBorder(theme.border))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(Text("„\(ref?.info.title ?? title)“ öffnen"))
        .disabled(ref == nil)
    }
}

// MARK: Links

enum AssistantLinks {
    /// `fennec://seek?t=…` plays the meeting next to the chat from there; `fennec://open?id=…&t=…`
    /// opens a meeting (in a new tab) and plays from `t` if given.
    @MainActor
    static func follow(_ url: URL, app: AppState, currentMeetingID: UUID?) {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let seconds = items.first { $0.name == "t" }?.value.flatMap(Double.init)
        switch (url.scheme ?? "", url.host() ?? "") {
        case ("fennec", "seek"):
            if let seconds, currentMeetingID != nil { play(at: seconds, app: app) }
        case ("fennec", "open"):
            guard let id = items.first(where: { $0.name == "id" })?.value.flatMap(UUID.init(uuidString:)),
                  let ref = app.ref(for: id) else { return }
            if id == currentMeetingID {
                if let seconds { play(at: seconds, app: app) }
                return
            }
            app.open(ref, newTab: true)
            if let seconds {
                // The player loads the other meeting's audio when it opens.
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(400))
                    play(at: seconds, app: app)
                }
            }
        case ("http", _), ("https", _), ("mailto", _):
            NSWorkspace.shared.open(url)
        default:
            break
        }
    }

    @MainActor
    private static func play(at seconds: Double, app: AppState) {
        app.player.seek(to: seconds)
        if app.player.hasAudio { app.player.play() }
    }
}
