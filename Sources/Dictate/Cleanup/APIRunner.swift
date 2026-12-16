import DictateCore
import Foundation
import Security

// MARK: - Cleanup through an HTTP API (the `.api` provider)
// The requests and answers are in DictateCore (`APIConfig`). This only sends them. Nothing a server returns
// and no key or address reaches the log: only failure kinds, status codes, timings and lengths.

/// The API keys, one per service, in the login Keychain. Never in settings.json.
enum Keychain {
    private static let service = "dev.karimarafa.dictate.api-key"
    private static let lock = NSLock()
    private static var cache: [String: String] = [:] // Keychain reads are slow, and views ask often

    private static func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }

    /// "" if there is none.
    static func get(_ account: String) -> String {
        if let c = lock.withLock({ cache[account] }) { return c }
        var q = query(account)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &out)
        let key = (out as? Data).map { String(decoding: $0, as: UTF8.self) } ?? ""
        if status != errSecSuccess && status != errSecItemNotFound { log("keychain read: status \(status)") }
        if status == errSecSuccess || status == errSecItemNotFound { lock.withLock { cache[account] = key } } // not a failed read
        return key
    }

    /// "" deletes it.
    static func set(_ key: String, account: String) {
        let value = key.trimmingCharacters(in: .whitespacesAndNewlines)
        let status: OSStatus
        if value.isEmpty {
            status = SecItemDelete(query(account) as CFDictionary)
        } else {
            let update = SecItemUpdate(query(account) as CFDictionary, [kSecValueData as String: Data(value.utf8)] as CFDictionary)
            status = update == errSecItemNotFound
                ? SecItemAdd(query(account).merging([kSecValueData as String: Data(value.utf8)]) { $1 } as CFDictionary, nil)
                : update
        }
        if status != errSecSuccess && status != errSecItemNotFound { log("keychain write: status \(status)"); return }
        lock.withLock { cache[account] = value }
    }
}

extension Keychain {
    /// Removes every key Dictate saved.
    static func deleteAll() { for s in APIService.allCases { set("", account: s.rawValue) } }
}

enum APIRunner {
    /// The same 20 s as the CLIs; 60 s for a model on this Mac, which may have to load first.
    /// Ephemeral: nothing cached or stored.
    private static let session = makeSession(WarmCLI.timeout), localSession = makeSession(60)
    private static func makeSession(_ limit: TimeInterval) -> URLSession {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = limit
        c.timeoutIntervalForResource = limit
        return URLSession(configuration: c)
    }

    /// Answers a redirect with itself: a key is never forwarded to another address.
    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ s: URLSession, task: URLSessionTask, willPerformHTTPRedirection r: HTTPURLResponse,
                        newRequest: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
    }

    private static let jobs = Jobs()
    private final class Jobs: @unchecked Sendable {
        private let lock = NSLock()
        private var tasks: [UUID: Task<String, Error>] = [:]
        func set(_ id: UUID, _ t: Task<String, Error>?) { lock.withLock { tasks[id] = t } }
        func cancel(_ id: UUID) { lock.withLock { tasks[id] }?.cancel() }
    }

    /// The API settings with the saved key.
    static func config(_ s: Settings) -> APIConfig { APIConfig(s, key: Keychain.get(s.apiService.rawValue)) }

    /// Stops that dictation's request; its `run` throws `cancelled` at once. A no-op if none is running.
    static func cancel(jobID: UUID) { jobs.cancel(jobID) }

    /// Cleans one message. Throws after at most 20 s; cancelling the calling task, or `cancel(jobID:)`, stops it.
    static func run(_ c: APIConfig, system: String, message: String, effort: Effort, jobID: UUID? = nil) async throws -> String {
        guard c.isReady else { throw WarmCLI.Failure.notConfigured }
        guard let request = c.chatRequest(system: system, user: message, effort: effort.rawValue) else { throw WarmCLI.Failure.notConfigured }
        let task = Task { () throws -> String in
            let (status, body) = try await send(request, local: !c.service.needsKey)
            switch c.answer(status: status, body: body) {
            case .success(let text): return text
            case .failure(.httpStatus(let code)): throw WarmCLI.Failure.httpStatus(code)
            case .failure(.refused): throw WarmCLI.Failure.refused
            case .failure(.emptyAnswer), .failure(.truncated): throw WarmCLI.Failure.emptyAnswer
            case .failure(.badResponse): throw WarmCLI.Failure.noAnswer(exitCode: 0)
            }
        }
        if let jobID { jobs.set(jobID, task) }
        defer { if let jobID { jobs.set(jobID, nil) } }
        return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
    }

    /// The model ids the server lists; [] if it can't be asked or says no.
    static func models(_ c: APIConfig) async -> [String] {
        guard let request = c.modelsRequest(), let (status, body) = try? await send(request, local: !c.service.needsKey) else { return [] }
        return APIConfig.models(status: status, body: body) ?? []
    }

    private static func send(_ request: URLRequest, local: Bool) async throws -> (Int, Data) {
        do {
            let (data, response) = try await (local ? localSession : session).data(for: request, delegate: NoRedirect())
            return ((response as? HTTPURLResponse)?.statusCode ?? 0, data)
        } catch let e as URLError {
            switch e.code {
            case .timedOut: throw WarmCLI.Failure.timedOut
            case .cancelled: throw WarmCLI.Failure.cancelled
            case .appTransportSecurityRequiresSecureConnection: throw WarmCLI.Failure.insecure
            default: throw WarmCLI.Failure.unreachable
            }
        }
    }
}

extension Settings {
    /// Why the chosen provider can't run now, as a line for the UI; nil when it can.
    var providerProblem: String? {
        switch provider {
        case .claude, .codex:
            return WarmCLI.locate(provider.rawValue) != nil ? nil
                : "\(provider == .claude ? "Claude Code" : "Codex") isn't installed. Choose another option below, or install it."
        case .api:
            switch APIRunner.config(self).problem {
            case nil: return nil
            case .address?: return "Enter the server address below."
            case .key?: return "Add your API key below."
            case .model?: return "Choose a model below."
            }
        }
    }
}
