import AppKit
import SwiftUI

struct SettingsView: View {
    var body: some View {
        TabView {
            RecordingSettings().tabItem { Label("Aufnahme", systemImage: "record.circle") }
            StorageSettings().tabItem { Label("Speicherort & Sync", systemImage: "icloud") }
            AppearanceSettings().tabItem { Label("Darstellung", systemImage: "paintpalette") }
            TemplateSettings().tabItem { Label("Vorlagen", systemImage: "doc.text") }
        }
        .frame(width: 760, height: 560)
    }
}

// MARK: Recording

private struct RecordingSettings: View {
    @EnvironmentObject private var recording: RecordingController
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var overlay: OverlayController
    @EnvironmentObject private var calendar: CalendarService
    @Environment(\.openWindow) private var openWindow
    @AppStorage("vocabularyIncludesPeople") private var vocabularyIncludesPeople = true
    @AppStorage(ModelDownloadConsent.defaultsKey) private var modelDownloadConsent = false
    @State private var vocabulary = ""
    @State private var vocabularyLoaded = false

    var body: some View {
        Form {
            Section("Automatisch aufnehmen") {
                Toggle("Microsoft Teams", isOn: $recording.autoRecordTeams)
                Toggle("Slack Huddles", isOn: $recording.autoRecordSlack)
                Picker("Countdown vor dem Start", selection: $recording.countdownSeconds) {
                    Text("3 Sekunden").tag(3)
                    Text("5 Sekunden").tag(5)
                    Text("10 Sekunden").tag(10)
                }
            }
            Section {
                Toggle("Schwebendes Overlay anzeigen", isOn: $overlay.enabled)
            } footer: {
                Text("Zeigt Countdown, laufende Aufnahme mit den letzten Zeilen und ein Feld für schnelle Notizen über allen Apps. Das Overlay ist für Bildschirmfreigaben (Teams, Zoom, Slack) als privat markiert. Seit macOS 15 halten sich aber nicht alle Apps zuverlässig daran: vor einer Freigabe einmal testen.")
            }
            Section {
                Toggle("Titel und Teilnehmende aus dem Kalender übernehmen", isOn: $calendar.enabled)
                if calendar.enabled {
                    LabeledContent("Status", value: calendar.statusText)
                    if !calendar.hasAccess {
                        Button("Zugriff anfragen") { Task { await calendar.requestAccess() } }
                    }
                }
            } footer: {
                Text("Nur lesend und nur der Termin, der gerade läuft. Teilnehmende werden in der Notiz-Vorlage „Teilnehmende“ eingetragen.")
            }
            Section {
                Picker("Audio aufbewahren", selection: $library.retention) {
                    ForEach(AudioRetention.allCases) { Text($0.label).tag($0) }
                }
            } footer: {
                Text("Transkript, Notizen und Zusammenfassung bleiben immer erhalten. Einzelne Meetings kannst du per Rechtsklick dauerhaft behalten.")
            }
            Section {
                TextEditor(text: $vocabulary)
                    .font(.mono(12))
                    .frame(minHeight: 90)
                    .scrollContentBackground(.hidden)
                    .task(id: vocabulary) {
                        // Save shortly after typing stops.
                        try? await Task.sleep(for: .milliseconds(700))
                        guard !Task.isCancelled, vocabularyLoaded else { return }
                        library.saveVocabulary(vocabulary)
                    }
                Toggle("Kalender-Teilnehmer und gemerkte Stimmen dazunehmen", isOn: $vocabularyIncludesPeople)
            } header: {
                Text("Eigene Begriffe")
            } footer: {
                Text("Ein Begriff pro Zeile, z. B. Namen, Produkte, Abkürzungen. Die Spracherkennung schreibt sie dann richtig, wenn sie tatsächlich gesagt wurden. Gilt für das fertige Transkript, nicht für die Live-Anzeige. Beim ersten Mal wird ein kleines Prüfmodell (ca. 100 MB) geladen.")
            }
            .onAppear {
                vocabulary = library.vocabularyText
                vocabularyLoaded = true
            }
            Section {
                if library.voices.isEmpty {
                    Text("Noch keine Stimmen gemerkt. Gib im Transkript einem Sprecher einen Namen, dann erkennt FennecNotes die Person in späteren Meetings wieder.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(library.voices) { voice in
                        HStack {
                            Image(systemName: "person.wave.2")
                            Text(voice.name)
                            Spacer()
                            (voice.samples == 1 ? Text("aus 1 Meeting") : Text("aus \(voice.samples) Meetings")).foregroundStyle(.secondary)
                            Button(role: .destructive) { library.deleteVoice(voice) } label: { Image(systemName: "trash") }
                                .buttonStyle(.borderless)
                                .help("Stimme von \(voice.name) vergessen")
                        }
                    }
                    Button("Alle Stimmen vergessen", role: .destructive) { library.deleteAllVoices() }
                }
            } header: {
                Text("Stimmen")
            } footer: {
                Text("Es wird nur ein Stimm-Fingerabdruck gespeichert, keine Aufnahme. Er liegt in der Bibliothek und wird mit ihr synchronisiert.")
            }
            Section {
                Toggle("Download der Sprachmodelle von Hugging Face erlauben", isOn: $modelDownloadConsent)
            } header: {
                Text("Sprachmodelle")
            } footer: {
                Text("Die Modelle für Transkription und Sprechererkennung werden einmalig von Hugging Face (USA) geladen; Hugging Face erhält dabei deine IP-Adresse. Ausschalten widerruft die Einwilligung; FennecNotes fragt dann vor der nächsten Transkription erneut.")
            }
            Section {
                Button("Diagnose-Fenster öffnen") { openWindow(id: "diagnose") }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: Storage & sync

private struct StorageSettings: View {
    @EnvironmentObject private var app: AppState
    @EnvironmentObject private var library: LibraryStore
    @State private var locations: [LibraryLocation] = []
    @State private var pending: LibraryLocation?
    @State private var moveExisting = true

    var body: some View {
        Form {
            Section {
                ForEach(locations) { location in
                    HStack(spacing: 12) {
                        Image(systemName: location.symbol).frame(width: 22)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(location.name).fontWeight(.medium)
                            Text(location.detail).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        }
                        Spacer()
                        if location.url.standardizedFileURL == library.root.standardizedFileURL {
                            Label("Aktiv", systemImage: "checkmark.circle.fill").labelStyle(.titleAndIcon).foregroundStyle(.secondary)
                        } else {
                            Button("Verwenden") {
                                if location.needsPick { confirmFolder(for: location) } else { pending = location }
                            }
                        }
                    }
                }
                Button("Anderer Ordner … (Nextcloud, Syncthing, NAS)") { chooseFolder() }
            } header: {
                Text("Wo liegt deine Bibliothek?")
            } footer: {
                Text("FennecNotes speichert alles als normale Dateien. Liegt der Ordner in iCloud Drive, Google Drive oder einem anderen synchronisierten Ordner, synchronisiert dieser Dienst deine Notizen zwischen deinen Geräten. Ordner in der App sind echte Ordner, jedes Meeting ist ein Ordner mit notes.md.")
            }

            Section {
                Toggle("Audio mitsynchronisieren", isOn: $library.syncAudio)
            } footer: {
                Text("Aus: Aufnahmen bleiben nur auf diesem Mac, synchronisiert werden Notizen, Transkripte und Zusammenfassungen. Stimmprofile werden nie synchronisiert.")
            }

            Section {
                LabeledContent("Aktueller Ordner") {
                    Button(library.root.path) { library.revealInFinder(library.root) }
                        .buttonStyle(.link).lineLimit(1).truncationMode(.middle)
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { locations = SyncLocations.detect() }
        .confirmationDialog("Bibliothek nach „\(pending?.name ?? "")“ verlegen?", isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } })) {
            Button("Vorhandene Meetings mitnehmen") { apply(move: true) }
            Button("Dort neu beginnen (alte bleiben, wo sie sind)") { apply(move: false) }
            Button("Abbrechen", role: .cancel) { pending = nil }
        } message: {
            Text("Neuer Ort: \(pending?.detail ?? "")")
        }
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

// MARK: Appearance

private struct AppearanceSettings: View {
    @EnvironmentObject private var themes: ThemeStore
    @Environment(\.theme) private var theme
    @State private var editing: CustomThemeSpec?

    private let presetIDs = ["graphite", "sage", "coral", "violet"]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Text("Themes").font(.headline)
                    Spacer()
                    if themes.current.id.hasPrefix("graphite") {
                        Picker("", selection: Binding(get: { themes.selectedID }, set: { themes.selectedID = $0 })) {
                            Text("Dunkel").tag("graphite")
                            Text("Hell").tag("graphite-light")
                        }
                        .pickerStyle(.segmented).frame(width: 160)
                    }
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14), count: 4), spacing: 14) {
                    ForEach(presetIDs, id: \.self) { id in
                        if let preset = themes.builtIn.first(where: { $0.id == id }) {
                            ThemeCard(theme: preset, selected: themes.current.id == id || (id == "graphite" && themes.current.id == "graphite-light")) {
                                themes.selectedID = id
                            }
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 10) {
                    Text("Hintergrund").font(.headline)
                    Toggle("Farbverlauf mit Körnung", isOn: $themes.frameEffect)
                    HStack(spacing: 10) {
                        Text("Körnung")
                        Slider(value: $themes.frameGrain, in: 0...1)
                            .frame(maxWidth: 260)
                    }
                    .disabled(!themes.frameEffect)
                    Text("Seitenleiste und Tabs liegen auf einem weichen Verlauf in den Farben des Themes, die Notiz schwebt als Karte darüber. Mit „Transparenz reduzieren“ (Bedienungshilfen) bleibt der Rahmen schlicht.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }

                HStack {
                    Text("Eigene Themes").font(.headline)
                    Spacer()
                    Button("Neues Theme") {
                        editing = CustomThemeSpec(id: "custom-\(UUID().uuidString.prefix(8).lowercased())", name: String(localized: "Mein Theme"), base: "graphite", accent: "#4FD1C5")
                    }
                }
                if themes.custom.isEmpty {
                    Text("Noch keine eigenen Themes. Eigene Themes werden in der Bibliothek gespeichert und synchronisieren mit.")
                        .foregroundStyle(.secondary)
                } else {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14), count: 4), spacing: 14) {
                        ForEach(themes.custom) { spec in
                            let derived = ThemeCatalog.derive(spec, from: themes.base(for: spec))
                            ThemeCard(theme: derived, selected: themes.current.id == spec.id) { themes.selectedID = spec.id }
                                .contextMenu {
                                    Button("Bearbeiten …") { editing = spec }
                                    Button("Löschen", role: .destructive) { themes.delete(spec) }
                                }
                        }
                    }
                }
            }
            .padding(24)
        }
        .sheet(item: $editing) { spec in
            CustomThemeEditor(spec: spec) { saved in
                try? themes.save(saved)
                themes.selectedID = saved.id
                editing = nil
            } onCancel: { editing = nil }
            .environmentObject(themes)
        }
    }
}

