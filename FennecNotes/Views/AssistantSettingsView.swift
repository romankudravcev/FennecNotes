import AppKit
import SwiftUI

/// Einstellungen › Assistent: which model answers questions about the meetings, whether it is
/// ready, what it costs, how much it reads and where the data goes.
struct AssistantSettingsView: View {
    @EnvironmentObject private var assistant: AssistantStore
    @Environment(\.theme) private var theme
    @State private var keyInput = ""
    @State private var copiedCommand: String?

    var body: some View {
        Form {
            Section {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                    ForEach(AssistantProvider.allCases) { provider in
                        ProviderCard(provider: provider, selected: assistant.provider == provider) {
                            withAnimation(.smooth(duration: 0.2)) { assistant.provider = provider }
                        }
                    }
                }
                .padding(.vertical, 4)
            } header: {
                Text("Wer beantwortet deine Fragen?")
            } footer: {
                Text("Fragen stellst du in der Schublade rechts neben einer Notiz unter „Fragen“: zu diesem Meeting, seinem Ordner oder allen Meetings.")
            }

            Section {
                statusRow
            } header: {
                Text("Status")
            }

            switch assistant.provider {
            case .apple: appleSections
            case .ollama: ollamaSections
            case .localServer: localServerSections
            case .claude: claudeSections
            }

            Section {
                CapacityView(minutes: assistant.minutesPerQuestion, provider: assistant.provider)
            } header: {
                Text("Wie viel pro Frage gelesen wird")
            }

            privacySection
            trialSection
        }
        .formStyle(.grouped)
        // Local servers are asked right away; Anthropic only when the user presses the button.
        .task(id: assistant.provider) {
            if assistant.provider != .claude { await assistant.checkConnection() }
        }
    }

    // MARK: Status

    private var statusRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Group {
                switch assistant.connection {
                case .checking: ProgressView().controlSize(.small)
                case .ready: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                case .problem: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                case .unknown: Image(systemName: "questionmark.circle").foregroundStyle(.secondary)
                }
            }
            .frame(width: 18)
            Group {
                switch assistant.connection {
                case .checking: Text("Wird geprüft …")
                case .ready(let text): Text(text)
                case .problem(let text): Text(text)
                case .unknown:
                    assistant.provider == .claude
                        ? Text("Noch nicht geprüft. „Prüfen“ fragt bei Anthropic nach, ob der Schlüssel gilt; aus deinen Meetings wird dabei nichts gesendet.")
                        : Text("Noch nicht geprüft.")
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Button {
                Task { await assistant.checkConnection() }
            } label: {
                assistant.provider == .claude ? Text("Prüfen") : Text("Erneut prüfen")
            }
            .disabled(assistant.connection == .checking || (assistant.provider == .claude && !assistant.hasClaudeKey))
        }
    }

    // MARK: Apple

    @ViewBuilder
    private var appleSections: some View {
        Section {
            LabeledContent("Modell", value: String(localized: "Apples Sprachmodell auf dem Gerät"))
            LabeledContent("Kontextfenster", value: String(localized: "ca. 4.000 Tokens"))
            LabeledContent("Kosten", value: String(localized: "keine"))
        } header: {
            Text("Apple Intelligence")
        } footer: {
            Text("Braucht einen Mac mit Apple-Chip und eingeschaltetes Apple Intelligence (Systemeinstellungen › Apple Intelligence & Siri). Das Modell ist klein: Es beantwortet Fragen zu einem Meeting gut, über viele Meetings hinweg sieht es aber nur wenige Ausschnitte. Dafür eignen sich Ollama oder Claude besser.")
        }
    }

    // MARK: Ollama

    @ViewBuilder
    private var ollamaSections: some View {
        Section {
            TextField("Adresse", text: $assistant.ollamaURL)
                .onSubmit { Task { await assistant.checkConnection() } }
            if assistant.ollamaModels.isEmpty {
                TextField("Modell", text: $assistant.ollamaModel, prompt: Text(verbatim: "qwen3:8b"))
            } else {
                ForEach(assistant.ollamaModels) { model in
                    LocalModelRow(model: model, selected: assistant.ollamaModel == model.id) { assistant.ollamaModel = model.id }
                }
            }
        } header: {
            Text("Installierte Modelle")
        } footer: {
            Text("Ollama gibt es kostenlos auf ollama.com. Nach der Installation läuft es im Hintergrund; FennecNotes findet es unter der Adresse oben.")
        }

        contextSection(maxContext: nil)

        Section {
            ForEach(AssistantStore.suggestions) { suggestion in
                SuggestionRow(suggestion: suggestion,
                              installed: assistant.ollamaModels.contains { $0.id == suggestion.id || $0.id == suggestion.id + ":latest" },
                              copied: copiedCommand == suggestion.id) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString("ollama pull \(suggestion.id)", forType: .string)
                    copiedCommand = suggestion.id
                }
            }
            HStack {
                Link(destination: URL(string: "https://ollama.com/download")!) {
                    Label("Ollama herunterladen", systemImage: "arrow.down.circle")
                }
                Spacer()
                Link(destination: URL(string: "https://ollama.com/library")!) {
                    Label("Alle Modelle", systemImage: "square.grid.2x2")
                }
            }
        } header: {
            Text("Empfohlene Modelle")
        } footer: {
            Text("Dein Mac hat \(AssistantStore.memoryGB) GB Arbeitsspeicher. Befehl kopieren, im Terminal einfügen, danach oben „Erneut prüfen“.")
        }
    }

    // MARK: LM Studio & co.

    @ViewBuilder
    private var localServerSections: some View {
        Section {
            TextField("Adresse", text: $assistant.localServerURL)
                .onSubmit { Task { await assistant.checkConnection() } }
            if assistant.localServerModels.isEmpty {
                TextField("Modell", text: $assistant.localServerModel, prompt: Text("leer = das geladene Modell"))
            } else {
                ForEach(assistant.localServerModels) { model in
                    LocalModelRow(model: model, selected: assistant.localServerModel == model.id) { assistant.localServerModel = model.id }
                }
            }
        } header: {
            Text("Server und Modell")
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                Text("In LM Studio: ein Modell laden, dann unter „Developer“ den Server starten. Geht auch mit llama.cpp, Jan oder mlx-lm, solange der Server die OpenAI-Schnittstelle anbietet.")
                Link("LM Studio herunterladen", destination: URL(string: "https://lmstudio.ai")!)
            }
        }

        contextSection(maxContext: assistant.localServerModels.first { $0.id == assistant.localServerModel }?.maxContext)
    }

    /// Context length for Ollama and local servers, with what it means.
    private func contextSection(maxContext: Int?) -> some View {
        Section {
            Picker("Kontext", selection: $assistant.localContextTokens) {
                ForEach(AssistantStore.contextChoices, id: \.self) { tokens in
                    Text(verbatim: "\(tokens / 1024)k").tag(tokens)
                }
            }
            .pickerStyle(.segmented)
            if let maxContext, maxContext < assistant.localContextTokens {
                Label("Das Modell kann höchstens \(maxContext / 1024)k Tokens. Wähle weniger, sonst schneidet der Server ab.",
                      systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            }
        } header: {
            Text("Kontextlänge")
        } footer: {
            Text("Mehr Kontext: mehr Transkript passt in eine Frage, aber das Modell braucht mehr Arbeitsspeicher und antwortet langsamer. 16k sind ein guter Start, 32k und mehr ab 32 GB Arbeitsspeicher. Bei LM Studio muss der Wert zu dem passen, mit dem das Modell geladen ist.")
        }
    }

    // MARK: Claude

    @ViewBuilder
    private var claudeSections: some View {
        Section {
            if assistant.hasClaudeKey {
                LabeledContent("API-Schlüssel") {
                    HStack {
                        Label("Im Schlüsselbund", systemImage: "key.fill").foregroundStyle(.secondary)
                        Button("Entfernen", role: .destructive) { assistant.setClaudeKey("") }
                    }
                }
            } else {
                HStack {
                    SecureField("API-Schlüssel", text: $keyInput, prompt: Text(verbatim: "sk-ant-…"))
                        .onSubmit(saveKey)
                    Button("Speichern", action: saveKey)
                        .disabled(keyInput.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        } header: {
            Text("Zugang")
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                Text("Den Schlüssel erstellst du in der Claude Console unter „API Keys“ und lädst dort Guthaben auf. Abgerechnet wird über dein Anthropic-Konto, nicht über FennecNotes.")
                Link("Claude Console öffnen", destination: URL(string: "https://platform.claude.com")!)
            }
        }

        Section {
            ForEach(ClaudeModel.all) { model in
                ClaudeModelRow(model: model, selected: assistant.claudeModel == model.id) { assistant.claudeModel = model.id }
            }
        } header: {
            Text("Modell")
        } footer: {
            Text("Geschätzt für ein einstündiges Meeting (etwa 18.000 Tokens) und für Fragen über alle Meetings, bei denen höchstens etwa 70.000 Tokens gelesen werden. Nachfragen kosten weniger, weil Anthropic den Text kurz zwischenspeichert. Lehnt ein Schutzfilter bei Opus oder Sonnet eine Frage ab, antwortet automatisch ein anderes Claude-Modell.")
        }
    }

    private func saveKey() {
        guard !keyInput.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        assistant.setClaudeKey(keyInput)
        keyInput = ""
    }

    // MARK: Privacy

    private var privacySection: some View {
        Section {
            switch assistant.provider {
            case .apple:
                Label("Fragen und Meetings bleiben auf diesem Mac.", systemImage: "lock.fill")
            case .ollama, .localServer:
                let address = assistant.provider == .ollama ? assistant.ollamaURL : assistant.localServerURL
                if Self.isOnThisMac(address) {
                    Label("Fragen und Meetings bleiben auf diesem Mac.", systemImage: "lock.fill")
                } else {
                    Label("Die Adresse zeigt auf einen anderen Rechner. Fragen und Ausschnitte aus deinen Meetings gehen dorthin.",
                          systemImage: "network")
                        .foregroundStyle(.orange)
                }
            case .claude:
                Label {
                    Text(AssistantStore.claudeTransferNotice)
                } icon: {
                    Image(systemName: "icloud.and.arrow.up")
                }
                Toggle("Senden an Anthropic erlauben", isOn: $assistant.claudeConsent)
            }
        } header: {
            Text("Datenschutz")
        }
    }

    private static func isOnThisMac(_ address: String) -> Bool {
        guard let host = URL(string: address)?.host()?.lowercased() else { return true }
        return ["localhost", "127.0.0.1", "::1", "[::1]"].contains(host)
    }

    // MARK: Trial

    private var trialSection: some View {
        Section {
            HStack(spacing: 10) {
                Button("Testfrage senden") { Task { await assistant.runTrial() } }
                    .disabled(assistant.trial == .running)
                if assistant.trial == .running {
                    ProgressView().controlSize(.small)
                    Text("Wartet auf die Antwort …").foregroundStyle(.secondary)
                }
                Spacer()
            }
            switch assistant.trial {
            case .answered(let text, let firstWord, let total):
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: "„\(text)“").italic().textSelection(.enabled)
                    Text("Erstes Wort nach \(Self.seconds(firstWord)), fertig nach \(Self.seconds(total)).")
                        .font(.caption).foregroundStyle(.secondary)
                }
            case .failed(let message):
                Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            case .idle, .running:
                EmptyView()
            }
        } header: {
            Text("Ausprobieren")
        } footer: {
            Text("Schickt nur „Hallo!“, nichts aus deinen Meetings. Ein lokales Modell wird beim ersten Mal erst in den Arbeitsspeicher geladen, das kann einige Sekunden dauern.")
        }
    }

    private static func seconds(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(1))) + " s"
    }
}

