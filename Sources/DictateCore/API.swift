import Foundation

// MARK: - Cleanup through an HTTP API: the requests to send and the answers to read. No networking here.

/// The services the "API key or local model" provider can talk to.
public enum APIService: String, Codable, CaseIterable, Sendable {
    case openai, anthropic, gemini, openrouter, ollama, lmstudio, custom

    public var label: String {
        switch self {
        case .openai: return "OpenAI"
        case .anthropic: return "Anthropic"
        case .gemini: return "Google Gemini"
        case .openrouter: return "OpenRouter"
        case .ollama: return "Ollama (on this Mac)"
        case .lmstudio: return "LM Studio (on this Mac)"
        case .custom: return "Other (OpenAI-compatible)"
        }
    }

    /// `label`, but for Ollama and LM Studio at an address that isn't this Mac (`APIConfig.remoteHost`): where it really is.
    public func label(remoteHost host: String?) -> String {
        guard let host, self == .ollama || self == .lmstudio else { return label }
        return "\(self == .ollama ? "Ollama" : "LM Studio") at \(host)"
    }

    /// "" = none: the user types it.
    public var defaultBaseURL: String {
        switch self {
        case .openai: return "https://api.openai.com/v1"
        case .anthropic: return "https://api.anthropic.com/v1"
        case .gemini: return "https://generativelanguage.googleapis.com/v1beta/openai"
        case .openrouter: return "https://openrouter.ai/api/v1"
        case .ollama: return "http://localhost:11434/v1"
        case .lmstudio: return "http://localhost:1234/v1"
        case .custom: return ""
        }
    }

    /// Ollama and LM Studio take no key; Other takes one if the server wants it.
    public var needsKey: Bool { self == .openai || self == .anthropic || self == .gemini || self == .openrouter }
    public var showsKey: Bool { self != .ollama && self != .lmstudio }
    /// Where the server address is shown: the local servers (a custom port) and Other.
    public var showsAddress: Bool { self == .ollama || self == .lmstudio || self == .custom }
    public var isAnthropic: Bool { self == .anthropic }

    /// The service a pasted key belongs to, from its prefix; nil when the prefix says nothing (ask the user).
    public static func detect(key: String) -> APIService? {
        let k = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if k.hasPrefix("sk-ant-") { return .anthropic }
        if k.hasPrefix("sk-or-") { return .openrouter }
        if k.hasPrefix("AIza") { return .gemini }
        return k.hasPrefix("sk-") ? .openai : nil
    }

    /// A cheap, fast model among the ids the server listed, for the first run; nil when none fits (Anthropic
    /// has its own recommended model, the others no rule).
    public func defaultModel(from ids: [String]) -> String? {
        func best(_ prefix: String, contains: String, not: [String]) -> String? {
            ids.filter { id in id.hasPrefix(prefix) && (contains.isEmpty || id.contains(contains)) && !not.contains(where: id.contains) }.max()
        }
        let mini = ["audio", "realtime", "transcribe", "tts", "search", "image", "codex"]
        switch self {
        case .openai: return best("gpt-", contains: "mini", not: mini)
        case .gemini: return best("", contains: "flash", not: ["image", "tts", "live", "audio", "embedding", "exp"])
        case .openrouter: return best("anthropic/claude-haiku", contains: "", not: []) ?? best("openai/gpt-", contains: "mini", not: mini)
        default: return nil
        }
    }
}

/// What is missing before the API can be used.
public enum APIProblem: Equatable, Sendable { case address, key, model }

/// The settings and key one API call needs.
public struct APIConfig: Equatable, Sendable {
    public var service: APIService
    public var baseURL: String // as set: "" = the service's default
    public var model: String // as set: "" = the recommended Claude model for Anthropic
    public var key: String

    public init(service: APIService, baseURL: String, model: String, key: String) {
        self.service = service; self.baseURL = baseURL; self.model = model; self.key = key
    }

    public init(_ s: Settings, key: String) { self.init(service: s.apiService, baseURL: s.apiBaseURL, model: s.apiModel, key: key) }

    private var trimmedKey: String { key.trimmingCharacters(in: .whitespacesAndNewlines) }

    public var resolvedModel: String {
        let m = model.trimmingCharacters(in: .whitespacesAndNewlines)
        return m.isEmpty && service.isAnthropic ? ModelCatalog.recommendedModel(.claude) : m
    }

    /// The address without a trailing slash; nil if it isn't a http(s) address with a host.
    public var base: URL? {
        // A typed address only counts where its field is shown: a key never goes to another service's address.
        var t = service.showsAddress ? baseURL.trimmingCharacters(in: .whitespacesAndNewlines) : ""
        if t.isEmpty { t = service.defaultBaseURL }
        while t.hasSuffix("/") { t.removeLast() }
        guard let u = URL(string: t), ["http", "https"].contains(u.scheme?.lowercased()), u.host?.isEmpty == false else { return nil }
        return u
    }