private struct ThemeCard: View {
    let theme: Theme
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                ThemePreview(theme: theme).frame(height: 84)
                HStack {
                    Text(localizedDynamic(theme.name.replacingOccurrences(of: " (dunkel)", with: ""))).fontWeight(.semibold).lineLimit(1)
                    Spacer()
                    if selected { Image(systemName: "checkmark.circle.fill").foregroundStyle(theme.accentText) }
                }
            }
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(selected ? theme.accent : Color.secondary.opacity(0.25), lineWidth: 2))
        }
        .buttonStyle(.plain)
    }
}

/// A tiny window drawn with the theme's tokens.
struct ThemePreview: View {
    let theme: Theme
    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                RoundedRectangle(cornerRadius: 3).fill(theme.color("surface-accent-strong")).frame(height: 8)
                RoundedRectangle(cornerRadius: 3).fill(theme.borderStrong).frame(width: 30, height: 5)
                RoundedRectangle(cornerRadius: 3).fill(theme.borderStrong).frame(width: 24, height: 5)
                Spacer()
            }
            .padding(6).frame(width: 52).background(theme.bgSidebar)
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    RoundedRectangle(cornerRadius: 3).fill(theme.text).frame(width: 40, height: 6)
                    Spacer()
                    RoundedRectangle(cornerRadius: 3).fill(theme.primary).frame(width: 20, height: 9)
                }
                RoundedRectangle(cornerRadius: 4).fill(theme.surface).frame(height: 16)
                    .overlay(alignment: .leading) { RoundedRectangle(cornerRadius: 3).fill(theme.accent).frame(width: 24, height: 5).padding(.leading, 4) }
                HStack(spacing: 3) { Capsule().fill(theme.speakerColors[1]).frame(width: 12, height: 4); Capsule().fill(theme.color("text-faint")).frame(height: 4) }
                HStack(spacing: 3) { Capsule().fill(theme.speakerColors[0]).frame(width: 9, height: 4); Capsule().fill(theme.color("text-faint")).frame(width: 40, height: 4) }
                Spacer()
            }
            .padding(6)
        }
        .background(theme.bgApp)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(theme.border))
    }
}

