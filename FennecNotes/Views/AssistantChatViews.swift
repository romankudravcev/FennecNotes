import AppKit
import SwiftUI

// The pieces both question chats share: the window behind a note's AI button (about one
// meeting) and the "Fragen" tab (about a folder or all meetings).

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

// MARK: The AI's look

extension Theme {
    /// The assistant's colors: the accent drifting towards two speaker colors, so it reads as
    /// "the AI" in every theme without leaving the theme's palette.
    var aiColors: [Color] {
        let accent = hex["accent"] ?? "#c6f432"
        return [Color(hex: accent),
                Color(hex: mix(accent, hex["speaker-4"] ?? accent, 0.75)),
                Color(hex: mix(accent, hex["speaker-me"] ?? accent, 0.7)),
                Color(hex: accent)]
    }

    /// The same as a gradient along a line, for buttons and borders.
    var aiGradient: LinearGradient {
        LinearGradient(colors: Array(aiColors.dropLast()), startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

/// The assistant's mark: a glossy ball in the AI colors with sparkles. While `active` the colors
/// turn and it breathes, so you see it is working.
struct AIOrb: View {
    var size: CGFloat = 28
    var active = false
    var symbol = "sparkles"
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(paused: !active || reduceMotion)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            let angle = active && !reduceMotion ? Angle.degrees((t * 120).truncatingRemainder(dividingBy: 360)) : .degrees(-40)
            let breathe: CGFloat = active && !reduceMotion ? 1 + 0.04 * sin(t * 3) : 1
            ZStack {
                Circle().fill(AngularGradient(colors: theme.aiColors, center: .center, angle: angle))
                // Soft light from the top left and a little shade at the bottom: a ball, not a disc.
                Circle().fill(RadialGradient(colors: [.white.opacity(0.55), .white.opacity(0)],
                                             center: UnitPoint(x: 0.3, y: 0.22), startRadius: 0, endRadius: size * 0.55))
                    .blendMode(.softLight)
                Circle().fill(LinearGradient(colors: [.clear, .black.opacity(0.18)], startPoint: .center, endPoint: .bottom))
                Image(systemName: symbol)
                    .font(.system(size: size * 0.4, weight: .semibold))
                    .foregroundStyle(theme.onAccent)
                    .shadow(color: .black.opacity(0.12), radius: 1, y: 0.5)
            }
            .overlay(Circle().strokeBorder(.white.opacity(theme.isDark ? 0.18 : 0.35), lineWidth: 0.75))
            .frame(width: size, height: size)
            .scaleEffect(breathe)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// A soft glow in the AI colors behind the top of a chat, fading out downwards.
struct AIGlow: View {
    var height: CGFloat = 180
    @Environment(\.theme) private var theme

    var body: some View {
        let colors = theme.aiColors
        let strength = theme.isDark ? 0.22 : 0.3
        ZStack {
            Ellipse().fill(colors[0].opacity(strength)).frame(width: height * 1.6, height: height * 0.9)
                .offset(x: -height * 0.55, y: -height * 0.3)
            Ellipse().fill(colors[1].opacity(strength)).frame(width: height * 1.5, height: height * 0.85)
                .offset(x: height * 0.45, y: -height * 0.35)
            Ellipse().fill(colors[2].opacity(strength * 0.8)).frame(width: height * 1.4, height: height * 0.7)
                .offset(x: 0, y: -height * 0.05)
        }
        .blur(radius: height * 0.28)
        .frame(maxWidth: .infinity)
        .frame(height: height)
        .mask(LinearGradient(colors: [.black, .black.opacity(0.6), .clear], startPoint: .top, endPoint: .bottom))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// A quiet icon button for chat headers (history, new conversation, close …).
struct ChatHeaderButton: View {
    let symbol: String
    let help: LocalizedStringKey
    var size: CGFloat = 28
    let action: () -> Void
    @Environment(\.theme) private var theme
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(hovering ? theme.text : theme.textSecondary)
                .frame(width: size, height: size)
                .background(hovering ? theme.bgSubtle : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(help)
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
    private var radius: CGFloat { large ? 18 : 16 }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField(placeholder, text: $input, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.inter(large ? 15 : 14))
                .lineLimit(1...(large ? 8 : 6))
                .focused($focused)
                .onSubmit(submit)
                .padding(.horizontal, 4).padding(.top, 3)
            HStack(spacing: 2) {
                scope()
                ModelChip(showsName: large)
                Spacer(minLength: 6)
                Button {
                    if chat.isResponding { chat.stop() } else { submit() }
                } label: {
                    ZStack {
                        if chat.isResponding || canSend {
                            Circle().fill(theme.aiGradient)
                        } else {
                            Circle().fill(theme.bgSubtle)
                        }
                        Image(systemName: chat.isResponding ? "stop.fill" : "arrow.up")
                            .font(.system(size: large ? 13 : 12, weight: .bold))
                            .foregroundStyle(chat.isResponding || canSend ? theme.onAccent : theme.textMuted)
                            .contentTransition(.symbolEffect(.replace))
                    }
                    .frame(width: large ? 32 : 30, height: large ? 32 : 30)
                    .shadow(color: theme.aiColors[0].opacity(canSend ? 0.35 : 0), radius: 6, y: 2)
                    .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .disabled(!chat.isResponding && !canSend)
                .help(chat.isResponding ? Text("Anhalten") : Text("Senden (↩)"))
                .animation(.smooth(duration: 0.18), value: canSend)
                .animation(.smooth(duration: 0.18), value: chat.isResponding)
            }
        }
        .padding(.leading, 12).padding(.trailing, 8)
        .padding(.top, 12).padding(.bottom, 8)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
        .overlay {
            // At rest a hairline; while typing a thin border in the AI colors.
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(theme.border)
                .opacity(focused ? 0 : 1)
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(theme.aiGradient, lineWidth: 1.25)
                .opacity(focused ? 0.9 : 0)
        }
        .shadow(color: .black.opacity(theme.isDark ? 0.25 : 0.07), radius: focused ? 14 : 8, y: 4)
        .animation(.smooth(duration: 0.2), value: focused)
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
                    Text(label).font(.inter(12, .medium)).lineLimit(1).truncationMode(.middle)
                        .frame(maxWidth: 200)
                }
                Image(systemName: "chevron.down").font(.system(size: 7.5, weight: .bold)).opacity(0.6)
            }
            .foregroundStyle(hovering ? theme.text : theme.textSecondary)
            .padding(.horizontal, 9).frame(height: 26)
            .background(hovering ? theme.bgSubtle : theme.bgSubtle.opacity(0.5), in: Capsule())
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

/// Which model answers. In the note's window only its icon; the name is in the tooltip and the menu.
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
        .padding(.leading, 4)
    }

    private var privacy: String {
        assistant.provider.isLocal ? String(localized: "Läuft auf deinem Mac. Nichts verlässt das Gerät.")
                                   : String(localized: "Frage und passende Ausschnitte gehen an Anthropic (USA).")
    }
}

// MARK: New conversation and history

/// Starts a new conversation; the current one moves into the history.
struct ChatResetButton: View {
    @ObservedObject var chat: AssistantChat

    var body: some View {
        if !chat.entries.isEmpty {
            ChatHeaderButton(symbol: "square.and.pencil", help: "Neue Unterhaltung") {
                withAnimation(.smooth(duration: 0.25)) { chat.newConversation() }
            }
            .transition(.opacity)
        }
    }
}

/// The earlier conversations, in a popover: pick one to carry on with it.
struct ChatHistoryButton: View {
    @ObservedObject var chat: AssistantChat
    @State private var showing = false

    var body: some View {
        if !chat.history.isEmpty {
            ChatHeaderButton(symbol: "clock.arrow.circlepath", help: "Verlauf") { showing.toggle() }
                .popover(isPresented: $showing, arrowEdge: .bottom) {
                    ChatHistoryList(chat: chat) { showing = false }
                }
                .transition(.opacity)
        }
    }
}

private struct ChatHistoryList: View {
    @ObservedObject var chat: AssistantChat
    let close: () -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Verlauf").font(.display(14)).foregroundStyle(theme.text)
                Spacer()
                Button("Alle löschen") {
                    withAnimation(.smooth(duration: 0.2)) { chat.deleteHistory() }
                    close()
                }
                .buttonStyle(.borderless)
                .font(.inter(12))
                .foregroundStyle(theme.textMuted)
            }
            .padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 8)
            Rectangle().fill(theme.border).frame(height: 1)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(groups, id: \.title) { group in
                        Text(group.title)
                            .font(.inter(11, .semibold))
                            .foregroundStyle(theme.textMuted)
                            .padding(.horizontal, 8).padding(.top, 10).padding(.bottom, 4)
                        ForEach(group.items) { conversation in
                            ChatHistoryRow(conversation: conversation,
                                           open: { withAnimation(.smooth(duration: 0.25)) { chat.open(conversation) }; close() },
                                           delete: { withAnimation(.smooth(duration: 0.2)) { chat.delete(conversation) } })
                        }
                    }
                }
                .padding(6)
            }
            .frame(maxHeight: 380)
        }
        .frame(width: 320)
        .background(theme.bgApp)
    }

    private struct DayGroup { let title: String; let items: [AssistantChat.Conversation] }

    /// Today, yesterday, this week, then by month.
    private var groups: [DayGroup] {
        let calendar = Calendar.current
        var result: [DayGroup] = []
        for conversation in chat.history {
            let date = conversation.updated
            let title: String
            if calendar.isDateInToday(date) {
                title = String(localized: "Heute")
            } else if calendar.isDateInYesterday(date) {
                title = String(localized: "Gestern")
            } else if let days = calendar.dateComponents([.day], from: date, to: Date()).day, days < 7 {
                title = String(localized: "Diese Woche")
            } else {
                title = date.formatted(.dateTime.month(.wide).year())
            }
            if let last = result.last, last.title == title {
                result[result.count - 1] = DayGroup(title: title, items: last.items + [conversation])
            } else {
                result.append(DayGroup(title: title, items: [conversation]))
            }
        }
        return result
    }
}

