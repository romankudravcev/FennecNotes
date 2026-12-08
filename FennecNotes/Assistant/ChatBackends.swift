import Foundation
import FoundationModels

struct ChatMessage: Sendable {
    enum Role: String, Sendable { case user, assistant }
    var role: Role
    var text: String
}

enum AssistantError: LocalizedError {
    case message(String)
    /// The material didn't fit into the model's context; try again with less.
    case contextTooLarge

    var errorDescription: String? {
        switch self {
        case .message(let text): text
        case .contextTooLarge: String(localized: "Die Frage passt mit den Ausschnitten nicht in das Kontextfenster des Modells.")
        }
    }
}

/// How much meeting material each kind of model reads per question, in characters.
enum MaterialBudget {
    static let apple = 6_000
    static let claude = 240_000
    /// About 2.5 characters per token for German and English, minus room for instructions, conversation and answer.
    static func local(contextTokens: Int) -> Int { max(3_000, (contextTokens - 3_000) * 5 / 2) }
    /// One minute of transcript: about 120 words plus timestamps and speaker names.
    static let charactersPerMinute = 1_000
}

/// A model a local server offers, with what it tells about it.
struct LocalModel: Identifiable, Hashable, Sendable {
    var id: String
    var sizeBytes: Int64?
    var parameterSize: String?
    var quantization: String?
    var family: String?
    /// LM Studio: whether the model is in memory right now.
    var loaded: Bool?
    /// LM Studio: the longest context the model supports.
    var maxContext: Int?
}

/// A language model that answers with streamed text.
protocol ChatBackend: Sendable {
    /// Characters of meeting material that fit next to the instructions, the conversation and the answer.
    var materialBudget: Int { get }
    /// Earlier questions and answers sent along with a new question.
    var historyTurns: Int { get }
    /// `instructions` are ours; `material` comes from transcripts and notes and is treated as data.
    /// `messages` ends with the new question.
    func stream(instructions: String, material: String, messages: [ChatMessage]) -> AsyncThrowingStream<String, Error>
}

// MARK: Apple Intelligence (on device)

/// Apple's on-device model. Its context window is small (about 4,000 tokens for everything),
/// so only a handful of excerpts fit in and the conversation is cut short.
struct AppleChatBackend: ChatBackend {
    var materialBudget: Int { MaterialBudget.apple }
    var historyTurns: Int { 2 }