private struct CustomThemeEditor: View {
    @State var spec: CustomThemeSpec
    let onSave: (CustomThemeSpec) -> Void
    let onCancel: () -> Void
    @EnvironmentObject private var themes: ThemeStore

    private let swatches = ["#C6F432", "#4FD1C5", "#FFB547", "#FF6B8B", "#8B7BFF", "#3B82F6", "#2F7D6B", "#FF5A3C"]

    private var preview: Theme { ThemeCatalog.derive(spec, from: themes.base(for: spec)) }
    private var accentPicker: Binding<Color> {
        Binding(get: { Color(hex: spec.accent) }, set: { color in
            if let c = NSColor(color).usingColorSpace(.sRGB) {
                spec.accent = String(format: "#%02X%02X%02X", Int(c.redComponent * 255), Int(c.greenComponent * 255), Int(c.blueComponent * 255))
            }
        })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Eigenes Theme").font(.title3.weight(.semibold))
            HStack(alignment: .top, spacing: 24) {
                Form {
                    TextField("Name", text: $spec.name)
                    Picker("Basis", selection: $spec.base) {
                        Text("Dunkel").tag("graphite")
                        Text("Hell").tag("graphite-light")
                    }
                    .pickerStyle(.segmented)
                    LabeledContent("Akzentfarbe") {
                        HStack(spacing: 6) {
                            ForEach(swatches, id: \.self) { hex in
                                Button { spec.accent = hex } label: {
                                    Circle().fill(Color(hex: hex)).frame(width: 20, height: 20)
                                        .overlay(Circle().stroke(Color.primary, lineWidth: spec.accent.lowercased() == hex.lowercased() ? 2 : 0))
                                }
                                .buttonStyle(.plain)
                            }
                            ColorPicker("", selection: accentPicker, supportsOpacity: false).labelsHidden()
                        }
                    }
                    LabeledContent("Kontrast") {
                        let ratio = contrastRatio(preview.hex["accent-text"] ?? "#000", preview.hex["bg-app"] ?? "#fff")
                        Label(String(format: "%.1f : 1 %@", ratio, ratio >= 4.5 ? String(localized: "gut lesbar") : String(localized: "zu schwach")),
                              systemImage: ratio >= 4.5 ? "checkmark.circle" : "exclamationmark.triangle")
                    }
                }
                .formStyle(.grouped)
                .frame(width: 380)

                VStack(alignment: .leading, spacing: 8) {
                    Text("Vorschau").font(.caption).foregroundStyle(.secondary)
                    ThemePreview(theme: preview).frame(width: 240, height: 150)
                }
            }
            HStack {
                Spacer()
                Button("Abbrechen", action: onCancel).keyboardShortcut(.cancelAction)
                Button("Speichern") { onSave(spec) }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 720)
    }
}

