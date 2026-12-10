import AVFoundation
import AppKit
import SwiftUI

/// The settings tab: the toolbar with the pages and the search, the page below.
struct SettingsView: View {
    @EnvironmentObject private var app: AppState
    @State private var query = ""

    var body: some View {
        VStack(spacing: 0) {
            SettingsToolbar(page: $app.settingsPage, query: $query)
            Group {
                if query.trimmingCharacters(in: .whitespaces).isEmpty {
                    page.id(app.settingsPage)
                } else {
                    SettingsSearchResults(query: query) { entry in
                        query = ""
                        app.settingsPage = entry.page
                        app.settingsHighlight = entry.anchor
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        // The window's own background instead of the grey of a settings window.
        .scrollContentBackground(.hidden)
    }

    @ViewBuilder
    private var page: some View {
        switch app.settingsPage {
        case .recording: RecordingSettings()
        case .transcription: TranscriptionSettings()
        case .assistant: AssistantSettingsView()
        case .templates: TemplateSettingsView()
        case .appearance: AppearanceSettingsView()
        case .storage: StorageSettings()
        }
    }
}

// MARK: Recording

private struct RecordingSettings: View {
    @EnvironmentObject private var recording: RecordingController
    @EnvironmentObject private var overlay: OverlayController
    @EnvironmentObject private var calendar: CalendarService

    private var idle: Bool {
        if case .idle = recording.phase { return true }
        return false
    }

    var body: some View {
        SettingsPageLayout(intro: Text("Wann FennecNotes mitschreibt und was du währenddessen siehst.")) {
            SettingsSection("Automatisch starten") {
                SettingsCard {
                    SettingsToggleRow("Microsoft Teams", detail: "Startet, sobald Teams das Mikrofon benutzt.", isOn: $recording.autoRecordTeams)
                        .settingsAnchor("autoTeams")
                    CardDivider()
                    SettingsToggleRow("Slack Huddles", detail: "Startet, sobald ein Huddle beginnt.", isOn: $recording.autoRecordSlack)
                        .settingsAnchor("autoSlack")
                    CardDivider()
                    SettingsRow("Countdown vor dem Start", detail: "Zeit zum Abbrechen, bevor die Aufnahme beginnt.") {
                        Picker("Countdown vor dem Start", selection: $recording.countdownSeconds) {
                            Text(verbatim: "3 s").tag(3)
                            Text(verbatim: "5 s").tag(5)
                            Text(verbatim: "10 s").tag(10)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .fixedSize()
                    }
                    .settingsAnchor("countdown")
                }
            }

            SettingsSection("Während der Aufnahme") {
                SettingsCard {
                    SettingsToggleRow("Schwebendes Overlay", detail: "Klein und immer da, über allen Apps: zum schnellen Starten, während der Aufnahme mit Zeit, letzten Zeilen und schnellen Notizen. Geht auf, wenn die Maus darüber ist.", isOn: $overlay.enabled)
                    if overlay.enabled {
                        CardDivider()
                        NoticeRow(text: Text("Bei Bildschirmfreigaben ist das Overlay als privat markiert, aber nicht jede App hält sich daran. Vor der ersten Freigabe einmal testen.")) {
                            Button(overlay.rehearsal == nil ? LocalizedStringKey("Probelauf") : LocalizedStringKey("Läuft …")) { overlay.startRehearsal() }
                                .disabled(!idle || overlay.rehearsal != nil)
                                .help("Zeigt das Overlay \(OverlayController.rehearsalSeconds) Sekunden lang, ohne aufzunehmen.")
                        }
                    }
                }
                .settingsAnchor("overlay")
            }

            SettingsSection("Kalender") {
                SettingsCard {
                    SettingsRow("Titel und Teilnehmende übernehmen",
                                detail: "Nur lesend und nur der Termin, der gerade läuft. Teilnehmende landen im Vorlagen-Baustein „Teilnehmende“.") {
                        HStack(spacing: 12) {
                            if calendar.enabled && calendar.hasAccess {
                                StatusLabel(text: Text("Zugriff erlaubt"))
                            }
                            SettingsSwitch("Titel und Teilnehmende übernehmen", isOn: $calendar.enabled)
                        }
                    }
                    if calendar.enabled && !calendar.hasAccess {
                        CardDivider()
                        NoticeRow(text: Text(calendar.statusText)) {
                            if calendar.status == .notDetermined {
                                Button("Zugriff anfragen") { Task { await calendar.requestAccess() } }
                            } else {
                                Button("Systemeinstellungen öffnen") { PrivacySettings.open("Privacy_Calendars") }
                            }
                        }
                    }
                }
                .settingsAnchor("calendar")
            }
        } aside: {
            OverlayPreviewCard()
            PermissionsCard()
                .settingsAnchor("permissions")
        }
    }
}

/// A sketch of the overlay in the corner where it docks.
private struct OverlayPreviewCard: View {
    @EnvironmentObject private var overlay: OverlayController
    @Environment(\.theme) private var theme

    private func hud(_ token: String) -> Color { theme.color(token) }

    var body: some View {
        AsideCard(title: "Vorschau", padded: false) {
            VStack(alignment: .leading, spacing: 0) {
                ZStack(alignment: overlay.anchor.alignment) {
                    theme.color("desktop")
                    card
                        .padding(14)
                        .opacity(overlay.enabled ? 1 : 0.35)
                }
                .frame(height: 170)
                .animation(.smooth(duration: 0.3), value: overlay.anchor)
                (overlay.enabled
                     ? Text("Zum Verschieben das Overlay ziehen: in eine Ecke oder an die Mitte eines Randes. Es merkt sich Bildschirm und Platz.")
                     : Text("Das Overlay ist aus. Aufnahmen laufen trotzdem."))
                    .font(.inter(12))
                    .foregroundStyle(theme.textMuted)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 16).padding(.vertical, 12)
            }
        }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 9) {
                ZStack {
                    Circle().stroke(hud("hud-surface"), lineWidth: 2.5)
                    Circle().trim(from: 0, to: 0.7)
                        .stroke(hud("hud-accent-text"), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Text(verbatim: "5").font(.display(13, .bold)).foregroundStyle(hud("hud-accent-text"))
                }
                .frame(width: 30, height: 30)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Aufnahme startet").font(.inter(12, .semibold)).foregroundStyle(hud("hud-text"))
                    Text(verbatim: "Microsoft Teams").font(.inter(10.5)).foregroundStyle(hud("hud-muted"))
                }
            }
            HStack(spacing: 6) {
                Capsule().stroke(hud("hud-border-strong")).frame(height: 20)
                    .overlay { Text("Nicht aufnehmen").font(.inter(10, .medium)).foregroundStyle(hud("hud-text")) }
                Capsule().fill(theme.accent).frame(height: 20)
                    .overlay { Text("Jetzt starten").font(.inter(10, .semibold)).foregroundStyle(theme.onAccent) }
            }
        }
        .padding(11)
        .frame(width: 200)
        .background(hud("hud-bg"), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(hud("hud-border")))
        .shadow(color: .black.opacity(0.3), radius: 12, y: 8)
        .accessibilityHidden(true)
    }
}

/// What macOS lets FennecNotes use, with a way to fix what is missing.
private struct PermissionsCard: View {
    @EnvironmentObject private var calendar: CalendarService
    @Environment(\.theme) private var theme
    @State private var microphone = AVCaptureDevice.authorizationStatus(for: .audio)

    var body: some View {
        AsideCard(title: "Zugriffe", padded: false) {
            VStack(alignment: .leading, spacing: 0) {
                PermissionRow(title: "Mikrofon", state: micState) {
                    switch microphone {
                    case .notDetermined:
                        Button("Erlauben") {
                            Task {
                                _ = await AVCaptureDevice.requestAccess(for: .audio)
                                microphone = AVCaptureDevice.authorizationStatus(for: .audio)
                            }
                        }
                    case .denied, .restricted:
                        Button("Öffnen") { PrivacySettings.open("Privacy_Microphone") }
                    default:
                        EmptyView()
                    }
                }
                CardDivider()
                PermissionRow(title: "Kalender", state: calendarState) {
                    switch calendar.status {
                    case .notDetermined:
                        Button("Erlauben") { Task { await calendar.requestAccess() } }
                    case .denied, .restricted, .writeOnly:
                        Button("Öffnen") { PrivacySettings.open("Privacy_Calendars") }
                    default:
                        EmptyView()
                    }
                }
                Text("Den Ton aus Teams und Slack erlaubst du, wenn macOS beim ersten Meeting fragt.")
                    .font(.inter(12))
                    .foregroundStyle(theme.textMuted)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 14)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            // Back from System Settings: read the permissions again.
            microphone = AVCaptureDevice.authorizationStatus(for: .audio)
            calendar.refreshStatus()
        }
        .onAppear { calendar.refreshStatus() }
    }

    private var micState: (Text, StatusLabel.Kind) {
        switch microphone {
        case .authorized: (Text("Erlaubt"), .good)
        case .notDetermined: (Text("Noch nicht gefragt"), .neutral)
        default: (Text("Nicht erlaubt"), .warning)
        }
    }

    private var calendarState: (Text, StatusLabel.Kind) {
        switch calendar.status {
        case .fullAccess: (Text("Erlaubt"), .good)
        case .notDetermined: (calendar.enabled ? Text("Noch nicht gefragt") : Text("Nicht benutzt"), StatusLabel.Kind.neutral)
        default: calendar.enabled ? (Text("Nicht erlaubt"), StatusLabel.Kind.warning) : (Text("Nicht benutzt"), StatusLabel.Kind.neutral)
        }
    }
}

private struct PermissionRow<Action: View>: View {
    let title: LocalizedStringKey
    let state: (Text, StatusLabel.Kind)
    @ViewBuilder let action: Action
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 10) {
            Text(title).font(.inter(13)).foregroundStyle(theme.text)
            Spacer(minLength: 8)
            StatusLabel(text: state.0, kind: state.1)
            action.controlSize(.small)
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
    }
}

// MARK: Transcription

private struct TranscriptionSettings: View {
    @EnvironmentObject private var app: AppState
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.openWindow) private var openWindow
    @Environment(\.theme) private var theme
    @AppStorage("vocabularyIncludesPeople") private var vocabularyIncludesPeople = true
    @State private var vocabulary = ""
    @State private var vocabularyLoaded = false
    @State private var vocabularySaved = true
    @State private var confirmForgetAll = false

