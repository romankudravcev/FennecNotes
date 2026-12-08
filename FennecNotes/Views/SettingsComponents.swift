import AppKit
import SwiftUI

/// The settings pages. The settings are a tab next to the note tabs (⌘, or the gear bottom
/// left); inside it a toolbar with these pages, like the settings of Safari or Mail.
enum SettingsPage: String, CaseIterable, Identifiable {
    case recording, transcription, assistant, templates, appearance, storage

    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .recording: "Aufnahme"
        case .transcription: "Transkription"
        case .assistant: "Assistent"
        case .templates: "Vorlagen"
        case .appearance: "Darstellung"
        case .storage: "Speicher & Sync"
        }
    }

    /// The title as a plain string, for the search.
    var name: String {
        switch self {
        case .recording: String(localized: "Aufnahme")
        case .transcription: String(localized: "Transkription")
        case .assistant: String(localized: "Assistent")
        case .templates: String(localized: "Vorlagen")
        case .appearance: String(localized: "Darstellung")
        case .storage: String(localized: "Speicher & Sync")
        }
    }

    var symbol: String {
        switch self {
        case .recording: "record.circle"
        case .transcription: "waveform"
        case .assistant: "sparkles"
        case .templates: "doc.text"
        case .appearance: "circle.lefthalf.filled"
        case .storage: "icloud"
        }
    }
}

// MARK: Toolbar

/// Top of the settings tab: the pages as icons with a title underneath, the search on the right.
/// Narrow windows show the icons only.
struct SettingsToolbar: View {
    @Binding var page: SettingsPage
    @Binding var query: String
    @Environment(\.theme) private var theme
    @FocusState private var searchFocused: Bool

    private let searchWidth: CGFloat = 190

    var body: some View {
        HStack(spacing: 12) {
            // Keeps the pages centred: as wide as the search field on the other side.
            Color.clear.frame(width: searchWidth, height: 1)
            Spacer(minLength: 0)
            ViewThatFits(in: .horizontal) {
                items(titles: true)
                items(titles: false)
            }
            Spacer(minLength: 0)
            searchField.frame(width: searchWidth)
        }
        .padding(.horizontal, 20)
        .frame(height: 72)
        .background(theme.bgApp)
        .overlay(alignment: .bottom) { Rectangle().fill(theme.color("divider")).frame(height: 1) }
        .background {
            // ⌘F jumps into the search while the settings are in front.
            Button { searchFocused = true } label: { EmptyView() }
                .keyboardShortcut("f", modifiers: .command)
                .opacity(0)
                .frame(width: 0, height: 0)
                .accessibilityHidden(true)
        }
    }

    private func items(titles: Bool) -> some View {
        HStack(spacing: 4) {
            ForEach(SettingsPage.allCases) { item in
                SettingsToolbarItem(page: item, active: item == page && query.isEmpty, showsTitle: titles) {
                    query = ""
                    page = item
                }
            }
        }
        .fixedSize()
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(theme.textMuted)
            TextField("Suchen", text: $query)
                .textFieldStyle(.plain)
                .font(.inter(12.5))
                .focused($searchFocused)
                .onExitCommand { query = ""; searchFocused = false }
                .accessibilityLabel(Text("Einstellungen durchsuchen"))
            if query.isEmpty {
                Text(verbatim: "⌘F").font(.inter(11)).foregroundStyle(theme.textMuted)
            } else {
                Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain)
                    .foregroundStyle(theme.textMuted)
                    .help("Suche leeren")
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 30)
        .background(theme.bgSubtle, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
            .stroke(searchFocused ? theme.accent.opacity(0.7) : .clear))
    }
}

