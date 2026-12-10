import Foundation
import Security

/// Which language model answers questions about the meetings.
enum AssistantProvider: String, CaseIterable, Identifiable {
    case apple, ollama, localServer, claude

    var id: String { rawValue }

    var label: String {
        switch self {
        case .apple: "Apple Intelligence"
        case .ollama: "Ollama"
        case .localServer: String(localized: "LM Studio & Co.")
        case .claude: "Claude (Anthropic)"
        }
    }

    var symbol: String {
        switch self {
        case .apple: "apple.logo"
        case .ollama: "desktopcomputer"
        case .localServer: "server.rack"
        case .claude: "cloud"
        }
    }

    /// Everything except Claude runs on this Mac (or on a server the user runs themselves).
    var isLocal: Bool { self != .claude }

    /// Where it runs and what it costs, under the name in the settings.
    var facts: String {
        switch self {
        case .apple: String(localized: "Auf diesem Mac · kostenlos · nichts einzurichten")
        case .ollama: String(localized: "Auf diesem Mac · kostenlos · freie Modelle")
        case .localServer: String(localized: "Auf diesem Mac · LM Studio, llama.cpp, Jan …")
        case .claude: String(localized: "Cloud (USA) · kostet pro Frage")
        }
    }

    /// What it is good for, in one sentence.
    var strength: String {
        switch self {
        case .apple: String(localized: "Gut für Fragen zu einem Meeting.")
        case .ollama: String(localized: "Auch für Fragen über viele Meetings, wenn dein Mac genug Arbeitsspeicher hat.")
        case .localServer: String(localized: "Für alle, die ihre Modelle schon in LM Studio oder einem anderen Server haben.")
        case .claude: String(localized: "Die genauesten Antworten, auch über alle Meetings.")
        }
    }
}

struct ClaudeModel: Identifiable, Hashable {
    let id: String
    let name: String
    let note: String
    let detail: String
    /// US dollars per million tokens (Anthropic's list prices).
    let inputPrice: Double
    let outputPrice: Double

    static let all: [ClaudeModel] = [
        ClaudeModel(id: "claude-opus-5-5", name: "Claude Opus 5.5", note: String(localized: "beste Antworten"),
                    detail: String(localized: "Liest am genauesten, auch über viele Meetings hinweg. Etwas langsamer."),
                    inputPrice: 4, outputPrice: 20),
        ClaudeModel(id: "claude-sonnet-5-5", name: "Claude Sonnet 5.5", note: String(localized: "schneller, günstiger"),
                    detail: String(localized: "Sehr gute Antworten zum halben Preis von Opus."),
                    inputPrice: 2, outputPrice: 10),
        ClaudeModel(id: "claude-haiku-5-5", name: "Claude Haiku 5.5", note: String(localized: "am schnellsten und günstigsten"),
                    detail: String(localized: "Für schnelle Fragen zu einzelnen Meetings; kostet fast nichts."),
                    inputPrice: 0.10, outputPrice: 0.50),
    ]

    /// Estimated cost of one question that reads `characters` of material, in US dollars.
    /// About 3.3 characters per token, plus roughly 1,000 tokens of answer and reasoning.
    func cost(characters: Int) -> Double {
        let input = Double(characters) / 3.3 + 1_500
        return (input * inputPrice + 1_000 * outputPrice) / 1_000_000
    }

    /// "ca. 10 Cent pro Frage", rounded so it reads like an estimate. Anthropic bills in US dollars.
    var costPerMeetingQuestion: String {
        let cents = cost(characters: 60 * MaterialBudget.charactersPerMinute) * 100
        if cents < 1 { return String(localized: "unter 1 Cent pro Frage") }
        return String(localized: "ca. \(Int(cents.rounded())) Cent pro Frage")
    }
    static let fallback = all[0]

    static func named(_ id: String) -> ClaudeModel { all.first { $0.id == id } ?? fallback }
}

/// Settings for the question chat, one chat per meeting and the library-wide chat (saved on this Mac, see `ChatArchive`).
@MainActor
final class AssistantStore: ObservableObject {
    private let defaults = UserDefaults.standard