    var body: some View {
        SettingsPageLayout(intro: Text("Wie aus Gesprochenem Text wird: deine Begriffe, gemerkte Stimmen und die Sprachmodelle.")) {
            SettingsSection("Eigene Begriffe") {
                SettingsCard {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Namen, Produkte, Abkürzungen – ein Begriff pro Zeile")
                            .font(.inter(12))
                            .foregroundStyle(theme.textMuted)
                        TextEditor(text: $vocabulary)
                            .font(.mono(12.5))
                            .scrollContentBackground(.hidden)
                            .padding(6)
                            .frame(height: 140)
                            .background(theme.bgApp, in: RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(theme.borderStrong))
                            .accessibilityLabel(Text("Eigene Begriffe"))
                        HStack(alignment: .firstTextBaseline) {
                            let count = Vocabulary.parse(vocabulary).count
                            (count == 1 ? Text("1 Begriff") : Text("\(count) Begriffe"))
                            Spacer(minLength: 12)
                            Text("Gilt fürs fertige Transkript, nicht für die Live-Anzeige.")
                                .multilineTextAlignment(.trailing)
                        }
                        .font(.inter(12))
                        .foregroundStyle(theme.textMuted)
                    }
                    .padding(.horizontal, 16).padding(.top, 13).padding(.bottom, 10)
                    CardDivider()
                    SettingsToggleRow("Namen automatisch dazunehmen",
                                      detail: "Teilnehmende aus dem Kalender und alle gemerkten Stimmen.",
                                      isOn: $vocabularyIncludesPeople)
                }
                .task(id: vocabulary) {
                    // Save shortly after typing stops.
                    guard vocabularyLoaded else { return }
                    vocabularySaved = false
                    try? await Task.sleep(for: .milliseconds(700))
                    guard !Task.isCancelled else { return }
                    library.saveVocabulary(vocabulary)
                    vocabularySaved = true
                }
            } trailing: {
                (vocabularySaved ? Text("Gespeichert") : Text("Wird gespeichert …"))
                    .font(.inter(12))
                    .foregroundStyle(theme.textMuted)
            }
            .settingsAnchor("vocabulary")
            .onAppear {
                vocabulary = library.vocabularyText
                // The first change is the text loading; only what the user types is saved.
                DispatchQueue.main.async { vocabularyLoaded = true }
            }

            SettingsSection("Gemerkte Stimmen") {
                SettingsCard(padding: 14) {
                    if library.voices.isEmpty {
                        Text("Noch keine Stimmen gemerkt. Gib im Transkript einem Sprecher einen Namen, dann erkennt FennecNotes die Person in späteren Meetings wieder.")
                            .font(.inter(13))
                            .foregroundStyle(theme.textMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), spacing: 10)], spacing: 10) {
                            ForEach(Array(library.voices.enumerated()), id: \.element.id) { index, voice in
                                VoiceTile(voice: voice, colorIndex: index) { library.deleteVoice(voice) }
                            }
                        }
                    }
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: "lock")
                            .font(.system(size: 11))
                        Text("Gespeichert wird nur ein Stimm-Fingerabdruck, keine Aufnahme. Er liegt in der Bibliothek und synchronisiert mit.")
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .font(.inter(12))
                    .foregroundStyle(theme.textMuted)
                    .padding(.top, 12)
                }
            } trailing: {
                if !library.voices.isEmpty {
                    Button("Alle vergessen …") { confirmForgetAll = true }
                        .buttonStyle(.plain)
                        .font(.inter(12.5, .medium))
                        .foregroundStyle(theme.textSecondary)
                }
            }
            .settingsAnchor("voices")
            .confirmationDialog("Alle gemerkten Stimmen vergessen?", isPresented: $confirmForgetAll) {
                Button("Alle vergessen", role: .destructive) { library.deleteAllVoices() }
            } message: {
                Text("FennecNotes erkennt diese Personen dann nicht mehr von selbst. Transkripte bleiben, wie sie sind.")
            }
        } aside: {
            VocabularyExampleCard()
            ModelsCard(models: app.models)
                .settingsAnchor("models")
            Button("Diagnose-Fenster öffnen") { openWindow(id: "diagnose") }
                .buttonStyle(.link)
                .font(.inter(12.5))
                .foregroundStyle(theme.textMuted)
                .padding(.leading, 4)
                .settingsAnchor("diagnose")
        }
    }
}