private struct SettingsToolbarItem: View {
    let page: SettingsPage
    let active: Bool
    let showsTitle: Bool
    let action: () -> Void
    @Environment(\.theme) private var theme
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: page.symbol)
                    .font(.system(size: 17, weight: active ? .semibold : .regular))
                    .foregroundStyle(active ? theme.accentText : theme.textMuted)
                    .frame(height: 20)
                if showsTitle {
                    Text(page.title)
                        .font(.inter(11.5, active ? .semibold : .medium))
                        .foregroundStyle(active ? theme.text : theme.textSecondary)
                        .lineLimit(1)
                        .fixedSize()
                }
            }
            .frame(minWidth: showsTitle ? 88 : 40, minHeight: showsTitle ? 54 : 40)
            .padding(.horizontal, showsTitle ? 4 : 0)
            .background(active ? theme.bgSubtle : (hovering ? theme.bgSubtle.opacity(0.6) : .clear),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(Text(page.title))
        .accessibilityLabel(Text(page.title))
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

// MARK: Search

/// Every setting the search can find: its page, where on the page it is, and words it is known by.
struct SettingsSearchEntry: Identifiable {
    let page: SettingsPage
    let anchor: String
    let title: String
    let keywords: [String]
    var id: String { anchor }

    func matches(_ words: [String]) -> Bool {
        let haystack = ([title, page.name] + keywords).joined(separator: " ").lowercased()
        return words.allSatisfy { haystack.contains($0) }
    }

    static var all: [SettingsSearchEntry] {
        func e(_ page: SettingsPage, _ anchor: String, _ title: String, _ keywords: String) -> SettingsSearchEntry {
            SettingsSearchEntry(page: page, anchor: anchor, title: title,
                                keywords: keywords.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) })
        }
        return [
            e(.recording, "autoTeams", String(localized: "Microsoft Teams automatisch aufnehmen"), String(localized: "automatisch, Start, Meeting erkennen")),
            e(.recording, "autoSlack", String(localized: "Slack Huddles automatisch aufnehmen"), String(localized: "automatisch, Start, Huddle")),
            e(.recording, "countdown", String(localized: "Countdown vor dem Start"), String(localized: "Sekunden, abbrechen, warten")),
            e(.recording, "overlay", String(localized: "Schwebendes Overlay"), String(localized: "Probelauf, Bildschirmfreigabe, privat, schnelle Notizen, Fenster")),
            e(.recording, "calendar", String(localized: "Titel und Teilnehmende aus dem Kalender"), String(localized: "Kalender, Termin, Teilnehmer")),
            e(.recording, "permissions", String(localized: "Zugriffe"), String(localized: "Mikrofon, Kalender, Berechtigung, Datenschutz, Systemeinstellungen")),
            e(.transcription, "vocabulary", String(localized: "Eigene Begriffe"), String(localized: "Wörter, Namen, Produkte, Abkürzungen, Fachbegriffe, Rechtschreibung")),
            e(.transcription, "voices", String(localized: "Gemerkte Stimmen"), String(localized: "Sprecher, Stimmprofil, vergessen, erkennen")),
            e(.transcription, "models", String(localized: "Sprachmodelle"), String(localized: "Hugging Face, Download, Einwilligung, laden")),
            e(.transcription, "diagnose", String(localized: "Diagnose-Fenster"), String(localized: "Fehler, Log, Pegel, Test")),
            e(.assistant, "provider", String(localized: "Wer beantwortet deine Fragen?"), String(localized: "Apple Intelligence, Ollama, LM Studio, Claude, Anthropic, KI, Modell, Fragen")),
            e(.assistant, "access", String(localized: "Zugang des Assistenten"), String(localized: "API-Schlüssel, Adresse, Server, Claude, Anthropic")),
            e(.assistant, "model", String(localized: "Modell des Assistenten"), String(localized: "Opus, Sonnet, Haiku, Kosten, Ollama, Download")),
            e(.assistant, "trial", String(localized: "Testfrage senden"), String(localized: "ausprobieren, prüfen, Antwortzeit")),
            e(.templates, "templates", String(localized: "Vorlagen für Notizen"), String(localized: "Bausteine, Zusammenfassung, Aufgaben, Entscheidungen, Ordner, Überschrift")),
            e(.appearance, "theme", String(localized: "Theme"), String(localized: "Farben, hell, dunkel, Akzent, Graphite, Salbei, Koralle, Violett")),
            e(.appearance, "frame", String(localized: "Farbverlauf mit Körnung"), String(localized: "Hintergrund, Körnung, Rahmen")),
            e(.storage, "location", String(localized: "Wo liegt deine Bibliothek?"), String(localized: "Speicherort, Ordner, iCloud, Google Drive, Nextcloud, Syncthing, NAS, Sync")),
            e(.storage, "retention", String(localized: "Aufnahmen behalten"), String(localized: "Audio, löschen, Speicherplatz")),
            e(.storage, "syncAudio", String(localized: "Audio mitsynchronisieren"), String(localized: "Aufnahmen, Cloud, Speicherplatz")),
            e(.storage, "privacy", String(localized: "Was deinen Mac verlässt"), String(localized: "Datenschutz, USA, Cloud, Anthropic, Hugging Face")),
        ]
    }
}

