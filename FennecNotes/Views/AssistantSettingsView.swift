import AppKit
import SwiftUI

/// Einstellungen › Assistent. Built top-down like a decision: pick who answers (a plain list),
/// set that one up right below (status, access, how much it reads, where data goes, a test),
/// then choose the concrete model. Numbers are rounded and said in everyday units.
struct AssistantSettingsView: View {
    @EnvironmentObject private var assistant: AssistantStore
    @State private var keyInput = ""
    @State private var copiedCommand: String?

    var body: some View {
        Form {
            Section {
                ForEach(AssistantProvider.allCases) { provider in
                    ProviderRow(provider: provider, selected: assistant.provider == provider) {
                        withAnimation(.smooth(duration: 0.2)) { assistant.provider = provider }
                    }
                }
            } header: {
                Text("Wer beantwortet deine Fragen?")
            } footer: {
                Text("Fragen stellst du in der Schublade rechts neben einer Notiz, unter „Fragen“.")
            }

            setupSection

            switch assistant.provider {
            case .apple:
                EmptyView()
            case .ollama:
                ollamaModelSection
                downloadSection
            case .localServer:
                localServerModelSection
            case .claude:
                claudeModelSection
            }
        }
        .formStyle(.grouped)
        // Local servers are asked right away; Anthropic only when the user presses the button.
        .task(id: assistant.provider) {
            if assistant.provider != .claude { await assistant.checkConnection() }
        }
    }

    // MARK: Setup of the chosen provider

    private var setupSection: some View {
        Section {
            StatusRow()

            switch assistant.provider {
            case .apple:
                EmptyView()
            case .ollama:
                TextField("Adresse", text: $assistant.ollamaURL)
                    .onSubmit { Task { await assistant.checkConnection() } }
            case .localServer:
                TextField("Adresse", text: $assistant.localServerURL)
                    .onSubmit { Task { await assistant.checkConnection() } }
            case .claude:
                keyRow
                Toggle("Fragen an Anthropic senden", isOn: $assistant.claudeConsent)
            }

            readingRow
            privacyRow
            TrialRow()
        } header: {
            Text(assistant.provider.label)
        } footer: {
            setupFooter
        }
    }