private struct VoiceTile: View {
    let voice: VoiceProfile
    let colorIndex: Int
    let forget: () -> Void
    @Environment(\.theme) private var theme
    @State private var hovering = false

    private static let chips = ["speaker-2", "speaker-3", "speaker-4", "speaker-me"]

    private var initials: String {
        let parts = voice.name.split(separator: " ").prefix(2)
        return parts.compactMap { $0.first.map(String.init) }.joined().uppercased()
    }

    var body: some View {
        let token = Self.chips[colorIndex % Self.chips.count]
        HStack(spacing: 10) {
            Text(verbatim: initials.isEmpty ? "?" : initials)
                .font(.inter(11.5, .semibold))
                .foregroundStyle(theme.color(token))
                .frame(width: 30, height: 30)
                .background(theme.color(token).opacity(0.16), in: Circle())
            VStack(alignment: .leading, spacing: 1) {
                Text(voice.name).font(.inter(13, .medium)).foregroundStyle(theme.text).lineLimit(1)
                (voice.samples == 1 ? Text("aus 1 Meeting") : Text("aus \(voice.samples) Meetings"))
                    .font(.inter(11.5))
                    .foregroundStyle(theme.textMuted)
            }
            Spacer(minLength: 4)
            Button(action: forget) {
                Image(systemName: "trash")
                    .font(.system(size: 11.5))
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(theme.textMuted)
            .opacity(hovering ? 1 : 0.4)
            .help("Stimme von \(voice.name) vergessen")
            .accessibilityLabel(Text("Stimme von \(voice.name) vergessen"))
        }
        .padding(.horizontal, 10).padding(.vertical, 9)
        .background(theme.surfaceAuto, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(theme.color("divider")))
        .onHover { hovering = $0 }
    }
}

/// What the terms and voices do, shown on a line of transcript.
private struct VocabularyExampleCard: View {
    @Environment(\.theme) private var theme