/// In place of the page while something is typed into the search.
struct SettingsSearchResults: View {
    let query: String
    let pick: (SettingsSearchEntry) -> Void
    @Environment(\.theme) private var theme

    private var results: [SettingsSearchEntry] {
        let words = query.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return [] }
        return SettingsSearchEntry.all.filter { $0.matches(words) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                if results.isEmpty {
                    Text("Nichts gefunden für „\(query)“.")
                        .font(.inter(13.5))
                        .foregroundStyle(theme.textMuted)
                        .padding(.top, 8)
                } else {
                    ForEach(results) { entry in
                        SearchResultRow(entry: entry) { pick(entry) }
                    }
                }
            }
            .frame(maxWidth: 640, alignment: .leading)
            .padding(.horizontal, 32).padding(.vertical, 22)
            .frame(maxWidth: .infinity)
        }
    }
}

private struct SearchResultRow: View {
    let entry: SettingsSearchEntry
    let action: () -> Void
    @Environment(\.theme) private var theme
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: entry.page.symbol)
                    .font(.system(size: 14))
                    .foregroundStyle(theme.textMuted)
                    .frame(width: 30, height: 30)
                    .background(theme.bgSubtle, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.title).font(.inter(13.5, .medium)).foregroundStyle(theme.text)
                    Text(entry.page.title).font(.inter(12)).foregroundStyle(theme.textMuted)
                }
                Spacer(minLength: 8)
                Image(systemName: "arrow.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(theme.textMuted)
                    .opacity(hovering ? 1 : 0)
            }
            .padding(10)
            .background(hovering ? theme.surface : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

// MARK: Page layout

private struct SettingsWideKey: EnvironmentKey { static let defaultValue = true }
private struct SettingsFlashKey: EnvironmentKey { static let defaultValue: String? = nil }

extension EnvironmentValues {
    /// The settings page has room for its context column next to the settings.
    var settingsWide: Bool {
        get { self[SettingsWideKey.self] }
        set { self[SettingsWideKey.self] = newValue }
    }
    /// The setting the search just jumped to; it is marked for a moment.
    fileprivate(set) var settingsFlash: String? {
        get { self[SettingsFlashKey.self] }
        set { self[SettingsFlashKey.self] = newValue }
    }
}

/// One settings page: a line saying what it is about, the settings on the left and a context
/// column on the right (preview, status, overview). Below `wideWidth` the column moves under the settings.
struct SettingsPageLayout<Main: View, Aside: View>: View {
    let intro: Text
    let main: Main
    let aside: Aside
    var asideWidth: CGFloat = 320
    @EnvironmentObject private var app: AppState
    @Environment(\.theme) private var theme
    @State private var width: CGFloat = 1000
    @State private var flash: String?

    static var wideWidth: CGFloat { 940 }

    init(intro: Text, @ViewBuilder main: () -> Main, @ViewBuilder aside: () -> Aside) {
        self.intro = intro
        self.main = main()
        self.aside = aside()
    }

    private var wide: Bool { width >= Self.wideWidth }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    intro
                        .font(.inter(13.5))
                        .foregroundStyle(theme.textMuted)
                        .fixedSize(horizontal: false, vertical: true)
                    if wide {
                        HStack(alignment: .top, spacing: 28) {
                            VStack(alignment: .leading, spacing: 24) { main }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            if Aside.self != EmptyView.self {
                                VStack(alignment: .leading, spacing: 16) { aside }
                                    .frame(width: asideWidth)
                            }
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 24) {
                            main
                            aside
                        }
                    }
                }
                .frame(maxWidth: 1120, alignment: .leading)
                .padding(.horizontal, 32).padding(.top, 22).padding(.bottom, 40)
                .frame(maxWidth: .infinity)
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .task(id: app.settingsHighlight) {
                // Coming from the search: scroll to the setting and mark it for a moment.
                guard let anchor = app.settingsHighlight else { return }
                try? await Task.sleep(for: .milliseconds(120))
                withAnimation(.smooth(duration: 0.35)) { proxy.scrollTo(anchor, anchor: .center) }
                withAnimation(.easeIn(duration: 0.2)) { flash = anchor }
                try? await Task.sleep(for: .seconds(1.6))
                withAnimation(.easeOut(duration: 0.5)) { flash = nil }
                if app.settingsHighlight == anchor { app.settingsHighlight = nil }
            }
        }
        .environment(\.settingsWide, wide)
        .environment(\.settingsFlash, flash)
    }
}