// MARK: Provider card

private struct ProviderCard: View {
    let provider: AssistantProvider
    let selected: Bool
    let action: () -> Void
    @Environment(\.theme) private var theme
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top) {
                    Image(systemName: provider.symbol)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(selected ? theme.accentText : theme.textSecondary)
                        .frame(width: 32, height: 32)
                        .background(selected ? theme.surfaceAccent : theme.bgSubtle, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    Spacer()
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 15))
                        .foregroundStyle(selected ? theme.accentText : theme.textMuted)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(provider.label).font(.inter(13.5, .semibold)).foregroundStyle(theme.text)
                    Text(provider.tagline).font(.inter(12)).foregroundStyle(theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 5) {
                    switch provider {
                    case .apple:
                        Badge(symbol: "lock.fill", text: Text("Lokal"), tint: .green)
                        Badge(symbol: "gift", text: Text("Kostenlos"))
                        Badge(symbol: "text.alignleft", text: Text("≈ 6 Min."))
                    case .ollama, .localServer:
                        Badge(symbol: "lock.fill", text: Text("Lokal"), tint: .green)
                        Badge(symbol: "gift", text: Text("Kostenlos"))
                        Badge(symbol: "text.alignleft", text: Text("bis ≈ 5 Std."))
                    case .claude:
                        Badge(symbol: "icloud", text: Text("Cloud, USA"), tint: .orange)
                        Badge(symbol: "creditcard", text: Text("Pro Frage"))
                        Badge(symbol: "text.alignleft", text: Text("≈ 4 Std."))
                    }
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(hovering && !selected ? theme.bgSubtle : theme.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(selected ? theme.accent : theme.border, lineWidth: selected ? 2 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct Badge: View {
    var symbol: String?
    let text: Text
    var tint: Color?
    @Environment(\.theme) private var theme

    var body: some View {
        let color = tint ?? theme.textSecondary
        HStack(spacing: 3) {
            if let symbol { Image(systemName: symbol).font(.system(size: 8.5, weight: .semibold)) }
            text
        }
        .font(.inter(10.5, .semibold))
        .lineLimit(1)
        .padding(.horizontal, 6).padding(.vertical, 2.5)
        .foregroundStyle(color)
        .background(color.opacity(0.12), in: Capsule())
    }
}

// MARK: Model rows

/// An installed model with what its server tells about it; click to use it.
private struct LocalModelRow: View {
    let model: LocalModel
    let selected: Bool
    let action: () -> Void
    @Environment(\.theme) private var theme

    private var details: String {
        var parts: [String] = []
        if let parameters = model.parameterSize { parts.append(parameters) }
        if let quantization = model.quantization { parts.append(quantization) }
        if let size = model.sizeBytes { parts.append(ByteCountFormatter.string(fromByteCount: size, countStyle: .file)) }
        if let family = model.family { parts.append(family) }
        if let context = model.maxContext { parts.append(String(localized: "bis \(context / 1024)k Kontext")) }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(selected ? theme.accentText : .secondary)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(model.id).fontWeight(selected ? .semibold : .regular)
                        if model.loaded == true { Badge(text: Text("geladen"), tint: .green) }
                    }
                    if !details.isEmpty {
                        Text(details).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// A model worth downloading: whether it fits this Mac, and the command to get it.
private struct SuggestionRow: View {
    let suggestion: AssistantStore.Suggestion
    let installed: Bool
    let copied: Bool
    let copy: () -> Void

    private var fits: Bool { AssistantStore.memoryGB >= suggestion.neededMemoryGB }

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(suggestion.name).fontWeight(.medium)
                    if installed {
                        Badge(symbol: "checkmark", text: Text("installiert"), tint: .green)
                    } else if fits {
                        Badge(text: Text("passt zu deinem Mac"), tint: .green)
                    } else {
                        Badge(text: Text("braucht \(suggestion.neededMemoryGB) GB"), tint: .orange)
                    }
                }
                Text(suggestion.note).font(.caption).foregroundStyle(.secondary)
                Text("\(suggestion.downloadGB.formatted(.number.precision(.fractionLength(1)))) GB Download · ab \(suggestion.neededMemoryGB) GB Arbeitsspeicher")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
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
    }
}

/// A Claude model with prices and what a question costs.
private struct ClaudeModelRow: View {
    let model: ClaudeModel
    let selected: Bool
    let action: () -> Void
    @Environment(\.theme) private var theme

    private func money(_ value: Double) -> String {
        value.formatted(.currency(code: "USD").precision(.fractionLength(value < 0.01 ? 3 : 2)))
    }

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(selected ? theme.accentText : .secondary)
                    .padding(.top, 1)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(model.name).fontWeight(selected ? .semibold : .medium)
                        Badge(text: Text(model.note))
                    }
                    Text(model.detail).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("≈ \(money(model.cost(characters: 60 * MaterialBudget.charactersPerMinute))) pro Frage zu einem Meeting · ≈ \(money(model.cost(characters: MaterialBudget.claude))) über alle Meetings")
                        .font(.caption).foregroundStyle(theme.textSecondary)
                    Text("\(money(model.inputPrice)) / \(money(model.outputPrice)) pro Million Tokens (lesen / schreiben)")
                        .font(.caption2).foregroundStyle(.tertiary)
                }
                Spacer()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: Capacity

/// How much transcript one question can read, on a bar from minutes to hours.
private struct CapacityView: View {
    let minutes: Int
    let provider: AssistantProvider
    @Environment(\.theme) private var theme

    /// Square-root scale up to five hours, so a few minutes still show.
    private static let maxMinutes = 300.0
    private static func position(_ minutes: Double) -> Double { min(1, (minutes / maxMinutes).squareRoot()) }
    private struct Tick: Identifiable {
        let minutes: Double
        let label: String
        var id: Double { minutes }
    }
    private static let ticks = [
        Tick(minutes: 15, label: String(localized: "15 Min.")), Tick(minutes: 60, label: String(localized: "1 Std.")),
        Tick(minutes: 120, label: String(localized: "2 Std.")), Tick(minutes: 240, label: String(localized: "4 Std.")),
    ]

    private var durationText: String {
        minutes >= 90
            ? String(localized: "≈ \((Double(minutes) / 60).formatted(.number.precision(.fractionLength(0...1)))) Std. Transkript pro Frage")
            : String(localized: "≈ \(minutes) Min. Transkript pro Frage")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(durationText).font(.inter(15, .semibold)).foregroundStyle(theme.text)

            GeometryReader { proxy in
                let width = proxy.size.width
                ZStack(alignment: .leading) {
                    Capsule().fill(theme.bgSubtle)
                    Capsule().fill(theme.accent)
                        .frame(width: max(8, width * Self.position(Double(minutes))))
                    ForEach(Self.ticks) { tick in
                        Rectangle().fill(theme.border).frame(width: 1, height: 10)
                            .offset(x: width * Self.position(tick.minutes))
                    }
                }
                .frame(height: 10)
                .overlay(alignment: .topLeading) {
                    ForEach(Self.ticks) { tick in
                        Text(tick.label).font(.inter(10.5)).foregroundStyle(theme.textMuted)
                            .fixedSize()
                            .offset(x: width * Self.position(tick.minutes) - 14, y: 14)
                    }
                }
            }
            .frame(height: 30)
            .animation(.smooth(duration: 0.3), value: minutes)

            (minutes >= 60
                 ? Text("Ein einstündiges Meeting liest das Modell ganz. Bei Fragen über viele Meetings sucht FennecNotes die passendsten Abschnitte heraus.")
                 : Text("Längere Meetings liest das Modell nicht ganz: FennecNotes sucht für jede Frage die passendsten Abschnitte aus Zusammenfassung, Notizen und Transkript heraus."))
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 4)
    }
}