    var body: some View {
        AsideCard(title: "So wirkt es") {
            HStack(spacing: 8) {
                Text(verbatim: "12:04").font(.mono(11)).foregroundStyle(theme.textMuted)
                Text(verbatim: "Lea Schubert")
                    .font(.inter(11.5, .semibold))
                    .foregroundStyle(theme.color("speaker-2"))
                    .padding(.horizontal, 8).padding(.vertical, 1.5)
                    .background(theme.color("speaker-2-bg"), in: Capsule())
            }
            Text("Der \(term("Payload-Service")) läuft jetzt auf \(term("Kubernetes")), die \(term("OKRs")) passen wir nächste Woche an.")
                .font(.inter(13))
                .foregroundStyle(theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Text("Ohne eigene Begriffe stünde dort z. B. „Pay Lot Service“. Den Namen erkennt FennecNotes an der gemerkten Stimme.")
                .font(.inter(12))
                .foregroundStyle(theme.textMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func term(_ word: String) -> Text {
        Text(verbatim: word).foregroundStyle(theme.text).underline(color: theme.accent)
    }
}

/// The speech models: whether they are on this Mac, and the consent to download them.
private struct ModelsCard: View {
    @ObservedObject var models: ModelSetup
    @AppStorage(ModelDownloadConsent.defaultsKey) private var consent = false
    @Environment(\.theme) private var theme

    var body: some View {
        AsideCard(title: "Sprachmodelle", padded: false) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Sprach- und Sprechererkennung").font(.inter(13)).foregroundStyle(theme.text)
                        if case let .downloading(_, step) = models.state {
                            Text(step).font(.inter(11.5)).foregroundStyle(theme.textMuted).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 8)
                    switch models.state {
                    case .ready:
                        StatusLabel(text: Text("Geladen"))
                    case .missing:
                        Button("Laden") { models.consentAndDownload() }.controlSize(.small)
                    case let .downloading(fraction, _):
                        ProgressView(value: fraction).frame(width: 70).tint(theme.accent)
                    case .failed:
                        Button("Erneut versuchen") { models.consentAndDownload() }.controlSize(.small)
                    }
                }
                .padding(.horizontal, 16).padding(.vertical, 10)
                if case let .failed(message) = models.state {
                    Text(message)
                        .font(.inter(12))
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 16).padding(.bottom, 8)
                }
                CardDivider()
                HStack(alignment: .top, spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Download von Hugging Face erlauben").font(.inter(13)).foregroundStyle(theme.text)
                        Text("Einmalig. Hugging Face (USA) sieht dabei deine IP-Adresse. Aus: FennecNotes fragt vor dem nächsten Laden. Für eigene Begriffe kommt beim ersten Mal ein kleines Prüfmodell dazu (ca. 100 MB).")
                            .font(.inter(12))
                            .foregroundStyle(theme.textMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 4)
                    SettingsSwitch("Download von Hugging Face erlauben", isOn: $consent)
                }
                .padding(.horizontal, 16).padding(.vertical, 12)
            }
        }
        .onAppear { models.refresh() }
    }
}

// MARK: Storage & sync

private struct StorageSettings: View {
    @EnvironmentObject private var app: AppState
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.theme) private var theme
    @State private var locations: [LibraryLocation] = []
    @State private var pending: LibraryLocation?
    @State private var librarySize: Int64?
    /// The current place, worked out once (describing it can look through the disk).
    @State private var current: LibraryLocation?