    @Published var provider: AssistantProvider {
        didSet {
            defaults.set(provider.rawValue, forKey: "assistantProvider")
            connection = .unknown
            trial = .idle
        }
    }
    @Published var ollamaURL: String {
        didSet { defaults.set(ollamaURL, forKey: "assistantOllamaURL") }
    }
    @Published var ollamaModel: String {
        didSet { defaults.set(ollamaModel, forKey: "assistantOllamaModel") }
    }
    @Published var localServerURL: String {
        didSet { defaults.set(localServerURL, forKey: "assistantLocalServerURL") }
    }
    @Published var localServerModel: String {
        didSet { defaults.set(localServerModel, forKey: "assistantLocalServerModel") }
    }
    /// Context length in tokens for Ollama and local servers. More fits more of the transcripts, but needs more memory.
    @Published var localContextTokens: Int {
        didSet { defaults.set(localContextTokens, forKey: "assistantLocalContext") }
    }
    @Published var claudeModel: String {
        didSet { defaults.set(claudeModel, forKey: "assistantClaudeModel") }
    }
    /// The user agreed that questions and excerpts are sent to Anthropic (USA).
    @Published var claudeConsent: Bool {
        didSet { defaults.set(claudeConsent, forKey: "assistantClaudeConsent") }
    }
    @Published private(set) var hasClaudeKey: Bool

    /// Models the local servers reported, for the pickers.
    @Published private(set) var ollamaModels: [LocalModel] = []
    @Published private(set) var localServerModels: [LocalModel] = []
    @Published private(set) var modelListError: String?
    /// Result of the last connection check, for the status line in the settings.
    @Published private(set) var connection: ConnectionState = .unknown
    @Published private(set) var trial: TrialState = .idle

    enum ConnectionState: Equatable {
        case unknown, checking
        case ready(String)
        case problem(String)
    }

    enum TrialState: Equatable {
        case idle, running
        case answered(text: String, firstWord: Double, total: Double)
        case failed(String)
    }

    /// Models worth downloading for Ollama. Sizes are rounded; the memory is the Mac size
    /// (8, 16, 24, 32 GB …) on which the model runs comfortably next to other apps.
    struct Suggestion: Identifiable {
        let id: String          // the name for `ollama pull`
        let name: String
        let downloadGB: Int
        let minMemoryGB: Int
        let note: String
    }

    static let suggestions: [Suggestion] = [
        Suggestion(id: "gemma3:4b", name: "Gemma 3 · 4B", downloadGB: 3, minMemoryGB: 8,
                   note: String(localized: "Klein und schnell.")),
        Suggestion(id: "qwen3:8b", name: "Qwen 3 · 8B", downloadGB: 5, minMemoryGB: 16,
                   note: String(localized: "Guter Allrounder, versteht Deutsch gut.")),
        Suggestion(id: "gemma3:12b", name: "Gemma 3 · 12B", downloadGB: 8, minMemoryGB: 24,
                   note: String(localized: "Genauer, schreibt sehr gutes Deutsch.")),
        Suggestion(id: "qwen3:14b", name: "Qwen 3 · 14B", downloadGB: 9, minMemoryGB: 32,
                   note: String(localized: "Am stärksten bei Fragen über mehrere Meetings.")),
    ]

    /// This Mac's memory, in GB.
    static let memoryGB = Int((Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824).rounded())

    /// The largest suggestion that fits this Mac: the one to recommend.
    static var recommendedSuggestion: Suggestion? {
        suggestions.last { $0.minMemoryGB <= memoryGB } ?? suggestions.first
    }

    /// How long a meeting may be for the model to read all of it in one question:
    /// "ganze Meetings bis ca. 30 Min.", rounded to 5 minutes, then 15 minutes, then half hours.
    /// Not a time it takes: answers come in seconds either way.
    static func transcriptLength(minutes: Int) -> String {
        if minutes < 15 { return String(localized: "ganze Meetings bis ca. \(max(5, Int((Double(minutes) / 5).rounded()) * 5)) Min.") }
        if minutes < 60 { return String(localized: "ganze Meetings bis ca. \(Int((Double(minutes) / 15).rounded()) * 15) Min.") }
        let hours = (Double(minutes) / 30).rounded() / 2
        return String(localized: "ganze Meetings bis ca. \(hours.formatted(.number.precision(.fractionLength(0...1)))) Std.")
    }

    /// Told before the first question goes to Claude, and in the settings.
    static let claudeTransferNotice = String(localized: """
        Für die Antwort schickt FennecNotes deine Frage und passende Ausschnitte aus Transkripten, Notizen und \
        Zusammenfassungen über deinen API-Schlüssel an Anthropic, PBC (USA). Darin stehen oft Namen und Aussagen \
        anderer Personen: Kläre, ob du diese Inhalte weitergeben darfst. Was Anthropic damit macht, regeln die \
        Bedingungen deines Anthropic-Kontos.
        """)

    static let contextChoices = [8_192, 16_384, 32_768, 65_536, 131_072]

