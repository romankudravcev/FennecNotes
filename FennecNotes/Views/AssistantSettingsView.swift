import AppKit
import SwiftUI

/// Einstellungen › Assistent, as master and detail: who answers on the left (a plain list),
/// the chosen one set up on the right: status, three facts (where data goes, how much it reads,
/// what it costs), access, the concrete model and a test question. Numbers are rounded and said
/// in everyday units.
struct AssistantSettingsView: View {
    @EnvironmentObject private var assistant: AssistantStore

    var body: some View {
        SettingsPageLayout(intro: Text("Wer deine Fragen zu Meetings beantwortet. Fragen stellst du zu einem Meeting über den runden Knopf unten rechts in der Notiz (⌘J), zu allen Meetings mit „Meetings fragen“ (⌘K).")) {
            SplitColumns()
        }
        // Local servers are asked right away; Anthropic only when the user presses the button.
        .task(id: assistant.provider) {
            if assistant.provider != .claude { await assistant.checkConnection() }
        }
    }
}

/// The list next to the detail when there is room, above it when not.
private struct SplitColumns: View {
    @Environment(\.settingsWide) private var wide

    var body: some View {
        if wide {
            HStack(alignment: .top, spacing: 24) {
                ProviderList().frame(width: 270)
                ProviderDetail()
            }
        } else {
            VStack(alignment: .leading, spacing: 20) {
                ProviderList()
                ProviderDetail()
            }
        }
    }
}

// MARK: Provider list

private struct ProviderList: View {
    @EnvironmentObject private var assistant: AssistantStore
    @Environment(\.theme) private var theme

    var body: some View {
        SettingsSection("Wer antwortet?") {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(AssistantProvider.allCases) { provider in
                    ProviderRow(provider: provider, selected: assistant.provider == provider) {
                        withAnimation(.smooth(duration: 0.2)) { assistant.provider = provider }
                    }
                }
                Text("Lokal verlässt nichts den Mac. Claude gibt die besten Antworten, auch über die ganze Bibliothek.")
                    .font(.inter(12))
                    .foregroundStyle(theme.textMuted)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 10).padding(.top, 10)
            }
        }
        .settingsAnchor("provider")
    }
}