    @ViewBuilder
    private var keyRow: some View {
        if assistant.hasClaudeKey {
            LabeledContent("API-Schlüssel") {
                HStack(spacing: 8) {
                    Label("Im Schlüsselbund", systemImage: "key.fill")
                        .foregroundStyle(.secondary)
                    Button("Entfernen", role: .destructive) { assistant.setClaudeKey("") }
                        .controlSize(.small)
                }
            }
        } else {
            LabeledContent("API-Schlüssel") {
                HStack(spacing: 8) {
                    SecureField("API-Schlüssel", text: $keyInput, prompt: Text(verbatim: "sk-ant-…"))
                        .labelsHidden()
                        .onSubmit(saveKey)
                    Button("Speichern", action: saveKey)
                        .disabled(keyInput.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }

    private func saveKey() {
        guard !keyInput.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        assistant.setClaudeKey(keyInput)
        keyInput = ""
    }

    /// How much one question reads; for local models this is where the context size is chosen.
    @ViewBuilder
    private var readingRow: some View {
        switch assistant.provider {
        case .ollama, .localServer:
            Picker(selection: $assistant.localContextTokens) {
                ForEach(AssistantStore.contextChoices, id: \.self) { tokens in
                    let minutes = MaterialBudget.local(contextTokens: tokens) / MaterialBudget.charactersPerMinute
                    Text(verbatim: "\(AssistantStore.contextName(tokens)) · \(AssistantStore.transcriptLength(minutes: minutes))")
                        .tag(tokens)
                }
            } label: {
                readingLabel
            }
            if assistant.provider == .localServer,
               let limit = assistant.localServerModels.first(where: { $0.id == assistant.localServerModel })?.maxContext,
               limit < assistant.localContextTokens {
                Label("Das gewählte Modell schafft nicht so viel. Wähle eine kleinere Stufe.", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .font(.callout)
            }
        case .apple, .claude:
            LabeledContent {
                Text(AssistantStore.transcriptLength(minutes: assistant.minutesPerQuestion))
            } label: {
                readingLabel
            }
        }
    }

    /// Says plainly that this is an amount of text, not a waiting time.
    private var readingLabel: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Liest auf einmal")
            Text("Wie viel Meeting pro Frage ins Modell passt, nicht die Wartezeit. Bei längeren Meetings sucht FennecNotes die passenden Stellen heraus.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var privacyRow: some View {
        LabeledContent("Deine Daten") {
            switch assistant.provider {
            case .apple:
                Label("Bleiben auf diesem Mac", systemImage: "lock.fill")
            case .ollama, .localServer:
                if Self.isOnThisMac(assistant.provider == .ollama ? assistant.ollamaURL : assistant.localServerURL) {
                    Label("Bleiben auf diesem Mac", systemImage: "lock.fill")
                } else {
                    Label("Gehen an den Rechner unter dieser Adresse", systemImage: "network")
                        .foregroundStyle(.orange)
                }
            case .claude:
                Label("Ausschnitte gehen an Anthropic (USA)", systemImage: "icloud.and.arrow.up")
                    .foregroundStyle(.orange)
            }
        }
    }

    @ViewBuilder
    private var setupFooter: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(assistant.provider.strength)
            switch assistant.provider {
            case .apple:
                Text("Braucht einen Mac mit Apple-Chip und eingeschaltetes Apple Intelligence (Systemeinstellungen › Apple Intelligence & Siri). Über viele Meetings hinweg sieht das kleine Modell nur einzelne Ausschnitte.")
            case .ollama:
                Text("Ollama ist kostenlos. Nach der Installation läuft es im Hintergrund und FennecNotes findet es von selbst.")
                Link("Ollama herunterladen", destination: URL(string: "https://ollama.com/download")!)
            case .localServer:
                Text("In LM Studio ein Modell laden und unter „Developer“ den Server starten. Andere Server gehen auch, wenn sie die OpenAI-Schnittstelle anbieten.")
                Link("LM Studio herunterladen", destination: URL(string: "https://lmstudio.ai")!)
            case .claude:
                Text(AssistantStore.claudeTransferNotice)
                Text("Den API-Schlüssel erstellst du in der Claude Console, dort lädst du auch Guthaben auf.")
                Link("Claude Console öffnen", destination: URL(string: "https://platform.claude.com")!)
            }
        }
    }

    private static func isOnThisMac(_ address: String) -> Bool {
        guard let host = URL(string: address)?.host()?.lowercased() else { return true }
        return ["localhost", "127.0.0.1", "::1", "[::1]"].contains(host)
    }

    // MARK: Concrete model

    private var ollamaModelSection: some View {
        Section {
            if assistant.ollamaModels.isEmpty {
                TextField("Modell", text: $assistant.ollamaModel, prompt: Text(verbatim: "qwen3:8b"))
            } else {
                ForEach(assistant.ollamaModels) { model in
                    LocalModelRow(model: model, selected: assistant.ollamaModel == model.id) { assistant.ollamaModel = model.id }
                }
            }
        } header: {
            Text("Modell")
        }
    }

    private var localServerModelSection: some View {
        Section {
            if assistant.localServerModels.isEmpty {
                TextField("Modell", text: $assistant.localServerModel, prompt: Text("leer = das geladene Modell"))
            } else {
                ForEach(assistant.localServerModels) { model in
                    LocalModelRow(model: model, selected: assistant.localServerModel == model.id) { assistant.localServerModel = model.id }
                }
            }
        } header: {
            Text("Modell")
        }
    }

    private var claudeModelSection: some View {
        Section {
            ForEach(ClaudeModel.all) { model in
                ClaudeModelRow(model: model, selected: assistant.claudeModel == model.id) { assistant.claudeModel = model.id }
            }
        } header: {
            Text("Modell")
        } footer: {
            Text("Kosten geschätzt für eine Frage zu einem einstündigen Meeting. Fragen über alle Meetings kosten bis zu viermal so viel, Nachfragen weniger. Anthropic rechnet in US-Dollar über dein Konto ab.")
        }
    }

    private var downloadSection: some View {
        Section {
            ForEach(AssistantStore.suggestions) { suggestion in
                SuggestionRow(suggestion: suggestion,
                              recommended: suggestion.id == AssistantStore.recommendedSuggestion?.id,
                              installed: assistant.ollamaModels.contains { $0.id == suggestion.id || $0.id == suggestion.id + ":latest" },
                              copied: copiedCommand == suggestion.id) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString("ollama pull \(suggestion.id)", forType: .string)
                    copiedCommand = suggestion.id
                }
            }
        } header: {
            Text("Weitere Modelle")
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                Text("Dein Mac hat \(AssistantStore.memoryGB) GB Arbeitsspeicher. Befehl kopieren, im Terminal einfügen und danach oben auf „Prüfen“ klicken.")
                Link("Alle Modelle auf ollama.com", destination: URL(string: "https://ollama.com/library")!)
            }
        }
    }
}

// MARK: Provider list

/// One choice in the list: icon, name, where it runs and what it costs, a radio mark.
private struct ProviderRow: View {
    let provider: AssistantProvider
    let selected: Bool
    let action: () -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: provider.symbol)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(selected ? theme.onAccent : theme.textSecondary)
                    .frame(width: 30, height: 30)
                    .background(selected ? theme.accent : theme.bgSubtle, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(provider.label)
                        .fontWeight(selected ? .semibold : .regular)
                    Text(provider.facts)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 16))
                    .foregroundStyle(selected ? theme.accentText : Color.secondary.opacity(0.5))
            }
            .padding(.vertical, 3)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// MARK: Status and test