extension SettingsPageLayout where Aside == EmptyView {
    init(intro: Text, @ViewBuilder main: () -> Main) {
        self.init(intro: intro, main: main) { EmptyView() }
    }
}

extension View {
    /// Marks a setting the search can jump to (see `SettingsSearchEntry`).
    func settingsAnchor(_ id: String) -> some View {
        modifier(SettingsAnchor(id: id))
    }
}

private struct SettingsAnchor: ViewModifier {
    let id: String
    @Environment(\.settingsFlash) private var flash
    @Environment(\.theme) private var theme

    func body(content: Content) -> some View {
        content
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(theme.accent, lineWidth: 2)
                    .padding(-3)
                    .opacity(flash == id ? 1 : 0)
                    .allowsHitTesting(false)
            }
            .id(id)
    }
}

// MARK: Building blocks

/// A heading over a group of settings, with room for a quiet action on the right.
struct SettingsSection<Content: View, Trailing: View>: View {
    let title: LocalizedStringKey
    let trailing: Trailing
    let content: Content
    @Environment(\.theme) private var theme

    init(_ title: LocalizedStringKey, @ViewBuilder content: () -> Content, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.content = content()
        self.trailing = trailing()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                    .font(.display(16))
                    .foregroundStyle(theme.text)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                trailing
            }
            content
        }
    }
}

extension SettingsSection where Trailing == EmptyView {
    init(_ title: LocalizedStringKey, @ViewBuilder content: () -> Content) {
        self.init(title, content: content) { EmptyView() }
    }
}

/// A rounded card holding rows; put `CardDivider()` between them.
struct SettingsCard<Content: View>: View {
    var padding: CGFloat = 0
    @ViewBuilder let content: Content
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(theme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(theme.border))
    }
}

struct CardDivider: View {
    @Environment(\.theme) private var theme
    var body: some View { Rectangle().fill(theme.color("divider")).frame(height: 1) }
}

/// One setting: its name and a line of explanation on the left, the control on the right.
struct SettingsRow<Control: View>: View {
    let title: Text
    let detail: Text?
    let control: Control
    @Environment(\.theme) private var theme

    init(_ title: LocalizedStringKey, detail: LocalizedStringKey? = nil, @ViewBuilder control: () -> Control) {
        self.title = Text(title)
        self.detail = detail.map { Text($0) }
        self.control = control()
    }

    init(title: Text, detail: Text?, @ViewBuilder control: () -> Control) {
        self.title = title
        self.detail = detail
        self.control = control()
    }

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                title
                    .font(.inter(13.5))
                    .foregroundStyle(theme.text)
                if let detail {
                    detail
                        .font(.inter(12))
                        .foregroundStyle(theme.textMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            control
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
    }
}

/// A row with a switch. The name stays the switch's label for VoiceOver.
struct SettingsToggleRow: View {
    let title: LocalizedStringKey
    var detail: LocalizedStringKey?
    @Binding var isOn: Bool

