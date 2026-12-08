import SwiftUI

/// Einstellungen › Assistent: which model answers questions about the meetings.
struct AssistantSettingsView: View {
    @EnvironmentObject private var assistant: AssistantStore
    @State private var keyInput = ""
    @State private var loadingModels = false

    var body: some View {
        Form {
            Section {
                Picker("Modell", selection: $assistant.provider) {
                    ForEach(AssistantProvider.allCases) { provider in
                        Label(provider.label, systemImage: provider.symbol).tag(provider)
                    }
                }
                .pickerStyle(.radioGroup)
            } header: {
                Text("Wer beantwortet deine Fragen?")
            } footer: {
                Text("Im Notizfenster öffnest du die Schublade am rechten Rand und wählst „Fragen“. Gesucht wird im Meeting, im Ordner oder in allen Meetings.")
            }

            switch assistant.provider {
            case .apple: appleSection
            case .ollama: ollamaSection
            case .localServer: localServerSection
            case .claude: claudeSection
            }
        }
        .formStyle(.grouped)
        .task(id: assistant.provider) { await loadModels() }
    }

    // MARK: Apple

    private var appleSection: some View {
        Section {
            LabeledContent("Status", value: AppleSummaryEngine.availabilityDescription)
        } footer: {
            Text("Läuft auf deinem Mac und braucht nichts weiter. Das Modell ist aber klein und kann nur wenig Text auf einmal lesen: pro Frage passen nur einige Ausschnitte hinein. Gut für Fragen zu einem Meeting, für Fragen über viele Meetings eher Ollama oder Claude.")
        }
    }

    // MARK: Ollama

    private var ollamaSection: some View {
        Section {
            TextField("Adresse", text: $assistant.ollamaURL)
                .onSubmit { Task { await loadModels() } }
            modelPicker(selection: $assistant.ollamaModel, models: assistant.ollamaModels)
            contextPicker
        } header: {
            Text("Ollama")
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                Text("Läuft auf deinem Mac. Ollama von ollama.com installieren und ein Modell laden, z. B. im Terminal: `ollama pull qwen3:8b` (etwa 5 GB, gut ab 16 GB Arbeitsspeicher) oder `ollama pull gemma3:12b` (ab 24 GB).")
                Text("Mehr Kontext heißt: mehr vom Transkript passt in eine Frage, aber das Modell braucht mehr Arbeitsspeicher und antwortet langsamer.")
                modelListError
            }
        }
    }

    // MARK: LM Studio & co.

    private var localServerSection: some View {
        Section {
            TextField("Adresse", text: $assistant.localServerURL)
                .onSubmit { Task { await loadModels() } }
            modelPicker(selection: $assistant.localServerModel, models: assistant.localServerModels)
            contextPicker
        } header: {
            Text("Lokaler Server")
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                Text("Für LM Studio: Modell laden, dann unter „Developer“ den Server starten (Adresse http://localhost:1234/v1). Geht auch mit llama.cpp, Jan oder mlx-lm, solange der Server die OpenAI-Schnittstelle anbietet.")
                Text("Die Kontextlänge hier muss zu der passen, mit der das Modell im Server geladen ist.")
                modelListError
            }
        }
    }

    // MARK: Claude

    private var claudeSection: some View {
        Group {
            Section {
                if assistant.hasClaudeKey {
                    LabeledContent("API-Schlüssel") {
                        HStack {
                            Label("Gespeichert", systemImage: "checkmark.circle.fill").foregroundStyle(.secondary)
                            Button("Entfernen", role: .destructive) { assistant.setClaudeKey("") }
                        }
                    }
                } else {
                    HStack {
                        SecureField("API-Schlüssel", text: $keyInput, prompt: Text(verbatim: "sk-ant-…"))
                        Button("Speichern") {
                            assistant.setClaudeKey(keyInput)
                            keyInput = ""
                        }
                        .disabled(keyInput.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
                Picker("Modell", selection: $assistant.claudeModel) {
                    ForEach(ClaudeModel.all) { model in
                        Text(verbatim: "\(model.name) – \(model.note)").tag(model.id)
                    }
                }
            } header: {
                Text("Claude")
            } footer: {
                Text("Den Schlüssel erstellst du in der Claude Console (platform.claude.com) unter „API Keys“. Die Kosten rechnet Anthropic über dein Konto ab: eine Frage zu einem Meeting kostet etwa 0,2 Cent (Haiku) bis 8 Cent (Opus), über alle Meetings bis etwa 30 Cent; Nachfragen sind günstiger. Der Schlüssel liegt im Schlüsselbund dieses Macs.")
            }
            Section {
                Toggle("Senden an Anthropic erlauben", isOn: $assistant.claudeConsent)
            } footer: {
                Text(AssistantStore.claudeTransferNotice)
            }
        }
    }

    // MARK: Shared parts

    @ViewBuilder
    private func modelPicker(selection: Binding<String>, models: [String]) -> some View {
        HStack {
            if models.isEmpty {
                TextField("Modell", text: selection, prompt: Text(verbatim: "qwen3:8b"))
            } else {
                Picker("Modell", selection: selection) {
                    // Keep a name that isn't installed (anymore) selectable instead of jumping away.
                    if !selection.wrappedValue.isEmpty, !models.contains(selection.wrappedValue) {
                        Text(selection.wrappedValue).tag(selection.wrappedValue)
                    }
                    ForEach(models, id: \.self) { Text($0).tag($0) }
                }
            }
            Button {
                Task { await loadModels() }
            } label: {
                if loadingModels { ProgressView().controlSize(.small) } else { Image(systemName: "arrow.clockwise") }
            }
            .buttonStyle(.borderless)
            .help("Modelle neu laden")
        }
    }

    private var contextPicker: some View {
        Picker("Kontext", selection: $assistant.localContextTokens) {
            ForEach(AssistantStore.contextChoices, id: \.self) { tokens in
                Text("\(tokens / 1024)k Tokens").tag(tokens)
            }
        }
    }

    @ViewBuilder
    private var modelListError: some View {
        if let error = assistant.modelListError {
            Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
        }
    }

    private func loadModels() async {
        guard assistant.provider == .ollama || assistant.provider == .localServer else { return }
        loadingModels = true
        await assistant.refreshModels()
        loadingModels = false
    }
}