    func stream(instructions: String, material: String, messages: [ChatMessage]) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let session = LanguageModelSession(instructions: instructions)
                    var prompt = "Meeting material:\n\(material)\n\n"
                    let earlier = messages.dropLast()
                    if !earlier.isEmpty {
                        prompt += "Conversation so far:\n" + earlier.map {
                            ($0.role == .user ? "Question: " : "Answer: ") + String($0.text.prefix(500))
                        }.joined(separator: "\n") + "\n\n"
                    }
                    prompt += "Question: \(messages.last?.text ?? "")"
                    let response = try await session.respond(to: prompt)
                    continuation.yield(response.content)
                    continuation.finish()
                } catch let error as LanguageModelSession.GenerationError {
                    switch error {
                    case .exceededContextWindowSize:
                        continuation.finish(throwing: AssistantError.contextTooLarge)
                    case .guardrailViolation:
                        continuation.finish(throwing: AssistantError.message(String(localized: "Apple Intelligence hat die Antwort wegen seiner Schutzfilter abgelehnt. Formuliere die Frage anders oder wähle ein anderes Modell.")))
                    default:
                        continuation.finish(throwing: error)
                    }
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

// MARK: Ollama (local)

/// Ollama's own API, so the context length can be set (its default is too small for transcripts).
struct OllamaChatBackend: ChatBackend {
    let baseURL: URL
    let model: String
    let contextTokens: Int

    var materialBudget: Int { MaterialBudget.local(contextTokens: contextTokens) }
    var historyTurns: Int { 6 }

    func stream(instructions: String, material: String, messages: [ChatMessage]) -> AsyncThrowingStream<String, Error> {
        var request = URLRequest(url: baseURL.appending(path: "api/chat"))
        request.httpMethod = "POST"
        request.timeoutInterval = 300
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let chat: [[String: String]] = [["role": "system", "content": instructions + "\n\n" + material]]
            + messages.map { ["role": $0.role.rawValue, "content": $0.text] }
        let body: [String: Any] = [
            "model": model,
            "stream": true,
            "options": ["num_ctx": contextTokens],
            "messages": chat,
        ]
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        let server = baseURL.absoluteString
        return HTTPLines.stream(request, unreachable: String(localized: "Ollama antwortet nicht unter \(server). Läuft Ollama?")) { line in
            guard let json = JSONLine(line) else { return nil }
            if let error = json["error"] as? String { throw AssistantError.message("Ollama: \(error)") }
            return (json["message"] as? [String: Any])?["content"] as? String
        }
    }

    static func models(at baseURL: URL) async throws -> [LocalModel] {
        let url = baseURL.appending(path: "api/tags")
        let data = try await HTTPLines.get(url, unreachable: String(localized: "Ollama antwortet nicht unter \(baseURL.absoluteString). Läuft Ollama?"))
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let models = json?["models"] as? [[String: Any]] ?? []
        return models.compactMap { entry -> LocalModel? in
            guard let name = entry["name"] as? String else { return nil }
            let details = entry["details"] as? [String: Any]
            return LocalModel(id: name,
                              sizeBytes: (entry["size"] as? NSNumber)?.int64Value,
                              parameterSize: details?["parameter_size"] as? String,
                              quantization: details?["quantization_level"] as? String,
                              family: details?["family"] as? String)
        }
        .sorted { $0.id < $1.id }
    }

    /// "0.12.3", or nil when Ollama doesn't answer.
    static func version(at baseURL: URL) async -> String? {
        guard let data = try? await HTTPLines.get(baseURL.appending(path: "api/version"), unreachable: ""),
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        return json["version"] as? String
    }
}

// MARK: LM Studio, llama.cpp, Jan, mlx-lm … (local, OpenAI-style API)

struct OpenAICompatibleChatBackend: ChatBackend {
    let baseURL: URL
    let model: String
    let contextTokens: Int

    var materialBudget: Int { MaterialBudget.local(contextTokens: contextTokens) }
    var historyTurns: Int { 6 }

    func stream(instructions: String, material: String, messages: [ChatMessage]) -> AsyncThrowingStream<String, Error> {
        var request = URLRequest(url: baseURL.appending(path: "chat/completions"))
        request.httpMethod = "POST"
        request.timeoutInterval = 300
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let chat: [[String: String]] = [["role": "system", "content": instructions + "\n\n" + material]]
            + messages.map { ["role": $0.role.rawValue, "content": $0.text] }
        var body: [String: Any] = [
            "stream": true,
            "messages": chat,
        ]
        // Without a name, servers that have one model loaded use that one.
        if !model.isEmpty { body["model"] = model }
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        let server = baseURL.absoluteString
        return HTTPLines.stream(request, unreachable: String(localized: "Kein Server unter \(server). Ist der Server in LM Studio gestartet?")) { line in
            guard line.hasPrefix("data:") else { return nil }
            let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
            guard payload != "[DONE]", let json = JSONLine(payload) else { return nil }
            if let error = json["error"] as? [String: Any] {
                throw AssistantError.message(error["message"] as? String ?? String(localized: "Der lokale Server meldet einen Fehler."))
            }
            let choice = (json["choices"] as? [[String: Any]])?.first
            return (choice?["delta"] as? [String: Any])?["content"] as? String
        }
    }

    /// LM Studio tells more (loaded or not, context, quantisation) under /api/v0; other servers only list names.
    static func models(at baseURL: URL) async throws -> [LocalModel] {
        var root = baseURL.absoluteString
        if root.hasSuffix("/") { root.removeLast() }
        if root.hasSuffix("/v1") { root.removeLast(3) }
        if let lmStudio = URL(string: root + "/api/v0/models"),
           let data = try? await HTTPLines.get(lmStudio, unreachable: ""),
           let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
           let entries = json["data"] as? [[String: Any]] {
            return entries.compactMap { entry -> LocalModel? in
                guard let id = entry["id"] as? String, entry["type"] as? String != "embeddings" else { return nil }
                return LocalModel(id: id,
                                  quantization: entry["quantization"] as? String,
                                  family: entry["arch"] as? String,
                                  loaded: (entry["state"] as? String).map { $0 == "loaded" },
                                  maxContext: (entry["max_context_length"] as? NSNumber)?.intValue)
            }
            .sorted { $0.id < $1.id }
        }
        let data = try await HTTPLines.get(baseURL.appending(path: "models"),
                                           unreachable: String(localized: "Kein Server unter \(baseURL.absoluteString). Ist der Server in LM Studio gestartet?"))
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let models = json?["data"] as? [[String: Any]] ?? []
        return models.compactMap { ($0["id"] as? String).map { LocalModel(id: $0) } }.sorted { $0.id < $1.id }
    }
}

// MARK: Claude (Anthropic, cloud)

/// The Claude Messages API over HTTPS with the user's own API key. There is no official Swift SDK,
/// so this talks to the REST endpoint directly and reads the server-sent events.
struct ClaudeChatBackend: ChatBackend {
    let apiKey: String
    let model: String

    /// Claude's window (1M tokens) takes whole transcripts. The cap keeps a question across the
    /// whole library to roughly 60–70k tokens, so it stays affordable.
    var materialBudget: Int { MaterialBudget.claude }
    var historyTurns: Int { 10 }

    /// Checks the key by listing the models (free, sends nothing from the meetings).
    static func checkKey(_ key: String) async throws {
        var request = URLRequest(url: URL(string: "https://api.anthropic.com/v1/models")!)
        request.setValue(key, forHTTPHeaderField: "x-api-key")
        request.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
        _ = try await HTTPLines.get(request, unreachable: String(localized: "Claude ist nicht erreichbar. Besteht eine Internetverbindung?"))
    }

    func stream(instructions: String, material: String, messages: [ChatMessage]) -> AsyncThrowingStream<String, Error> {
        var request = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 300
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")

        let system: [[String: String]] = [
            ["type": "text", "text": instructions],
            ["type": "text", "text": "<meeting_material>\n\(material)\n</meeting_material>"],
        ]
        let chat: [[String: String]] = messages.map { ["role": $0.role.rawValue, "content": $0.text] }
        var body: [String: Any] = [
            "model": model,
            "max_tokens": 64_000,
            "stream": true,
            // A short chat answer doesn't need deep reasoning.
            "output_config": ["effort": "medium"],
            // Instructions and material stay the same for follow-up questions: cached, they cost a fraction.
            "cache_control": ["type": "ephemeral"],
            "system": system,
            "messages": chat,
        ]
        // If a safety filter declines, Anthropic answers with a suitable fallback model instead.
        // Not offered for Haiku.
        if !model.contains("haiku") {
            request.setValue("server-side-fallback-2026-07-01", forHTTPHeaderField: "anthropic-beta")
            body["fallbacks"] = "default"
        }
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)

        return HTTPLines.stream(request, unreachable: String(localized: "Claude ist nicht erreichbar. Besteht eine Internetverbindung?")) { line in
            guard line.hasPrefix("data:"), let json = JSONLine(String(line.dropFirst(5))) else { return nil }
            switch (json["type"] as? String) ?? "" {
            case "content_block_delta":
                let delta = json["delta"] as? [String: Any]
                return delta?["type"] as? String == "text_delta" ? delta?["text"] as? String : nil
            case "message_delta":
                if (json["delta"] as? [String: Any])?["stop_reason"] as? String == "refusal" {
                    throw AssistantError.message(String(localized: "Claude hat diese Frage abgelehnt."))
                }
                return nil
            case "error":
                let error = json["error"] as? [String: Any]
                throw AssistantError.message("Claude: \(error?["message"] as? String ?? String(localized: "unbekannter Fehler"))")
            default:
                return nil
            }
        }
    }
}