private struct ChatHistoryRow: View {
    let conversation: AssistantChat.Conversation
    let open: () -> Void
    let delete: () -> Void
    @Environment(\.theme) private var theme
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "bubble.left.and.text.bubble.right")
                .font(.system(size: 11))
                .foregroundStyle(theme.textMuted)
                .frame(width: 16)
            VStack(alignment: .leading, spacing: 2) {
                Text(conversation.title)
                    .font(.inter(12.5, .medium))
                    .foregroundStyle(theme.text)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.inter(11))
                    .foregroundStyle(theme.textMuted)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            Button(action: delete) {
                Image(systemName: "trash").font(.system(size: 11))
            }
            .buttonStyle(.borderless)
            .foregroundStyle(theme.textMuted)
            .opacity(hovering ? 1 : 0)
            .help("Unterhaltung löschen")
        }
        .padding(.horizontal, 8).padding(.vertical, 7)
        .background(hovering ? theme.bgSubtle : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture(perform: open)
        .onHover { hovering = $0 }
    }

    private var subtitle: String {
        let time = conversation.updated.formatted(date: .omitted, time: .shortened)
        let count = conversation.questionCount
        return count == 1 ? String(localized: "\(time) · 1 Frage") : String(localized: "\(time) · \(count) Fragen")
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
            HStack(alignment: .center, spacing: 10) {
                if let symbol {
                    Image(systemName: symbol)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(theme.accentText)
                        .frame(width: 26, height: 26)
                        .background(theme.surfaceAccent, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                Text(text)
                    .font(.inter(13))
                    .multilineTextAlignment(.leading)
                    .foregroundStyle(hovering ? theme.text : theme.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(theme.textMuted)
                    .opacity(hovering ? 1 : 0)
            }
            .padding(.horizontal, 10).padding(.vertical, 9)
            .background(theme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(hovering ? theme.color("border-accent") : theme.border))
            .offset(y: hovering ? -1 : 0)
            .shadow(color: .black.opacity(hovering ? (theme.isDark ? 0.25 : 0.06) : 0), radius: 6, y: 3)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.smooth(duration: 0.15), value: hovering)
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
    var spacing: CGFloat = 18

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: spacing) {
                    ForEach(chat.entries) { entry in
                        ChatEntryView(entry: entry, currentMeetingID: currentMeetingID).id(entry.id)
                            .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: 8)), removal: .opacity))
                    }
                }
                .padding(.vertical, 12)
                .frame(maxWidth: maxContentWidth ?? .infinity)
                .frame(maxWidth: .infinity)
            }
            .scrollIndicators(.automatic)
            // Text fades out at the edges instead of being cut off.
            .mask {
                VStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 14)
                    Rectangle()
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 14)
                }
            }
            .animation(.smooth(duration: 0.25), value: chat.entries.count)
            .onChange(of: chat.entries.last?.text) { _, _ in
                if let last = chat.entries.last?.id { proxy.scrollTo(last, anchor: .bottom) }
            }
            .onChange(of: chat.entries.count) { _, _ in
                if let last = chat.entries.last?.id {
                    withAnimation(.smooth(duration: 0.3)) { proxy.scrollTo(last, anchor: .bottom) }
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
                Spacer(minLength: 48)
                Text(entry.text)
                    .font(.inter(13.5))
                    .lineSpacing(2)
                    .textSelection(.enabled)
                    .foregroundStyle(theme.text)
                    .padding(.horizontal, 14).padding(.vertical, 9)
                    .background(theme.surfaceAccent,
                                in: UnevenRoundedRectangle(topLeadingRadius: 16, bottomLeadingRadius: 16,
                                                           bottomTrailingRadius: 5, topTrailingRadius: 16, style: .continuous))
                    .overlay(UnevenRoundedRectangle(topLeadingRadius: 16, bottomLeadingRadius: 16,
                                                    bottomTrailingRadius: 5, topTrailingRadius: 16, style: .continuous)
                        .strokeBorder(theme.color("border-accent").opacity(0.5)))
            }
        case .answer:
            HStack(alignment: .top, spacing: 10) {
                AIOrb(size: 22, active: entry.isPending)
                    .padding(.top, 1)
                answer
            }
        }
    }

    private var answer: some View {
        let visible = AssistantChat.visibleText(entry.text)
        let sources = entry.isPending ? [] : Self.citedMeetings(in: visible, entry: entry)
            .filter { $0.id != currentMeetingID }
        return VStack(alignment: .leading, spacing: 10) {
            if entry.isPending && visible.isEmpty && entry.error == nil {
                HStack(spacing: 8) {
                    (entry.text.contains("<think>") ? Text("Denkt nach …")
                        : entry.scope == .meeting ? Text("Liest das Meeting …") : Text("Durchsucht die Meetings …"))
                        .font(.inter(13))
                        .foregroundStyle(theme.textMuted)
                        .shimmering()
                }
                .frame(minHeight: 22)
            }
            if !visible.isEmpty {
                Text(Self.render(visible, entry: entry, currentMeetingID: currentMeetingID))
                    .font(.inter(13.5))
                    .lineSpacing(4)
                    .textSelection(.enabled)
                    .foregroundStyle(theme.text)
                    .tint(theme.accentText)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 2)
            }
            if let error = entry.error {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.inter(12.5))
                    .foregroundStyle(theme.record)
                    .textSelection(.enabled)
                    .padding(.horizontal, 10).padding(.vertical, 7)
                    .background(theme.record.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            if !sources.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Quellen").font(.inter(11, .semibold)).foregroundStyle(theme.textMuted)
                    FlowLayout(spacing: 6, lineSpacing: 6) {
                        ForEach(sources, id: \.self) { meeting in
                            SourceChip(id: meeting.id, title: meeting.title) {
                                if let url = URL(string: "fennec://open?id=\(meeting.id.uuidString)") { openURL(url) }
                            }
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

    /// The meetings an answer cites as `[M2 12:34]`, in the order they first appear.
    static func citedMeetings(in text: String, entry: AssistantChat.Entry) -> [CitedMeeting] {
        guard let regex = try? NSRegularExpression(pattern: #"\[M(\d+)\b"#) else { return [] }
        let ns = text as NSString
        var seen = Set<Int>()
        var result: [CitedMeeting] = []
        for match in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            guard let number = Int(ns.substring(with: match.range(at: 1))), entry.meetings.indices.contains(number - 1),
                  seen.insert(number).inserted else { continue }
            result.append(entry.meetings[number - 1])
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
        func link(to meeting: CitedMeeting, stamp: String, seconds: Int, showTitle: Bool) -> String {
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
            HStack(spacing: 6) {
                Image(systemName: ref?.info.source == "manual" ? "doc.text" : "waveform")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(theme.accentText)
                Text(ref?.info.title ?? title)
                    .font(.inter(12, .medium))
                    .foregroundStyle(hovering ? theme.text : theme.textSecondary)
                    .lineLimit(1)
                if let date = ref?.info.createdAt {
                    Text(date.formatted(.dateTime.day().month(.abbreviated)))
                        .font(.inter(11))
                        .foregroundStyle(theme.textMuted)
                        .lineLimit(1)
                        .fixedSize()
                }
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundStyle(theme.textMuted)
                    .opacity(hovering ? 1 : 0.5)
            }
            .padding(.horizontal, 10).frame(height: 28)
            .frame(maxWidth: 280, alignment: .leading)
            .background(hovering ? theme.surfaceAccent : theme.surface, in: Capsule())
            .overlay(Capsule().strokeBorder(hovering ? theme.color("border-accent") : theme.border))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(Text("„\(ref?.info.title ?? title)“ öffnen"))
        .disabled(ref == nil)
    }
}

// MARK: Shimmer

private struct Shimmer: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @ViewBuilder
    func body(content: Content) -> some View {
        if reduceMotion {
            content
        } else {
            TimelineView(.animation) { context in
                let phase = (context.date.timeIntervalSinceReferenceDate * 0.7).truncatingRemainder(dividingBy: 1)
                content.mask {
                    LinearGradient(stops: [.init(color: .black.opacity(0.45), location: phase - 0.25),
                                           .init(color: .black, location: phase),
                                           .init(color: .black.opacity(0.45), location: phase + 0.25)],
                                   startPoint: .leading, endPoint: .trailing)
                }
            }
        }
    }
}

extension View {
    /// A light sweeping over text that stands for "working on it".
    func shimmering() -> some View { modifier(Shimmer()) }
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