    var body: some View {
        SettingsPageLayout(intro: Text("Deine Bibliothek ist ein normaler Ordner. Liegt er in einem Sync-Dienst, hast du sie auf allen Geräten.")) {
            SettingsSection("Wo liegt deine Bibliothek?") {
                VStack(alignment: .leading, spacing: 12) {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                        ForEach(locations) { location in
                            LocationCard(symbol: location.symbol, title: Text(location.name), detail: Text(location.detail),
                                         active: isCurrent(location)) {
                                guard !isCurrent(location) else { return }
                                if location.needsPick { confirmFolder(for: location) } else { pending = location }
                            }
                        }
                        LocationCard(symbol: "folder.badge.plus", title: Text("Anderer Ordner …"),
                                     detail: Text("Nextcloud, Syncthing, Seafile, NAS"), active: false) { chooseFolder() }
                    }
                    SettingsCard {
                        SettingsRow(title: Text("Aktueller Ordner"), detail: Text(verbatim: current?.detail ?? library.root.path)) {
                            HStack(spacing: 12) {
                                Text(statsText)
                                    .font(.inter(12))
                                    .foregroundStyle(theme.textMuted)
                                    .monospacedDigit()
                                Button("Im Finder zeigen") { library.revealInFinder(library.root) }
                            }
                        }
                        .help(library.root.path)
                    }
                    Text("Beim Wechsel fragt FennecNotes, ob die vorhandenen Meetings mitkommen.")
                        .font(.inter(12))
                        .foregroundStyle(theme.textMuted)
                        .padding(.leading, 4)
                }
            }
            .settingsAnchor("location")

            SettingsSection("Audio") {
                SettingsCard {
                    SettingsRow("Aufnahmen behalten",
                                detail: "Transkript, Notizen und Zusammenfassung bleiben immer. Einzelne Meetings per Rechtsklick dauerhaft behalten.") {
                        Picker("Aufnahmen behalten", selection: $library.retention) {
                            ForEach(AudioRetention.allCases) { Text($0.shortLabel).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .fixedSize()
                        .help(library.retention.label)
                    }
                    .settingsAnchor("retention")
                    CardDivider()
                    SettingsToggleRow("Audio mitsynchronisieren",
                                      detail: "Aus: Aufnahmen bleiben nur auf diesem Mac und brauchen keinen Cloud-Speicher.",
                                      isOn: $library.syncAudio)
                        .settingsAnchor("syncAudio")
                }
            }
        } aside: {
            if let current {
                SyncedCard(location: current, syncAudio: library.syncAudio)
                LeavesMacCard(location: current)
                    .settingsAnchor("privacy")
            }
        }
        .onAppear { locations = SyncLocations.detect() }
        .task(id: library.root) {
            current = library.location
            librarySize = nil
            let root = library.root
            librarySize = await Task.detached(priority: .utility) { Self.folderSize(root) }.value
        }
        .confirmationDialog("Bibliothek nach „\(pending?.name ?? "")“ verlegen?", isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } })) {
            Button("Vorhandene Meetings mitnehmen") { apply(move: true) }
            Button("Dort neu beginnen (alte bleiben, wo sie sind)") { apply(move: false) }
            Button("Abbrechen", role: .cancel) { pending = nil }
        } message: {
            Text("Neuer Ort: \(pending?.detail ?? "")")
        }
    }

    private func isCurrent(_ location: LibraryLocation) -> Bool {
        location.url.standardizedFileURL == library.root.standardizedFileURL
    }

    /// "412 Meetings · 3,1 GB"; the size follows once it is counted.
    private var statsText: String {
        let count = library.meetings.count
        let meetings = count == 1 ? String(localized: "1 Meeting") : String(localized: "\(count) Meetings")
        guard let librarySize else { return meetings }
        return meetings + " · " + ByteCountFormatter.string(fromByteCount: librarySize, countStyle: .file)
    }

    /// Space the library takes on this Mac. Files a sync service keeps only in the cloud count little.
    nonisolated private static func folderSize(_ url: URL) -> Int64 {
        let keys: [URLResourceKey] = [.totalFileAllocatedSizeKey, .isRegularFileKey]
        guard let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: keys) else { return 0 }
        var total: Int64 = 0
        for case let file as URL in enumerator {
            guard let values = try? file.resourceValues(forKeys: Set(keys)), values.isRegularFile == true else { continue }
            total += Int64(values.totalFileAllocatedSize ?? 0)
        }
        return total
    }

    private func apply(move: Bool) {
        guard let target = pending else { return }
        app.changeLibrary(to: target.url, moveExisting: move)
        pending = nil
        locations = SyncLocations.detect()
    }

    /// Sandboxed: the app may only use a folder the user picks, so the suggested place is
    /// opened in a folder dialog. Picking a folder that isn't called FennecNotes creates one inside it.
    private func confirmFolder(for location: LibraryLocation) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = location.url.deletingLastPathComponent()
        panel.prompt = String(localized: "Hier speichern")
        panel.message = String(localized: "Wähle den Ordner für deine Bibliothek. Ist er nicht „\(SyncLocations.folderName)“, legt FennecNotes darin einen an.")
        guard panel.runModal() == .OK, let picked = panel.url else { return }
        let target = picked.lastPathComponent == SyncLocations.folderName
            ? picked : picked.appending(path: SyncLocations.folderName, directoryHint: .isDirectory)
        pending = SyncLocations.describe(target)
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = String(localized: "Ordner wählen")
        panel.message = String(localized: "Wähle einen Ordner, den dein Sync-Dienst synchronisiert, z. B. in Nextcloud oder Syncthing.")
        if panel.runModal() == .OK, let url = panel.url {
            pending = SyncLocations.describe(url)
        }
    }
}