/// One choice: icon, name, where it runs and what it costs.
private struct ProviderRow: View {
    let provider: AssistantProvider
    let selected: Bool
    let action: () -> Void
    @Environment(\.theme) private var theme
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: provider.symbol)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(selected ? theme.onAccent : theme.textSecondary)
                    .frame(width: 32, height: 32)
                    .background(selected ? theme.accent : theme.bgSubtle, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(provider.label)
                        .font(.inter(13.5, selected ? .semibold : .regular))
                        .foregroundStyle(theme.text)
                    Text(provider.facts)
                        .font(.inter(11.5))
                        .foregroundStyle(selected ? theme.textSecondary : theme.textMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
            }
            .padding(10)
            .background(selected ? theme.color("surface-accent-strong") : (hovering ? theme.bgSubtle : .clear),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(selected ? theme.color("border-accent") : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// MARK: Detail

private struct ProviderDetail: View {
    @EnvironmentObject private var assistant: AssistantStore
    @Environment(\.theme) private var theme
    @State private var keyInput = ""
    @State private var copiedCommand: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            header
            facts
            access
                .settingsAnchor("access")
            model
                .settingsAnchor("model")
            TrialRow()
                .settingsAnchor("trial")
        }
        .padding(.horizontal, 22).padding(.vertical, 20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(theme.border))
    }

    // MARK: Header with status

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(assistant.provider.label).font(.display(18)).foregroundStyle(theme.text)
                    Text(assistant.provider.strength).font(.inter(13)).foregroundStyle(theme.textMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                status
                Button("Prüfen") { Task { await assistant.checkConnection() } }
                    .disabled(assistant.connection == .checking || (assistant.provider == .claude && !assistant.hasClaudeKey))
                    .help(assistant.provider == .claude
                          ? Text("Fragt Anthropic, ob der Schlüssel gilt. Aus deinen Meetings wird nichts gesendet.")
                          : Text("Fragt den Server, ob er läuft und welche Modelle er hat."))
            }
            if case let .problem(text) = assistant.connection {
                Label(text, systemImage: "exclamationmark.triangle.fill")
                    .font(.inter(12.5))
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private var status: some View {
        switch assistant.connection {
        case .checking:
            HStack(spacing: 6) {
                ProgressView().controlSize(.mini)
                Text("Wird geprüft …").font(.inter(12)).foregroundStyle(theme.textMuted)
            }
        case .ready(let text):
            StatusLabel(text: Text(text))
        case .problem:
            StatusLabel(text: Text("Nicht bereit"), kind: .warning)
        case .unknown:
            StatusLabel(text: Text("Noch nicht geprüft"), kind: .neutral)
        }
    }

    // MARK: Facts

    private var facts: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 10) { factTiles }
            VStack(alignment: .leading, spacing: 8) { factTiles }
        }
    }

    @ViewBuilder
    private var factTiles: some View {
        FactTile(label: Text("Deine Daten"), value: privacyText, warning: dataLeavesMac)
        FactTile(label: Text("Liest auf einmal"), value: Text(readingText), warning: false)
            .help(Text("Wie viel Meeting pro Frage ins Modell passt, nicht die Wartezeit. Bei längeren Meetings sucht FennecNotes die passenden Stellen heraus."))
        FactTile(label: Text("Kosten"), value: costText, warning: false)
    }

    private var dataLeavesMac: Bool {
        switch assistant.provider {
        case .apple: false
        case .ollama: !Self.isOnThisMac(assistant.ollamaURL)
        case .localServer: !Self.isOnThisMac(assistant.localServerURL)
        case .claude: true
        }
    }

    private var privacyText: Text {
        switch assistant.provider {
        case .apple: Text("Bleiben auf diesem Mac")
        case .ollama, .localServer: dataLeavesMac ? Text("Gehen an den Rechner unter der Adresse") : Text("Bleiben auf diesem Mac")
        case .claude: Text("Ausschnitte gehen an Anthropic (USA)")
        }
    }

    private var readingText: String {
        switch assistant.provider {
        case .ollama, .localServer:
            let minutes = MaterialBudget.local(contextTokens: assistant.localContextTokens) / MaterialBudget.charactersPerMinute
            return AssistantStore.contextName(assistant.localContextTokens) + " · " + AssistantStore.transcriptLength(minutes: minutes)
        case .apple, .claude:
            return AssistantStore.transcriptLength(minutes: assistant.minutesPerQuestion)
        }
    }

    private var costText: Text {
        switch assistant.provider {
        case .apple, .ollama, .localServer: Text("Kostenlos")
        case .claude: Text(ClaudeModel.named(assistant.claudeModel).costPerMeetingQuestion)
        }
    }

    private static func isOnThisMac(_ address: String) -> Bool {
        guard let host = URL(string: address)?.host()?.lowercased() else { return true }
        return ["localhost", "127.0.0.1", "::1", "[::1]"].contains(host)
    }

    // MARK: Access

    @ViewBuilder
    private var access: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Zugang").groupLabel(theme.textMuted)
            InsetBox {
                switch assistant.provider {
                case .apple:
                    SettingsRow(title: Text("Apple Intelligence"),
                                detail: Text("Braucht einen Mac mit Apple-Chip und eingeschaltetes Apple Intelligence (Systemeinstellungen › Apple Intelligence & Siri). Über viele Meetings hinweg sieht das kleine Modell nur einzelne Ausschnitte.")) {
                        EmptyView()
                    }
                case .ollama:
                    addressRow($assistant.ollamaURL)
                    CardDivider()
                    readingRow
                    CardDivider()
                    SettingsRow(title: Text("Ollama"),
                                detail: Text("Kostenlos. Nach der Installation läuft es im Hintergrund und FennecNotes findet es von selbst.")) {
                        Link("Herunterladen", destination: URL(string: "https://ollama.com/download")!)
                    }
                case .localServer:
                    addressRow($assistant.localServerURL)
                    CardDivider()
                    readingRow
                    CardDivider()
                    SettingsRow(title: Text("LM Studio"),
                                detail: Text("Ein Modell laden und unter „Developer“ den Server starten. Andere Server gehen auch, wenn sie die OpenAI-Schnittstelle anbieten.")) {
                        Link("Herunterladen", destination: URL(string: "https://lmstudio.ai")!)
                    }
                case .claude:
                    keyRow
                    CardDivider()
                    SettingsRow(title: Text("Fragen an Anthropic senden"),
                                detail: Text("Frage und passende Ausschnitte aus Transkripten, Notizen und Zusammenfassungen gehen an Anthropic, PBC (USA). Darin stehen oft Namen anderer Personen.")) {
                        SettingsSwitch("Fragen an Anthropic senden", isOn: $assistant.claudeConsent)
                    }
                    .help(AssistantStore.claudeTransferNotice)
                }
            }
        }
    }

    private func addressRow(_ address: Binding<String>) -> some View {
        SettingsRow(title: Text("Adresse"), detail: nil) {
            TextField("Adresse", text: address)
                .textFieldStyle(.roundedBorder)
                .font(.mono(12))
                .labelsHidden()
                .frame(maxWidth: 260)
                .onSubmit { Task { await assistant.checkConnection() } }
        }
    }

    /// For local models this is where the context size is chosen.
    @ViewBuilder
    private var readingRow: some View {
        SettingsRow(title: Text("Liest auf einmal"),
                    detail: Text("Mehr passt mehr Meeting in eine Frage, braucht aber mehr Arbeitsspeicher.")) {
            Picker("Liest auf einmal", selection: $assistant.localContextTokens) {
                ForEach(AssistantStore.contextChoices, id: \.self) { tokens in
                    let minutes = MaterialBudget.local(contextTokens: tokens) / MaterialBudget.charactersPerMinute
                    Text(verbatim: "\(AssistantStore.contextName(tokens)) · \(AssistantStore.transcriptLength(minutes: minutes))")
                        .tag(tokens)
                }
            }
            .labelsHidden()
            .fixedSize()
        }
        if assistant.provider == .localServer,
           let limit = assistant.localServerModels.first(where: { $0.id == assistant.localServerModel })?.maxContext,
           limit < assistant.localContextTokens {
            NoticeRow(text: Text("Das gewählte Modell schafft nicht so viel. Wähle eine kleinere Stufe.")) { EmptyView() }
        }
    }

    @ViewBuilder
    private var keyRow: some View {
        SettingsRow(title: Text("API-Schlüssel"),
                    detail: Text("Erstellen und Guthaben aufladen in der [Claude Console](https://platform.claude.com).")) {
            if assistant.hasClaudeKey {
                HStack(spacing: 10) {
                    Label("Im Schlüsselbund", systemImage: "key.fill")
                        .font(.inter(12.5))
                        .foregroundStyle(theme.textSecondary)
                    Button("Entfernen", role: .destructive) { assistant.setClaudeKey("") }
                }
            } else {
                HStack(spacing: 8) {
                    SecureField("API-Schlüssel", text: $keyInput, prompt: Text(verbatim: "sk-ant-…"))
                        .textFieldStyle(.roundedBorder)
                        .labelsHidden()
                        .frame(width: 220)
                        .onSubmit(saveKey)
                    Button("Speichern", action: saveKey)
                        .disabled(keyInput.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .tint(theme.accentText)
    }

    private func saveKey() {
        guard !keyInput.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        assistant.setClaudeKey(keyInput)
        keyInput = ""
    }

    // MARK: Model

    @ViewBuilder
    private var model: some View {
        switch assistant.provider {
        case .apple:
            EmptyView()
        case .claude:
            VStack(alignment: .leading, spacing: 8) {
                Text("Modell").groupLabel(theme.textMuted)
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 10) { claudeCards(minWidth: 170) }
                    VStack(alignment: .leading, spacing: 8) { claudeCards(minWidth: 0) }
                }
                Text("Geschätzt für eine Frage zu einem einstündigen Meeting. Fragen über alle Meetings kosten bis zu viermal so viel, Nachfragen weniger. Anthropic rechnet in US-Dollar über dein Konto ab.")
                    .font(.inter(12))
                    .foregroundStyle(theme.textMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        case .ollama:
            VStack(alignment: .leading, spacing: 8) {
                Text("Modell").groupLabel(theme.textMuted)
                InsetBox {
                    if assistant.ollamaModels.isEmpty {
                        SettingsRow(title: Text("Modell"), detail: Text("Ollama hat noch keine Modelle gemeldet.")) {
                            TextField("Modell", text: $assistant.ollamaModel, prompt: Text(verbatim: "qwen3:8b"))
                                .textFieldStyle(.roundedBorder)
                                .labelsHidden()
                                .frame(width: 180)
                        }
                    } else {
                        ForEach(Array(assistant.ollamaModels.enumerated()), id: \.element.id) { index, model in
                            if index > 0 { CardDivider() }
                            LocalModelRow(model: model, selected: assistant.ollamaModel == model.id) { assistant.ollamaModel = model.id }
                        }
                    }
                }
            }
            suggestions
        case .localServer:
            VStack(alignment: .leading, spacing: 8) {
                Text("Modell").groupLabel(theme.textMuted)
                InsetBox {
                    if assistant.localServerModels.isEmpty {
                        SettingsRow(title: Text("Modell"), detail: Text("Leer lassen für das Modell, das gerade geladen ist.")) {
                            TextField("Modell", text: $assistant.localServerModel, prompt: Text("leer = das geladene Modell"))
                                .textFieldStyle(.roundedBorder)
                                .labelsHidden()
                                .frame(width: 200)
                        }
                    } else {
                        ForEach(Array(assistant.localServerModels.enumerated()), id: \.element.id) { index, model in
                            if index > 0 { CardDivider() }
                            LocalModelRow(model: model, selected: assistant.localServerModel == model.id) { assistant.localServerModel = model.id }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func claudeCards(minWidth: CGFloat) -> some View {
        ForEach(ClaudeModel.all) { model in
            ClaudeModelCard(model: model, selected: assistant.claudeModel == model.id) { assistant.claudeModel = model.id }
                .frame(minWidth: minWidth, maxWidth: .infinity)
        }
    }

    private var suggestions: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Weitere Modelle").groupLabel(theme.textMuted)
            InsetBox {
                ForEach(Array(AssistantStore.suggestions.enumerated()), id: \.element.id) { index, suggestion in
                    if index > 0 { CardDivider() }
                    SuggestionRow(suggestion: suggestion,
                                  recommended: suggestion.id == AssistantStore.recommendedSuggestion?.id,
                                  installed: assistant.ollamaModels.contains { $0.id == suggestion.id || $0.id == suggestion.id + ":latest" },
                                  copied: copiedCommand == suggestion.id) {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString("ollama pull \(suggestion.id)", forType: .string)
                        copiedCommand = suggestion.id
                    }
                }
            }
            HStack(alignment: .firstTextBaseline) {
                Text("Dein Mac hat \(AssistantStore.memoryGB) GB Arbeitsspeicher. Befehl kopieren, im Terminal einfügen und danach oben auf „Prüfen“ klicken.")
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Link("Alle Modelle", destination: URL(string: "https://ollama.com/library")!)
            }
            .font(.inter(12))
            .foregroundStyle(theme.textMuted)
        }
    }
}

/// Rows inside the detail card, in a box of their own.
private struct InsetBox<Content: View>: View {
    @ViewBuilder let content: Content
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(theme.color("divider")))
    }
}

private struct FactTile: View {
    let label: Text
    let value: Text
    let warning: Bool
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            label.font(.inter(11.5)).foregroundStyle(theme.textMuted)
            value
                .font(.inter(13.5, .semibold))
                .foregroundStyle(warning ? Color.orange : theme.text)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .frame(maxWidth: .infinity, minHeight: 64, alignment: .topLeading)
        .background(theme.surfaceAuto, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(theme.color("divider")))
    }
}

// MARK: Test

/// "Testfrage senden": a hello without meeting content, with the reply and how long it took.
private struct TrialRow: View {
    @EnvironmentObject private var assistant: AssistantStore
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            Button("Testfrage senden") { Task { await assistant.runTrial() } }
                .disabled(assistant.trial == .running)
            Group {
                switch assistant.trial {
                case .idle:
                    Text("Ein „Hallo“ ohne Meeting-Inhalte, um Verbindung und Tempo zu sehen.")
                        .foregroundStyle(theme.textMuted)
                case .running:
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text("Wartet auf Antwort …").foregroundStyle(theme.textMuted)
                    }
                case .answered(let text, _, let total):
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: "„\(text)“").italic().foregroundStyle(theme.textSecondary).textSelection(.enabled)
                            .lineLimit(3)
                        Text("Antwort in \(Self.seconds(total)) · ohne Meeting-Inhalte")
                            .font(.inter(11.5))
                            .foregroundStyle(theme.textMuted)
                    }
                case .failed(let message):
                    Label(message, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
            }
            .font(.inter(12.5))
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .background(theme.surfaceAuto, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(theme.color("divider")))
    }

    /// "0,8 s", "2,3 s", "14 s".
    private static func seconds(_ value: Double) -> String {
        let digits = value < 10 ? 1 : 0
        return value.formatted(.number.precision(.fractionLength(digits))) + " s"
    }
}

// MARK: Model rows

/// An installed model; click to use it. The technical details are in the tooltip.
private struct LocalModelRow: View {
    let model: LocalModel
    let selected: Bool
    let action: () -> Void
    @Environment(\.theme) private var theme

    private var size: String? {
        model.sizeBytes.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) }
    }

    private var technical: String {
        [model.family, model.parameterSize, model.quantization].compactMap { $0 }.joined(separator: " · ")
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(selected ? theme.accentText : theme.textMuted)
                Text(model.id).font(.inter(13, selected ? .semibold : .regular)).foregroundStyle(theme.text)
                if model.loaded == true { Pill(text: Text("geladen"), tint: theme.accentText) }
                Spacer()
                if let size { Text(size).font(.inter(12)).foregroundStyle(theme.textMuted).monospacedDigit() }
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(technical)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// A model worth downloading, whether it suits this Mac, and the command to get it.
private struct SuggestionRow: View {
    let suggestion: AssistantStore.Suggestion
    let recommended: Bool
    let installed: Bool
    let copied: Bool
    let copy: () -> Void
    @Environment(\.theme) private var theme

    private var fits: Bool { AssistantStore.memoryGB >= suggestion.minMemoryGB }

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(verbatim: suggestion.name).font(.inter(13, .medium)).foregroundStyle(theme.text)
                    if installed {
                        Pill(text: Text("installiert"), tint: theme.accentText)
                    } else if recommended {
                        Pill(text: Text("Empfohlen"), tint: theme.accentText)
                    }
                }
                Text(suggestion.note).font(.inter(12)).foregroundStyle(theme.textMuted)
                HStack(spacing: 0) {
                    Text("ca. \(suggestion.downloadGB) GB Download")
                    Text(verbatim: " · ")
                    Text("für Macs ab \(suggestion.minMemoryGB) GB")
                        .foregroundStyle(fits ? theme.textMuted : Color.orange)
                }
                .font(.inter(12))
                .foregroundStyle(theme.textMuted)
            }
            Spacer(minLength: 8)
            if !installed {
                Button(action: copy) {
                    Label {
                        copied ? Text("Kopiert") : Text("Befehl kopieren")
                    } icon: {
                        Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    }
                }
                .help(Text(verbatim: "ollama pull \(suggestion.id)"))
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .opacity(fits || installed ? 1 : 0.7)
    }
}

/// A Claude model as a card: what it's good at and about what a question costs.
private struct ClaudeModelCard: View {
    let model: ClaudeModel
    let selected: Bool
    let action: () -> Void
    @Environment(\.theme) private var theme
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(verbatim: model.name.replacingOccurrences(of: "Claude ", with: ""))
                        .font(.inter(13.5, .semibold))
                        .foregroundStyle(theme.text)
                    Spacer(minLength: 4)
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(selected ? theme.accentText : theme.textMuted.opacity(0.6))
                }
                Text(model.detail)
                    .font(.inter(12))
                    .foregroundStyle(selected ? theme.textSecondary : theme.textMuted)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Text(model.costPerMeetingQuestion)
                    .font(.inter(12, .medium))
                    .foregroundStyle(theme.text)
                    .monospacedDigit()
            }
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: 112, alignment: .topLeading)
            .background(selected ? theme.color("surface-accent-strong") : (hovering ? theme.bgSubtle : theme.surfaceAuto),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(selected ? theme.color("border-accent") : theme.border))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(Text(verbatim: model.name))
        .accessibilityLabel(Text(verbatim: model.name))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