private struct StatusRow: View {
    @EnvironmentObject private var assistant: AssistantStore

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            indicator.frame(width: 12)
            VStack(alignment: .leading, spacing: 2) {
                switch assistant.connection {
                case .checking:
                    Text("Wird geprüft …")
                case .ready(let text):
                    Text(text)
                case .problem(let text):
                    Text("Nicht bereit")
                    Text(text).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                case .unknown:
                    Text("Noch nicht geprüft")
                    if assistant.provider == .claude {
                        Text("Beim Prüfen fragt FennecNotes Anthropic, ob der Schlüssel gilt. Aus deinen Meetings wird nichts gesendet.")
                            .font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            Spacer(minLength: 8)
            Button("Prüfen") { Task { await assistant.checkConnection() } }
                .controlSize(.small)
                .disabled(assistant.connection == .checking || (assistant.provider == .claude && !assistant.hasClaudeKey))
        }
    }

    @ViewBuilder
    private var indicator: some View {
        switch assistant.connection {
        case .checking: ProgressView().controlSize(.mini)
        case .ready: Circle().fill(.green).frame(width: 9, height: 9)
        case .problem: Circle().fill(.orange).frame(width: 9, height: 9)
        case .unknown: Circle().strokeBorder(.secondary, lineWidth: 1.5).frame(width: 9, height: 9)
        }
    }
}

/// "Testfrage senden": a hello without meeting content, with the reply and how long it took.
private struct TrialRow: View {
    @EnvironmentObject private var assistant: AssistantStore

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            LabeledContent("Ausprobieren") {
                HStack(spacing: 8) {
                    if assistant.trial == .running { ProgressView().controlSize(.small) }
                    Button("Testfrage senden") { Task { await assistant.runTrial() } }
                        .controlSize(.small)
                        .disabled(assistant.trial == .running)
                }
            }
            switch assistant.trial {
            case .answered(let text, _, let total):
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "text.bubble").foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: "„\(text)“").italic().textSelection(.enabled)
                        Text("Antwort in \(Self.seconds(total))").font(.caption).foregroundStyle(.secondary)
                    }
                }
            case .failed(let message):
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(.orange)
            case .idle, .running:
                EmptyView()
            }
        }
    }

    /// "0,8 s", "2,3 s", "14 s".
    private static func seconds(_ value: Double) -> String {
        let digits = value < 10 ? 1 : 0
        return value.formatted(.number.precision(.fractionLength(digits))) + " s"
    }
}

// MARK: Model rows

private struct Pill: View {
    let text: Text
    var tint: Color = .secondary

    var body: some View {
        text
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 6).padding(.vertical, 1.5)
            .foregroundStyle(tint)
            .background(tint.opacity(0.14), in: Capsule())
    }
}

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
                    .foregroundStyle(selected ? theme.accentText : Color.secondary.opacity(0.6))
                Text(model.id).fontWeight(selected ? .semibold : .regular)
                if model.loaded == true { Pill(text: Text("geladen"), tint: .green) }
                Spacer()
                if let size { Text(size).foregroundStyle(.secondary).monospacedDigit() }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(technical)
    }
}

/// A model worth downloading, whether it suits this Mac, and the command to get it.
private struct SuggestionRow: View {
    let suggestion: AssistantStore.Suggestion
    let recommended: Bool
    let installed: Bool
    let copied: Bool
    let copy: () -> Void

    private var fits: Bool { AssistantStore.memoryGB >= suggestion.minMemoryGB }

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(verbatim: suggestion.name).fontWeight(.medium)
                    if installed {
                        Pill(text: Text("installiert"), tint: .green)
                    } else if recommended {
                        Pill(text: Text("Empfohlen"), tint: .accentColor)
                    }
                }
                Text(suggestion.note).font(.caption).foregroundStyle(.secondary)
                HStack(spacing: 0) {
                    Text("ca. \(suggestion.downloadGB) GB Download")
                    Text(verbatim: " · ")
                    Text("für Macs ab \(suggestion.minMemoryGB) GB")
                        .foregroundStyle(fits ? Color.secondary : Color.orange)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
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
                .controlSize(.small)
                .help(Text(verbatim: "ollama pull \(suggestion.id)"))
            }
        }
        .opacity(fits || installed ? 1 : 0.7)
    }
}

/// A Claude model: what it's good at and about what a question costs.
private struct ClaudeModelRow: View {
    let model: ClaudeModel
    let selected: Bool
    let action: () -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(selected ? theme.accentText : Color.secondary.opacity(0.6))
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: model.name).fontWeight(selected ? .semibold : .regular)
                    Text(model.detail).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Text(model.costPerMeetingQuestion)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