/// A place for the library, as a card to pick.
private struct LocationCard: View {
    let symbol: String
    let title: Text
    let detail: Text
    let active: Bool
    let action: () -> Void
    @Environment(\.theme) private var theme
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: symbol)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(active ? theme.onAccent : theme.textSecondary)
                    .frame(width: 32, height: 32)
                    .background(active ? theme.accent : theme.bgSubtle, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    title.font(.inter(13.5, active ? .semibold : .regular)).foregroundStyle(theme.text)
                    detail.font(.inter(12)).foregroundStyle(active ? theme.textSecondary : theme.textMuted)
                        .lineLimit(2).truncationMode(.middle)
                }
                Spacer(minLength: 4)
                if active {
                    Text("Aktiv").font(.inter(12, .medium)).foregroundStyle(theme.color("accent-text-strong"))
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 64, alignment: .topLeading)
            .background(active ? theme.color("surface-accent-strong") : (hovering ? theme.bgSubtle : theme.surface),
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(active ? theme.color("border-accent") : theme.border))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

/// What the sync service carries, so nobody has to guess.
private struct SyncedCard: View {
    let location: LibraryLocation
    let syncAudio: Bool
    @Environment(\.theme) private var theme

    var body: some View {
        AsideCard(title: "Was synchronisiert wird") {
            if location.kind == .local {
                Text("Nichts: Die Bibliothek liegt nur auf diesem Mac. Wähle links einen Sync-Ordner, um sie auf andere Geräte zu bringen.")
                    .font(.inter(12.5))
                    .foregroundStyle(theme.textMuted)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                item("Notizen und Transkripte", on: true)
                item("Zusammenfassungen", on: true)
                item("Vorlagen und eigene Themes", on: true)
                item("Gemerkte Stimmen", on: true)
                item(syncAudio ? "Audio" : "Audio (aus)", on: syncAudio)
            }
        }
    }