    init(_ title: LocalizedStringKey, detail: LocalizedStringKey? = nil, isOn: Binding<Bool>) {
        self.title = title
        self.detail = detail
        self._isOn = isOn
    }

    var body: some View {
        SettingsRow(title, detail: detail) {
            SettingsSwitch(title, isOn: $isOn)
        }
    }
}

struct SettingsSwitch: View {
    let label: LocalizedStringKey
    @Binding var isOn: Bool
    @Environment(\.theme) private var theme

    init(_ label: LocalizedStringKey, isOn: Binding<Bool>) {
        self.label = label
        self._isOn = isOn
    }

    var body: some View {
        Toggle(label, isOn: $isOn)
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.small)
            .tint(theme.accent)
    }
}

/// A short notice inside a card (a warning, a hint), with an optional action.
struct NoticeRow<Action: View>: View {
    let text: Text
    var symbol = "exclamationmark.triangle.fill"
    var tint: Color = .orange
    @ViewBuilder let action: Action
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 12))
                .foregroundStyle(tint)
            text
                .font(.inter(12.5))
                .foregroundStyle(theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            action
        }
        .padding(.horizontal, 16).padding(.vertical, 11)
        .background(theme.surfaceAuto)
    }
}

/// A card in the context column: a small uppercase title and its content.
struct AsideCard<Content: View>: View {
    let title: LocalizedStringKey
    var padded = true
    @ViewBuilder let content: Content
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .groupLabel(theme.textMuted)
                .padding(.horizontal, 16).padding(.top, 13).padding(.bottom, 8)
            if padded {
                VStack(alignment: .leading, spacing: 8) { content }
                    .padding(.horizontal, 16).padding(.bottom, 14)
            } else {
                content
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(theme.border))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

/// A status in a few words with a dot: fine (accent), open (muted) or needs attention (orange).
struct StatusLabel: View {
    enum Kind { case good, neutral, warning }
    let text: Text
    var kind: Kind = .good
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(color)
                .frame(width: 7, height: 7)
            text
                .font(.inter(12))
                .foregroundStyle(kind == .good ? theme.accentText : (kind == .warning ? .orange : theme.textMuted))
        }
        .fixedSize()
    }

    private var color: Color {
        switch kind {
        case .good: theme.accent
        case .neutral: theme.textMuted.opacity(0.6)
        case .warning: .orange
        }
    }
}

/// A small capsule label ("automatisch", "Standard", "installiert").
struct Pill: View {
    let text: Text
    var tint: Color?
    @Environment(\.theme) private var theme

    var body: some View {
        text
            .font(.inter(10.5, .semibold))
            .padding(.horizontal, 7).padding(.vertical, 1.5)
            .foregroundStyle(tint ?? theme.textMuted)
            .background((tint ?? theme.textMuted).opacity(0.14), in: Capsule())
    }
}

/// Lays its children out in rows, wrapping like text (chips, tags).
struct FlowLayout: Layout {
    var spacing: CGFloat = 6
    var lineSpacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let width = rows.map(\.width).max() ?? 0
        let height = rows.map(\.height).reduce(0, +) + CGFloat(max(rows.count - 1, 0)) * lineSpacing
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y + (row.height - size.height) / 2), proposal: .unspecified)
                x += size.width + spacing
            }
            y += row.height + lineSpacing
        }
    }

    private struct Row { var indices: [Int] = []; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = [Row()]
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let needed = rows[rows.count - 1].indices.isEmpty ? size.width : rows[rows.count - 1].width + spacing + size.width
            if needed > width, !rows[rows.count - 1].indices.isEmpty {
                rows.append(Row())
            }
            var row = rows[rows.count - 1]
            row.width = row.indices.isEmpty ? size.width : row.width + spacing + size.width
            row.height = max(row.height, size.height)
            row.indices.append(index)
            rows[rows.count - 1] = row
        }
        return rows.filter { !$0.indices.isEmpty }
    }
}

/// The settings page in System Settings for one privacy permission.
enum PrivacySettings {
    static func open(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") {
            NSWorkspace.shared.open(url)
        }
    }
}