    static func contextName(_ tokens: Int) -> String {
        switch tokens {
        case ..<16_384: String(localized: "Kompakt")
        case ..<32_768: String(localized: "Normal")
        case ..<65_536: String(localized: "Groß")
        case ..<131_072: String(localized: "Sehr groß")
        default: String(localized: "Maximal")
        }
    }
    private static let claudeKeyAccount = "anthropic-api-key"

    private var chats: [UUID: AssistantChat] = [:]
    /// The "Fragen" tab: questions about a folder or all meetings, without one meeting open.
    let libraryChat: AssistantChat

    init() {
        provider = AssistantProvider(rawValue: defaults.string(forKey: "assistantProvider") ?? "") ?? .apple
        ollamaURL = defaults.string(forKey: "assistantOllamaURL") ?? "http://localhost:11434"
        ollamaModel = defaults.string(forKey: "assistantOllamaModel") ?? ""
        localServerURL = defaults.string(forKey: "assistantLocalServerURL") ?? "http://localhost:1234/v1"
        localServerModel = defaults.string(forKey: "assistantLocalServerModel") ?? ""
        let context = defaults.integer(forKey: "assistantLocalContext")
        localContextTokens = context > 0 ? context : 16_384
        claudeModel = defaults.string(forKey: "assistantClaudeModel") ?? ClaudeModel.fallback.id
        claudeConsent = defaults.bool(forKey: "assistantClaudeConsent")
        hasClaudeKey = Keychain.read(account: Self.claudeKeyAccount) != nil
        libraryChat = AssistantChat(meetingID: nil)
    }

    /// Characters of meetings the chosen model reads per question.
    var materialBudget: Int {
        switch provider {
        case .apple: MaterialBudget.apple
        case .ollama, .localServer: MaterialBudget.local(contextTokens: localContextTokens)
        case .claude: MaterialBudget.claude
        }
    }

    /// About how many minutes of transcript fit into one question.
    var minutesPerQuestion: Int { materialBudget / MaterialBudget.charactersPerMinute }

    func chat(for meetingID: UUID) -> AssistantChat {
        if let chat = chats[meetingID] { return chat }
        let chat = AssistantChat(meetingID: meetingID)
        chats[meetingID] = chat
        return chat
    }

    // MARK: Claude key

    func setClaudeKey(_ key: String) {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        Keychain.write(trimmed.isEmpty ? nil : trimmed, account: Self.claudeKeyAccount)
        hasClaudeKey = Keychain.read(account: Self.claudeKeyAccount) != nil
        connection = .unknown
        trial = .idle
        if hasClaudeKey { Task { await checkConnection() } }
    }

    // MARK: Checks

    /// Asks the chosen model's server whether it is there. For Claude this sends the key to
    /// Anthropic (listing models, nothing from the meetings), so it only runs when asked.
    func checkConnection() async {
        let provider = provider
        connection = .checking
        let result: ConnectionState
        switch provider {
        case .apple:
            result = AppleSummaryEngine.isAvailable
                ? .ready(String(localized: "Bereit"))
                : .problem(String(localized: "Apple Intelligence ist \(AppleSummaryEngine.availabilityDescription). Einschalten unter Systemeinstellungen › Apple Intelligence & Siri."))
        case .ollama:
            await refreshModels()
            if let error = modelListError {
                result = .problem(error)
            } else {
                let count = ollamaModels.count
                if count == 0 {
                    result = .problem(String(localized: "Ollama läuft, hat aber noch kein Modell. Lade unten eines herunter."))
                } else {
                    result = .ready(count == 1 ? String(localized: "Verbunden · 1 Modell") : String(localized: "Verbunden · \(count) Modelle"))
                }
            }
        case .localServer:
            await refreshModels()
            if let error = modelListError {
                result = .problem(error)
            } else if localServerModels.isEmpty {
                result = .problem(String(localized: "Der Server läuft, bietet aber kein Modell an. Lade in LM Studio ein Modell."))
            } else {
                let count = localServerModels.count
                result = .ready(count == 1 ? String(localized: "Verbunden · 1 Modell") : String(localized: "Verbunden · \(count) Modelle"))
            }
        case .claude:
            if let key = Keychain.read(account: Self.claudeKeyAccount) {
                do {
                    try await ClaudeChatBackend.checkKey(key)
                    result = .ready(String(localized: "Schlüssel funktioniert"))
                } catch {
                    result = .problem(error.localizedDescription)
                }
            } else {
                result = .problem(String(localized: "Noch kein API-Schlüssel eingetragen."))
            }
        }
        // The user may have picked another model meanwhile.
        if provider == self.provider { connection = result }
    }

