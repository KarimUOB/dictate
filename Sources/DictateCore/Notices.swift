import Foundation

/// Why an AI call (clean-up, edit, translate, or a Test button) failed, in words a person can act on.
/// Built from a status code or the CLI's error text; nil when nothing plain can be said.
public enum AIReason: Equatable, Sendable {
    case keyRejected, notSignedIn(tool: String), outOfCredit, modelNotFound, timedOut, unreachable(local: Bool)
    case notInstalled(tool: String), needsHTTPS, serverError(Int)

    /// An API or CLI HTTP status: 401/403 key, 402/429 credit or rate, 404 model, anything else as its number.
    public static func http(_ status: Int) -> AIReason? {
        switch status {
        case 401, 403: return .keyRejected
        case 402, 429: return .outOfCredit
        case 404: return .modelNotFound
        default: return (200..<300).contains(status) ? nil : .serverError(status)
        }
    }

    /// A CLI's error text ("... status 401"): its auth failure, or a model it won't run.
    public static func cli(_ detail: String?, tool: String) -> AIReason? {
        if detail == "model not supported" { return .modelNotFound } // Codex: not on the signed-in ChatGPT plan
        if detail == "usage limit" { return .outOfCredit } // Codex: the plan's usage or rate limit
        guard let d = detail?.lowercased(), d.contains("status 401") || d.contains("status 403")
                || ["not logged in", "/login", "invalid api key", "authentication_error", "unauthorized"].contains(where: d.contains) else { return nil }
        return .notSignedIn(tool: tool)
    }

    /// Whether a CLI is signed in, from its status command's exit code and output; nil when that can't be told.
    /// `claude auth status` prints JSON with `"loggedIn"`; `codex login status` exits 0 or prints "Not logged in".
    public static func signedIn(_ provider: Provider, exitCode: Int32, output: String) -> Bool? {
        switch provider {
        case .claude:
            // Not parsed as JSON: a warning line can come before it.
            guard let m = output.range(of: #""loggedIn"\s*:\s*(true|false)"#, options: .regularExpression) else { return nil }
            return output[m].hasSuffix("true")
        case .codex:
            if output.lowercased().contains("not logged in") { return false }
            return exitCode == 0 ? true : nil
        case .api: return nil
        }
    }

    /// For a Test button: a sentence.
    public var testWords: String {
        switch self {
        case .keyRejected: return "Key rejected"
        case .notSignedIn(let tool): return "Not signed in to \(tool)"
        case .outOfCredit: return "Too many requests or out of credit"
        case .modelNotFound: return "This model isn't available to you. Choose another"
        case .timedOut: return "Timed out"
        case .unreachable(let local): return "Can't reach the server" + (local ? ". Is it running?" : "")
        case .notInstalled(let tool): return "\(tool) isn't installed"
        case .needsHTTPS: return "macOS only allows http for addresses on this Mac or your network. Use https"
        case .serverError(let code): return "The server answered with error \(code)"
        }
    }

    /// For the pill: a few words in brackets after what failed.
    public var pillWords: String {
        switch self {
        case .keyRejected: return "key rejected"
        case .notSignedIn: return "not signed in"
        case .outOfCredit: return "out of credit or rate limited"
        case .modelNotFound: return "model not available"
        case .timedOut: return "timed out"
        case .unreachable: return "can't reach the server"
        case .notInstalled: return "not installed"
        case .needsHTTPS: return "the address needs https"
        case .serverError(let code): return "server error \(code)"
        }
    }

    /// "Couldn't edit that (timed out)": `head`, the reason if there is one, then `tail`. Fixed strings only.
    public static func notice(_ head: String, _ reason: AIReason?, tail: String = "") -> String {
        head + (reason.map { " (\($0.pillWords))" } ?? "") + tail
    }
}

/// The 🌐 key (fn) also does something in macOS unless "Press 🌐 key to" is Do Nothing.
public enum GlobeKey {
    /// `usageType`: `AppleFnUsageType` from com.apple.HIToolbox; 0 = Do Nothing. Unset is macOS's default,
    /// which is not Do Nothing. Only matters when a shortcut uses fn.
    public static func conflicts(usageType: Int?, usesFn: Bool) -> Bool {
        usesFn && usageType != 0
    }
}