// MARK: HTTP helpers

private func JSONLine(_ text: String) -> [String: Any]? {
    guard let data = text.trimmingCharacters(in: .whitespaces).data(using: .utf8) else { return nil }
    return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
}

private enum HTTPLines {
    /// Sends the request and turns each line of the response into text with `parse` (nil skips the line).
    static func stream(_ request: URLRequest, unreachable: String,
                       parse: @escaping @Sendable (String) throws -> String?) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let (bytes, response) = try await URLSession.shared.bytes(for: request)
                    try await check(response, bytes: bytes)
                    for try await line in bytes.lines {
                        if let text = try parse(line), !text.isEmpty { continuation.yield(text) }
                    }
                    continuation.finish()
                } catch let error as URLError where error.code != .cancelled {
                    continuation.finish(throwing: Self.describe(error, unreachable: unreachable))
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    static func get(_ url: URL, unreachable: String) async throws -> Data {
        try await get(URLRequest(url: url), unreachable: unreachable)
    }

    static func get(_ request: URLRequest, unreachable: String) async throws -> Data {
        var request = request
        request.timeoutInterval = 10
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                switch http.statusCode {
                case 401, 403:
                    throw AssistantError.message(String(localized: "Der API-Schlüssel wurde abgelehnt. Prüfe ihn unter Einstellungen › Assistent."))
                default:
                    throw AssistantError.message(String(localized: "Der Server antwortet mit Fehler \(http.statusCode)."))
                }
            }
            return data
        } catch let error as URLError {
            throw describe(error, unreachable: unreachable)
        }
    }

    /// Turns an error status into a readable message, with the server's own explanation if it sent one.
    private static func check(_ response: URLResponse, bytes: URLSession.AsyncBytes) async throws {
        guard let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) else { return }
        var body = ""
        for try await line in bytes.lines {
            body += line
            if body.count > 4_000 { break }
        }
        let json = JSONLine(body)
        let detail = (json?["error"] as? [String: Any])?["message"] as? String ?? json?["error"] as? String
        switch http.statusCode {
        case 401, 403:
            throw AssistantError.message(String(localized: "Der API-Schlüssel wurde abgelehnt. Prüfe ihn unter Einstellungen › Assistent."))
        case 429:
            throw AssistantError.message(String(localized: "Zu viele Anfragen oder Guthaben aufgebraucht. Versuch es gleich noch einmal."))
        default:
            throw AssistantError.message(detail ?? String(localized: "Der Server antwortet mit Fehler \(http.statusCode)."))
        }
    }

    private static func describe(_ error: URLError, unreachable: String) -> Error {
        switch error.code {
        case .cannotConnectToHost, .cannotFindHost, .notConnectedToInternet, .networkConnectionLost, .timedOut:
            AssistantError.message(unreachable)
        default:
            error
        }
    }
}
