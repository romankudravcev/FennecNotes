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
        case .localServer: String(localized: "LM Studio & andere lokale Server")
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
}

struct ClaudeModel: Identifiable, Hashable {
    let id: String
    let name: String
    let note: String

    static let all: [ClaudeModel] = [
        ClaudeModel(id: "claude-opus-5-5", name: "Claude Opus 5.5", note: String(localized: "beste Antworten")),
        ClaudeModel(id: "claude-sonnet-5-5", name: "Claude Sonnet 5.5", note: String(localized: "schneller, günstiger")),
        ClaudeModel(id: "claude-haiku-5-5", name: "Claude Haiku 5.5", note: String(localized: "am schnellsten und günstigsten")),
    ]
    static let fallback = all[0]

    static func named(_ id: String) -> ClaudeModel { all.first { $0.id == id } ?? fallback }
}

/// Settings for the question chat and one chat per open meeting (kept while the app runs).
@MainActor
final class AssistantStore: ObservableObject {
    private let defaults = UserDefaults.standard

    @Published var provider: AssistantProvider {
        didSet { defaults.set(provider.rawValue, forKey: "assistantProvider") }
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
    @Published private(set) var ollamaModels: [String] = []
    @Published private(set) var localServerModels: [String] = []
    @Published private(set) var modelListError: String?

    /// Told before the first question goes to Claude, and in the settings.
    static let claudeTransferNotice = String(localized: """
        Für die Antwort schickt FennecNotes deine Frage und passende Ausschnitte aus Transkripten, Notizen und \
        Zusammenfassungen über deinen API-Schlüssel an Anthropic, PBC (USA). Darin stehen oft Namen und Aussagen \
        anderer Personen: Kläre, ob du diese Inhalte weitergeben darfst. Was Anthropic damit macht, regeln die \
        Bedingungen deines Anthropic-Kontos.
        """)

    static let contextChoices = [8_192, 16_384, 32_768, 65_536, 131_072]
    private static let claudeKeyAccount = "anthropic-api-key"

    private var chats: [UUID: AssistantChat] = [:]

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
    }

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

    func makeBackend() throws -> ChatBackend {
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
            guard claudeConsent else {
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
                if ollamaModel.isEmpty, let first = ollamaModels.first { ollamaModel = first }
            case .localServer:
                guard let url = URL(string: localServerURL) else { return }
                localServerModels = try await OpenAICompatibleChatBackend.models(at: url)
                if localServerModel.isEmpty, let first = localServerModels.first { localServerModel = first }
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