    /// Sends a short question without any meeting material and times the answer.
    func runTrial() async {
        trial = .running
        do {
            let backend = try makeBackend(requireConsent: false)
            let start = Date()
            var firstWord: Double?
            var text = ""
            let stream = backend.stream(
                instructions: "Reply with one short, friendly sentence that says you are ready to answer questions about meetings. Answer in \(Bundle.main.preferredLocalizations.first == "en" ? "English" : "German").",
                material: "",
                messages: [ChatMessage(role: .user, text: "Hallo!")])
            for try await piece in stream {
                if firstWord == nil { firstWord = Date().timeIntervalSince(start) }
                text += piece
            }
            let total = Date().timeIntervalSince(start)
            trial = .answered(text: AssistantChat.visibleText(text), firstWord: firstWord ?? total, total: total)
        } catch {
            trial = .failed(error.localizedDescription)
        }
    }

    // MARK: Backends

    /// Short name for the answer's caption, e.g. "Ollama · qwen3:8b".
    var modelDescription: String {
        switch provider {
        case .apple: "Apple Intelligence"
        case .ollama: ollamaModel.isEmpty ? "Ollama" : "Ollama · \(ollamaModel)"
        case .localServer: localServerModel.isEmpty ? String(localized: "Lokaler Server") : localServerModel
        case .claude: ClaudeModel.named(claudeModel).name
        }
    }

    /// `requireConsent: false` only for the settings' trial question, which sends nothing from the meetings.
    func makeBackend(requireConsent: Bool = true) throws -> ChatBackend {
        switch provider {
        case .apple:
            guard AppleSummaryEngine.isAvailable else {
                throw AssistantError.message(String(localized: "Apple Intelligence ist auf diesem Mac \(AppleSummaryEngine.availabilityDescription). Wähle unter Einstellungen › Assistent ein anderes Modell."))
            }
            return AppleChatBackend()
        case .ollama:
            guard let url = URL(string: ollamaURL.trimmingCharacters(in: .whitespaces)), url.scheme != nil else {
                throw AssistantError.message(String(localized: "Die Adresse von Ollama ist ungültig."))
            }
            guard !ollamaModel.isEmpty else {
                throw AssistantError.message(String(localized: "Wähle unter Einstellungen › Assistent ein Ollama-Modell."))
            }
            return OllamaChatBackend(baseURL: url, model: ollamaModel, contextTokens: localContextTokens)
        case .localServer:
            guard let url = URL(string: localServerURL.trimmingCharacters(in: .whitespaces)), url.scheme != nil else {
                throw AssistantError.message(String(localized: "Die Adresse des lokalen Servers ist ungültig."))
            }
            return OpenAICompatibleChatBackend(baseURL: url, model: localServerModel, contextTokens: localContextTokens)
        case .claude:
            guard let key = Keychain.read(account: Self.claudeKeyAccount) else {
                throw AssistantError.message(String(localized: "Trage unter Einstellungen › Assistent deinen API-Schlüssel für Claude ein."))
            }
            guard claudeConsent || !requireConsent else {
                throw AssistantError.message(String(localized: "Das Senden an Anthropic ist nicht erlaubt. Du kannst es unter Einstellungen › Assistent erlauben."))
            }
            return ClaudeChatBackend(apiKey: key, model: claudeModel)
        }
    }

    func refreshModels() async {
        modelListError = nil
        do {
            switch provider {
            case .ollama:
                guard let url = URL(string: ollamaURL) else { return }
                ollamaModels = try await OllamaChatBackend.models(at: url)
                if ollamaModel.isEmpty, let first = ollamaModels.first { ollamaModel = first.id }
            case .localServer:
                guard let url = URL(string: localServerURL) else { return }
                localServerModels = try await OpenAICompatibleChatBackend.models(at: url)
                if localServerModel.isEmpty, let first = localServerModels.first(where: { $0.loaded == true }) ?? localServerModels.first {
                    localServerModel = first.id
                }
            case .apple, .claude:
                break
            }
        } catch {
            modelListError = error.localizedDescription
        }
    }
}

/// The Claude API key, in the login keychain instead of the preferences.
enum Keychain {
    private static var service: String { Bundle.main.bundleIdentifier ?? "FennecNotes" }

    static func read(account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data, let value = String(data: data, encoding: .utf8), !value.isEmpty
        else { return nil }
        return value
    }

    /// `nil` deletes the entry.
    static func write(_ value: String?, account: String) {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(base as CFDictionary)
        guard let value, let data = value.data(using: .utf8) else { return }
        var add = base
        add[kSecValueData as String] = data
        add[kSecAttrLabel as String] = "FennecNotes – Claude API"
        SecItemAdd(add as CFDictionary, nil)
    }
}