// MARK: Templates

private struct TemplateSettings: View {
    @EnvironmentObject private var library: LibraryStore
    @State private var selectedID: String?

    private var selected: NoteTemplate? { library.templates.first { $0.id == selectedID } }

    var body: some View {
        HStack(spacing: 0) {
            // Left: the templates, with + and − like other macOS lists.
            VStack(spacing: 0) {
                List(selection: $selectedID) {
                    ForEach(library.templates) { t in
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(t.name).lineLimit(1)
                                if t.id == NoteTemplate.defaultID {
                                    Text("Standard").font(.caption2.weight(.semibold))
                                        .padding(.horizontal, 5).padding(.vertical, 1)
                                        .background(.quaternary, in: Capsule())
                                }
                            }
                            Text(ruleSummary(t)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        .padding(.vertical, 2)
                        .tag(t.id)
                    }
                }
                .listStyle(.sidebar)
                Divider()
                HStack(spacing: 0) {
                    Button { addTemplate() } label: { Image(systemName: "plus").frame(width: 26, height: 22) }
                        .help("Neue Vorlage")
                    Button { duplicate() } label: { Image(systemName: "plus.square.on.square").frame(width: 26, height: 22) }
                        .disabled(selected == nil)
                        .help("Vorlage duplizieren")
                    Button { deleteSelected() } label: { Image(systemName: "minus").frame(width: 26, height: 22) }
                        .disabled(selected == nil || selectedID == NoteTemplate.defaultID)
                        .help("Vorlage löschen")
                    Spacer()
                }
                .buttonStyle(.borderless)
                .padding(4)
            }
            .frame(width: 230)

            Divider()

            if let template = selected {
                TemplateEditor(template: template) { library.saveTemplate($0) }
                    .id(template.id)
            } else {
                Text("Wähle links eine Vorlage").foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onAppear { if selected == nil { selectedID = library.templates.first?.id } }
    }

    private func ruleSummary(_ t: NoteTemplate) -> String {
        if !t.folders.isEmpty { return String(localized: "Ordner: \(t.folders.joined(separator: ", "))") }
        return t.id == NoteTemplate.defaultID ? String(localized: "Alle übrigen Meetings") : String(localized: "Kein Ordner zugewiesen")
    }

    private func addTemplate() {
        let t = NoteTemplate(id: "t-\(UUID().uuidString.prefix(8).lowercased())", name: String(localized: "Neue Vorlage"),
                             blocks: [.init(kind: .heading), .init(kind: .summary), .init(kind: .actionItems), .init(kind: .myNotes)])
        library.saveTemplate(t)
        selectedID = t.id
    }

    private func duplicate() {
        guard var copy = selected else { return }
        copy.id = "t-\(UUID().uuidString.prefix(8).lowercased())"
        copy.name += String(localized: " (Kopie)")
        copy.folders = []
        copy.blocks = copy.blocks.map { NoteTemplate.Block(kind: $0.kind, text: $0.text) }
        library.saveTemplate(copy)
        selectedID = copy.id
    }

    private func deleteSelected() {
        guard let t = selected, t.id != NoteTemplate.defaultID else { return }
        let index = library.templates.firstIndex { $0.id == t.id } ?? 0
        library.deleteTemplate(t)
        let rest = library.templates.filter { $0.id != t.id }
        selectedID = rest.isEmpty ? nil : rest[min(index, rest.count - 1)].id
    }
}

/// Edits one template. Changes save by themselves shortly after you stop typing.
private struct TemplateEditor: View {
    @State private var template: NoteTemplate
    let save: (NoteTemplate) -> Void
    @EnvironmentObject private var library: LibraryStore
    @State private var saved = true

    init(template: NoteTemplate, save: @escaping (NoteTemplate) -> Void) {
        _template = State(initialValue: template)
        self.save = save
    }

    var body: some View {
        Form {
            Section {
                TextField("Name", text: $template.name)
                LabeledContent("Automatisch für") {
                    folderMenu
                }
            } footer: {
                template.id == NoteTemplate.defaultID
                    ? Text("Die Standardvorlage gilt für alle Meetings, für deren Ordner keine andere Vorlage gewählt ist.")
                    : Text("Neue Meetings in diesen Ordnern (und ihren Unterordnern) bekommen diese Vorlage.")
            }

            Section {
                ForEach($template.blocks) { $block in
                    let id = block.id
                    let index = template.blocks.firstIndex { $0.id == id } ?? 0
                    BlockRow(block: $block,
                             canMoveUp: index > 0,
                             canMoveDown: index < template.blocks.count - 1,
                             moveUp: { move(id, by: -1) },
                             moveDown: { move(id, by: 1) },
                             remove: { withAnimation(.smooth(duration: 0.2)) { template.blocks.removeAll { $0.id == id } } })
                }
                if template.blocks.isEmpty {
                    Text("Noch keine Bausteine.").foregroundStyle(.secondary)
                }
                Menu {
                    ForEach(NoteTemplate.BlockKind.allCases) { kind in
                        Button(kind.label) {
                            withAnimation(.smooth(duration: 0.2)) { template.blocks.append(.init(kind: kind)) }
                        }
                    }
                } label: {
                    Label("Baustein hinzufügen", systemImage: "plus")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            } header: {
                Text("Aufbau der Notizen")
            } footer: {
                HStack(alignment: .firstTextBaseline) {
                    Text("Bausteine mit „automatisch“ füllt FennecNotes nach dem Meeting aus dem Transkript. In Texten werden {title} und {date} ersetzt.")
                    Spacer(minLength: 12)
                    (saved ? Text("Gespeichert") : Text("Wird gespeichert …")).foregroundStyle(.tertiary).fixedSize()
                }
            }
        }
        .formStyle(.grouped)
        .task(id: template) {
            // Save shortly after the last change.
            guard template != library.templates.first(where: { $0.id == template.id }) else { saved = true; return }
            saved = false
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            save(template)
            saved = true
        }
    }

    /// Folders to pick from, as paths relative to the library.
    private var folderPaths: [String] {
        func walk(_ nodes: [FolderNode]) -> [String] {
            nodes.flatMap { [library.relativePath($0.url)] + walk($0.children) }
        }
        return walk(library.tree)
    }

    private var folderMenu: some View {
        Menu {
            if folderPaths.isEmpty {
                Text("Noch keine Ordner angelegt")
            }
            ForEach(folderPaths, id: \.self) { path in
                Toggle(path.replacingOccurrences(of: "/", with: " › "), isOn: Binding(
                    get: { template.folders.contains(path) },
                    set: { on in
                        if on { template.folders.append(path) } else { template.folders.removeAll { $0 == path } }
                    }))
            }
            // Rules for folders that no longer exist can still be removed.
            let missing = template.folders.filter { !folderPaths.contains($0) }
            if !missing.isEmpty {
                Divider()
                ForEach(missing, id: \.self) { path in
                    Button("„\(path)“ entfernen (Ordner fehlt)") { template.folders.removeAll { $0 == path } }
                }
            }
        } label: {
            Text(template.folders.isEmpty ? String(localized: "Keine Ordner") : template.folders.map { $0.replacingOccurrences(of: "/", with: " › ") }.joined(separator: ", "))
                .lineLimit(1)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func move(_ id: UUID, by offset: Int) {
        guard let index = template.blocks.firstIndex(where: { $0.id == id }) else { return }
        let target = index + offset
        guard template.blocks.indices.contains(target) else { return }
        withAnimation(.smooth(duration: 0.2)) { template.blocks.swapAt(index, target) }
    }
}

/// One building block: its kind, its text where it has one, and move / remove buttons.
private struct BlockRow: View {
    @Binding var block: NoteTemplate.Block
    let canMoveUp: Bool
    let canMoveDown: Bool
    let moveUp: () -> Void
    let moveDown: () -> Void
    let remove: () -> Void
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: symbol).foregroundStyle(.secondary).frame(width: 18)
                Text(block.kind.label).fontWeight(.medium)
                if block.kind.isAutomatic {
                    Text("automatisch").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                        .padding(.horizontal, 6).padding(.vertical, 1)
                        .background(.quaternary, in: Capsule())
                }
                Spacer()
                HStack(spacing: 2) {
                    Button(action: moveUp) { Image(systemName: "chevron.up") }.disabled(!canMoveUp).help("Nach oben")
                    Button(action: moveDown) { Image(systemName: "chevron.down") }.disabled(!canMoveDown).help("Nach unten")
                    Button(action: remove) { Image(systemName: "trash") }.help("Entfernen")
                }
                .buttonStyle(.borderless)
                .opacity(hovering ? 1 : 0.35)
            }
            if block.kind == .heading || block.kind == .text {
                TextField(block.kind == .heading ? "{title} · {date}" : String(localized: "Markdown, z. B. ## Agenda"), text: $block.text, axis: .vertical)
                    .font(.system(.body, design: .monospaced))
                    .lineLimit(1...6)
                    .textFieldStyle(.roundedBorder)
                    .padding(.leading, 26)
            }
        }
        .padding(.vertical, 2)
        .onHover { hovering = $0 }
    }

    private var symbol: String {
        switch block.kind {
        case .heading: return "textformat.size"
        case .summary: return "text.alignleft"
        case .decisions: return "checkmark.seal"
        case .actionItems: return "checklist"
        case .openQuestions: return "questionmark.bubble"
        case .participants: return "person.2"
        case .text: return "text.quote"
        case .myNotes: return "square.and.pencil"
        }
    }
}