    /// The server's host when it isn't this Mac (not localhost, 127.0.0.1 or ::1); nil for this Mac or no address.
    public var remoteHost: String? {
        guard let host = base?.host?.lowercased(), !["localhost", "127.0.0.1", "::1", "[::1]"].contains(host) else { return nil }
        return host
    }

    public var problem: APIProblem? {
        if base == nil { return .address }
        if service.needsKey && trimmedKey.isEmpty { return .key }
        if resolvedModel.isEmpty { return .model }
        return nil
    }

    public var isReady: Bool { problem == nil }

    // MARK: Requests

    private func request(_ path: String, body: [String: Any]?) -> URLRequest? {
        guard let base else { return nil }
        var r = URLRequest(url: base.appendingPathComponent(path))
        if let body {
            guard let data = try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys]) else { return nil }
            r.httpMethod = "POST"
            r.httpBody = data
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        } else {
            r.httpMethod = "GET"
        }
        if service.isAnthropic {
            r.setValue(trimmedKey, forHTTPHeaderField: "x-api-key")
            r.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
        } else if !trimmedKey.isEmpty {
            r.setValue("Bearer \(trimmedKey)", forHTTPHeaderField: "Authorization")
        }
        return r
    }

    /// One system prompt and one user message. `effort` is the app's effort setting (Anthropic only).
    public func chatRequest(system: String, user: String, effort: String) -> URLRequest? {
        if service.isAnthropic {
            var body: [String: Any] = ["model": resolvedModel, "max_tokens": 16000, "system": system,
                                       "messages": [["role": "user", "content": user]]]
            if ["low", "medium", "high", "xhigh", "max"].contains(effort) { body["output_config"] = ["effort": effort] }
            return request("messages", body: body)
        }
        return request("chat/completions", body: ["model": resolvedModel, "stream": false, "messages": [
            ["role": "system", "content": system], ["role": "user", "content": user]]])
    }

    public func modelsRequest() -> URLRequest? { request("models", body: nil) }

    // MARK: Answers

    /// The cleaned text from a chat response. Failures carry a status code or a kind, never body text.
    public func answer(status: Int, body: Data) -> Result<String, APIFailure> {
        guard (200..<300).contains(status) else { return .failure(.httpStatus(status)) }
        guard let j = try? JSONSerialization.jsonObject(with: body) as? [String: Any] else { return .failure(.badResponse) }
        let text: String?
        if service.isAnthropic {
            if j["stop_reason"] as? String == "refusal" { return .failure(.refused) }
            if j["stop_reason"] as? String == "max_tokens" { return .failure(.truncated) }
            let blocks = (j["content"] as? [[String: Any]] ?? []).filter { $0["type"] as? String == "text" }
            text = blocks.compactMap { $0["text"] as? String }.joined()
        } else {
            let choice = (j["choices"] as? [[String: Any]])?.first
            if choice?["finish_reason"] as? String == "length" { return .failure(.truncated) } // half an answer is worse than none
            let message = choice?["message"] as? [String: Any]
            text = message?["content"] as? String
        }
        guard let t = AnswerText.clean(text, stripThinking: true) else { return .failure(.emptyAnswer) }
        return .success(t)
    }

    /// The model ids from a `/models` response, sorted; nil on a failure.
    public static func models(status: Int, body: Data) -> [String]? {
        guard (200..<300).contains(status),
              let j = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              let data = j["data"] as? [[String: Any]] else { return nil }
        // Gemini lists "models/gemini-…" but takes "gemini-…".
        return data.compactMap { ($0["id"] as? String).map { $0.hasPrefix("models/") ? String($0.dropFirst(7)) : $0 } }.sorted()
    }
}

public enum APIFailure: Error, Equatable, Sendable {
    case httpStatus(Int), refused, truncated, emptyAnswer, badResponse
}

/// What every provider's answer goes through.
public enum AnswerText {
    /// Without `<transcript>` tags wrapping the whole answer (and a `<think>…</think>` block, closed or not, at its very
    /// start, which local reasoning models write when `stripThinking`), trimmed; nil if nothing is left. Tags
    /// elsewhere are the answer's own words ("Wrap it in <think> tags").
    public static func clean(_ text: String?, stripThinking: Bool = false) -> String? {
        var t = text ?? ""
        if stripThinking { t = t.replacingOccurrences(of: "(?s)\\A\\s*<think>.*?(</think>|\\z)", with: "", options: .regularExpression) }
        t = t.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.hasPrefix("<transcript>"), t.hasSuffix("</transcript>") { t = String(t.dropFirst(12).dropLast(13)).trimmingCharacters(in: .whitespacesAndNewlines) }
        return t.isEmpty ? nil : t
    }
}