    private func item(_ title: LocalizedStringKey, on: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: on ? "checkmark" : "xmark")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(on ? theme.accentText : theme.textMuted)
                .frame(width: 14)
            Text(title).font(.inter(13)).foregroundStyle(on ? theme.text : theme.textMuted)
        }
    }
}

/// Every place data can go, in one list, with a way to the setting that controls it.
private struct LeavesMacCard: View {
    let location: LibraryLocation
    @EnvironmentObject private var app: AppState
    @EnvironmentObject private var assistant: AssistantStore
    @AppStorage(ModelDownloadConsent.defaultsKey) private var modelConsent = false
    @Environment(\.theme) private var theme

    var body: some View {
        AsideCard(title: "Was deinen Mac verlässt") {
            if location.kind != .local {
                entry(Text(verbatim: location.name), Text("deine Bibliothek, über den Sync-Dienst"), link: nil)
            }
            if modelConsent {
                entry(Text(verbatim: "Hugging Face (USA)"), Text("nur deine IP-Adresse, beim Laden der Sprachmodelle"),
                      link: (.transcription, "models"))
            }
            if assistant.provider == .claude {
                entry(Text(verbatim: "Anthropic (USA)"), Text("Fragen und passende Ausschnitte, weil Claude antwortet"),
                      link: (.assistant, "provider"))
            }
            Text("Aufnahme, Transkription und Zusammenfassung laufen immer auf diesem Mac.")
                .font(.inter(12))
                .foregroundStyle(theme.textMuted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 2)
        }
    }

    private func entry(_ title: Text, _ detail: Text, link: (SettingsPage, String)?) -> some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                title.font(.inter(13)).foregroundStyle(theme.text)
                detail.font(.inter(12)).foregroundStyle(theme.textMuted).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            if let link {
                Button("Ändern") {
                    app.settingsPage = link.0
                    app.settingsHighlight = link.1
                }
                .buttonStyle(.link)
                .font(.inter(12))
            }
        }
    }
}
