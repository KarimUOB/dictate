import CryptoKit
import DictateCore
import Foundation

// MARK: - Cleanup through the user's own `claude` or `codex` login
// Claude: one idle `claude -p` waits for input. Each cleanup uses it once (fresh context, no bleed between
// dictations), then it ends and the next one starts at once. Codex: one long-lived `codex app-server`
// (`CodexServer`) takes every cleanup. If it can't be used (an older Codex, a changed protocol) and has never
// answered, cleanups go through one `codex exec` each instead, which reads its whole prompt from stdin.
// Nothing a CLI prints reaches the log: only failure kinds, exit codes, timings and lengths.

/// The login shell's PATH: GUI apps don't get it, and CLIs installed with npm, nvm or bun live there.
enum LoginShell {
    private static let lock = NSLock()
    private static var captured = ""
    static var path: String { lock.withLock { captured } }

    /// Runs `/bin/zsh -lc 'echo $PATH'` and keeps its last line. Gives up after 2 s. Call once at launch,
    /// off the main thread.
    static func capturePATH() {
        final class Output: @unchecked Sendable { var data = Data() }
        let p = Process(), pipe = Pipe(), output = Output(), done = DispatchSemaphore(value: 0)
        p.executableURL = URL(fileURLWithPath: "/bin/zsh")
        p.arguments = ["-lc", "echo $PATH"]
        p.standardInput = FileHandle.nullDevice; p.standardOutput = pipe; p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { log("login PATH: \(errorKind(error))"); return }
        DispatchQueue.global().async { output.data = pipe.fileHandleForReading.readDataToEndOfFile(); done.signal() }
        guard done.wait(timeout: .now() + 2) == .success else { p.terminate(); log("login PATH: timed out"); return }
        let last = String(decoding: output.data, as: UTF8.self).split(whereSeparator: \.isNewline).last ?? ""
        lock.withLock { captured = String(last) }
    }
}

/// `@unchecked Sendable`: its mutable state is only touched on `queue`.
final class WarmCLI: @unchecked Sendable {
    /// What a process is started with. A change restarts the idle process (`refresh`).
    struct Config: Equatable {
        var model: String
        var effort: Effort
        var systemPrompt: String
    }

    enum Failure: Error, Equatable {
        case notConfigured, notInstalled, cannotStart, cannotWrite, timedOut, cancelled, emptyAnswer
        case cliError(String?) // the CLI reported an error; claude's error subtype or HTTP status if any
        case httpStatus(Int), refused, unreachable, insecure // the API: its status code, a refusal, no connection, http refused by macOS
        case noAnswer(exitCode: Int32)

        /// For the log: never CLI output text.
        var kind: String {
            switch self {
            case .notConfigured: return "not configured"
            case .notInstalled: return "not installed"
            case .cannotStart: return "cannot start"
            case .cannotWrite: return "cannot write"
            case .timedOut: return "timeout"
            case .cancelled: return "cancelled"
            case .emptyAnswer: return "empty answer"
            case .cliError(let k): return "cli error" + (k.map { " (\($0))" } ?? "")
            case .noAnswer(let code): return "no answer (exit \(code))"
            case .httpStatus(let code): return "http \(code)"
            case .refused: return "refused"
            case .unreachable: return "unreachable"
            case .insecure: return "needs https"
            }
        }
    }

    static let timeout: TimeInterval = 20

    /// For the log: a `Failure`'s kind, or `errorKind` for anything else.
    static func kind(_ e: Error) -> String { (e as? Failure)?.kind ?? errorKind(e) }

    let provider: Provider
    // All mutable state below is touched only on `queue`.
    private let queue: DispatchQueue
    private var config: Config? // nil: this provider isn't in use
    private var idle: Proc? // claude only: started and waiting for a message
    private var server: CodexServer? // codex only
    private var serverBroken = false // codex only: the server failed before it ever answered, so `codex exec` is used
    private var running: [UUID: Proc] = [:]
    private var failures = 0
    private var retry: DispatchWorkItem?

    init(_ provider: Provider) {
        self.provider = provider
        queue = DispatchQueue(label: "cleanup-\(provider.rawValue)")
    }

    /// Whether the CLI can be found now (a few file checks).
    var isInstalled: Bool { Self.locate(provider.rawValue) != nil }

    static func locate(_ name: String) -> String? {
        if ProcessInfo.processInfo.environment["DICTATE_NO_CLI"] != nil { return nil } // to see and test a Mac with neither tool
        return CLILocator.find(name, home: NSHomeDirectory(), extraPATH: LoginShell.path) { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// What a CLI run starts with: our environment, the default (personal) Claude login, and a PATH that finds `exe`'s `node`.
    static func environment(for exe: String) -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        env.removeValue(forKey: "CLAUDE_CONFIG_DIR")
        // The CLI's own folder first: an npm-installed CLI needs the `node` next to it.
        env["PATH"] = [(exe as NSString).deletingLastPathComponent, "/opt/homebrew/bin", "/usr/local/bin",
                       LoginShell.path, env["PATH"] ?? "", "/usr/bin:/bin:/usr/sbin:/sbin"]
            .filter { !$0.isEmpty }.joined(separator: ":")
        return env
    }

    /// Whether `p`'s CLI is signed in, asked of the tool itself (5 s limit); nil when it can't be told or it isn't installed.
    /// `DICTATE_CLI_SIGNED_OUT` answers false without running anything (to see and test that state).
    static func signedIn(_ p: Provider) async -> Bool? {
        if ProcessInfo.processInfo.environment["DICTATE_CLI_SIGNED_OUT"] != nil { return false }
        guard p.isCLI, let exe = locate(p.rawValue) else { return nil }
        return await withCheckedContinuation { cont in
            DispatchQueue.global().async {
                final class Output: @unchecked Sendable { var data = Data() }
                // `claude auth status` fails with any inherited CLAUDE* variable and reads as signed out without USER.
                var env = environment(for: exe).filter { !$0.key.hasPrefix("CLAUDE") }
                env["HOME"] = NSHomeDirectory()
                env["USER"] = env["USER"] ?? NSUserName()
                let proc = Process(), pipe = Pipe(), output = Output(), done = DispatchSemaphore(value: 0)
                proc.executableURL = URL(fileURLWithPath: exe)
                proc.arguments = p == .claude ? ["auth", "status"] : ["login", "status"]
                proc.environment = env
                proc.standardInput = FileHandle.nullDevice; proc.standardOutput = pipe; proc.standardError = pipe // codex says "Not logged in" on either
                do { try proc.run() } catch { cont.resume(returning: nil); return }
                DispatchQueue.global().async { output.data = pipe.fileHandleForReading.readDataToEndOfFile(); done.signal() }
                guard done.wait(timeout: .now() + 5) == .success else { proc.terminate(); cont.resume(returning: nil); return }
                proc.waitUntilExit()
                cont.resume(returning: AIReason.signedIn(p, exitCode: proc.terminationStatus, output: String(decoding: output.data, as: UTF8.self)))
            }
        }
    }

    /// Starts an idle process (claude) or the server (codex) now, so the next cleanup has no startup delay.
    func prewarm() { queue.async { self.warmIfNeeded() } }

    /// Replaces the config and restarts the idle process; an unchanged config does nothing. The codex server
    /// needs no restart: model, effort and prompt go with each request. `nil` = not in use: stops it.
    func refresh(_ config: Config?) {
        queue.async {
            guard config != self.config else { return }
            self.config = config
            if let w = self.idle, w.process.isRunning { w.process.terminate() }
            self.idle = nil
            self.failures = 0
            self.serverBroken = false
            if config == nil { self.server?.stop(); self.server = nil }
            self.retry?.cancel()
            self.warmIfNeeded()
        }
    }

    /// Stops that dictation's cleanup; its `run` throws `cancelled` at once.
    func cancel(jobID: UUID) {
        queue.async {
            self.running[jobID]?.stop(.cancelled)
            self.server?.cancel(jobID: jobID)
        }
    }

    /// Cleans one message (the user message from `userMessage`). Throws after at most 20 s.
    func run(_ message: String, jobID: UUID) async throws -> String {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<String, Error>) in
            queue.async {
                guard let config = self.config else { cont.resume(throwing: Failure.notConfigured); return }
                if self.provider == .codex && !self.serverBroken { self.runOnServer(config, message, jobID, cont); return }
                self.runProcess(config, message, jobID, cont)
            }
        }
    }

    /// One cleanup through the codex server. When the server lets a job down (it died, or never answered at
    /// all), the same job runs through `codex exec`, so the text is still cleaned. A server that has never
    /// answered is given up on; one that died after working is started again next time.
    private func runOnServer(_ config: Config, _ message: String, _ jobID: UUID, _ cont: CheckedContinuation<String, Error>) {
        let srv: CodexServer
        do { srv = try ensureServer() } catch {
            guard case Failure.cannotStart = error else { ended(ok: false); cont.resume(throwing: error); return } // not installed
            giveUpOnServer(.cannotStart)
            runProcess(config, message, jobID, cont)
            return
        }
        srv.run(jobID: jobID, config: config, message: message) { result in
            self.queue.async {
                if case .failure(let f) = result {
                    let worked = srv.everAnswered
                    var letDown = !worked && f == .timedOut // never said a word: not a slow model
                    switch f {
                    case .cannotStart, .cannotWrite, .noAnswer: letDown = true
                    default: break
                    }
                    if letDown {
                        if worked { self.server = nil } else { self.giveUpOnServer(f) }
                        self.runProcess(config, message, jobID, cont)
                        return
                    }
                    // Signed out: a new server after the next sign-in reads the new login.
                    if f == .cliError("status 401") { srv.stop(); self.server = nil }
                }
                if case .failure(let f) = result, f != .cancelled { self.ended(ok: false) } else { self.ended(ok: true) }
                cont.resume(with: result)
            }
        }
    }

    private func giveUpOnServer(_ f: Failure) {
        serverBroken = true
        server?.stop()
        server = nil
        log("codex server unavailable (\(f.kind)): using codex exec")
    }

    private func ensureServer() throws -> CodexServer {
        if let s = server, s.isRunning { return s }
        guard let exe = Self.locate(provider.rawValue) else { throw Failure.notInstalled }
        let s = try CodexServer(exe: exe)
        server = s
        log("codex server started")
        return s
    }

    /// One cleanup through its own process: claude's idle one, or a `codex exec`.
    private func runProcess(_ config: Config, _ message: String, _ jobID: UUID, _ cont: CheckedContinuation<String, Error>) {
        let proc: Proc
        if let w = idle, w.process.isRunning { proc = w } else {
            do { proc = try start(config) } catch {
                ended(ok: false)
                cont.resume(throwing: error)
                return
            }
        }
        idle = nil
        // Claude takes stream-json lines; codex takes the whole prompt, then end of input.
        let payload = provider == .claude ? Self.userLine(message) : Data((config.systemPrompt + "\n\n" + message).utf8)
        guard let payload else {
            if proc.process.isRunning { proc.process.terminate() }
            ended(ok: false)
            cont.resume(throwing: Failure.cannotWrite)
            return
        }
        running[jobID] = proc
        proc.converse(payload, closeInput: provider == .codex) { result in
            self.queue.async {
                self.running[jobID] = nil
                if case .failure(let f) = result, f != .cancelled { self.ended(ok: false) } else { self.ended(ok: true) }
            }
            cont.resume(with: result)
        }
    }

    /// One process for one message (edit and translate): `message` is all of its input, wrapped as a
    /// stream-json user message when `args` ask for stream-json input. Same 20 s timeout. Cancelling the
    /// calling task stops the process.
    static func runCold(_ exe: String, args: [String], message: String) async throws -> String {
        let streamJSON = zip(args, args.dropFirst()).contains { $0 == "--input-format" && $1 == "stream-json" }
        guard let payload = streamJSON ? userLine(message) : Data(message.utf8) else { throw Failure.cannotWrite }
        let proc = try Proc(exe, args)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<String, Error>) in
                proc.converse(payload, closeInput: true) { cont.resume(with: $0) }
            }
        } onCancel: {
            proc.stop(.cancelled)
        }
    }

    /// `runCold` with the provider's CLI and `config`, whether or not cleanup is on. Codex has no system
    /// prompt, so the prompt goes first in its input, as in `run`.
    static func runCold(_ provider: Provider, _ config: Config, message: String) async throws -> String {
        guard let exe = locate(provider.rawValue) else { throw Failure.notInstalled }
        return try await runCold(exe, args: try args(provider, config),
                                 message: provider == .codex ? config.systemPrompt + "\n\n" + message : message)
    }

    /// Claude's prompt goes in a file only we can read, not in the arguments that `ps` shows to every account.
    /// Named by its content, so a run with another prompt (edit, translate) never changes a file a starting process reads;
    /// files untouched for 10 minutes are removed (a process reads its file only at start).
    private static func promptFile(_ prompt: String) throws -> String {
        let hash = SHA256.hash(data: Data(prompt.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
        let url = appSupport.appendingPathComponent("cleanup-prompt-\(hash).txt")
        let fm = FileManager.default
        for old in (try? fm.contentsOfDirectory(at: appSupport, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        where old != url && old.lastPathComponent.hasPrefix("cleanup-prompt-")
            && ((try? old.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast).timeIntervalSinceNow < -600 {
            try? fm.removeItem(at: old)
        }
        try? fm.removeItem(at: url) // a new file is created 0600, whatever the old one was
        guard fm.createFile(atPath: url.path, contents: Data(prompt.utf8), attributes: [.posixPermissions: 0o600]) else { throw Failure.cannotStart }
        return url.path
    }

    static func args(_ provider: Provider, _ c: Config) throws -> [String] {
        switch provider {
        case .claude: return CLIInvocation.claude(model: c.model, effort: c.effort, systemPromptFile: try promptFile(c.systemPrompt))
        case .codex: return CLIInvocation.codex(model: c.model, effort: c.effort)
        case .api: return [] // never run as a process
        }
    }

    // MARK: Internals (on `queue`)

    private func start(_ c: Config) throws -> Proc {
        guard let exe = Self.locate(provider.rawValue) else { throw Failure.notInstalled }
        return try Proc(exe, try Self.args(provider, c))
    }

    /// Not installed: nothing to warm and nothing to log (cleanup then behaves as off).
    private func warmIfNeeded() {
        guard let config, isInstalled else { return }
        if provider == .codex {
            guard !serverBroken else { return }
            do { _ = try ensureServer() } catch {
                log("cleanup (codex) warm-up failed: \(Self.kind(error))")
                if case Failure.cannotStart = error { giveUpOnServer(.cannotStart) }
            }
            return
        }
        guard idle?.process.isRunning != true else { return }
        do { idle = try start(config) } catch {
            log("cleanup (\(provider.rawValue)) warm-up failed: \(Self.kind(error))")
            idle = nil
        }
    }

    /// A process ended: warm the next one now, or after a back-off when the CLI keeps failing
    /// (e.g. logged out): 10 s per failure in a row, at most 60 s.
    private func ended(ok: Bool) {
        retry?.cancel()
        if ok {
            failures = 0
            warmIfNeeded()
        } else {
            failures += 1
            let w = DispatchWorkItem { [weak self] in self?.warmIfNeeded() }
            retry = w
            queue.asyncAfter(deadline: .now() + min(60, Double(failures) * 10), execute: w)
        }
    }

    /// One stream-json user message line, as `claude -p --input-format stream-json` reads it.
    private static func userLine(_ text: String) -> Data? {
        struct Message: Encodable { let role = "user"; let content: String }
        struct Line: Encodable { let type = "user"; let message: Message }
        guard var d = try? JSONEncoder().encode(Line(message: Message(content: text))) else { return nil }
        d.append(10)
        return d
    }
}

/// One running CLI process and its single exchange.
private final class Proc {
    let process = Process()
    private let input: FileHandle
    private let output: FileHandle
    private let lock = NSLock()
    private var done: ((Result<String, WarmCLI.Failure>) -> Void)?

    init(_ exe: String, _ args: [String]) throws {
        let cwd = appSupport.appendingPathComponent("cleanup-cwd", isDirectory: true)
        try? FileManager.default.createDirectory(at: cwd, withIntermediateDirectories: true)
        process.executableURL = URL(fileURLWithPath: exe)
        process.arguments = args
        process.environment = WarmCLI.environment(for: exe)
        process.currentDirectoryURL = cwd
        let inPipe = Pipe(), outPipe = Pipe()
        process.standardInput = inPipe; process.standardOutput = outPipe; process.standardError = FileHandle.nullDevice
        input = inPipe.fileHandleForWriting
        output = outPipe.fileHandleForReading
        _ = fcntl(input.fileDescriptor, F_SETNOSIGPIPE, 1) // a dead CLI makes the write fail, not kill us
        do { try process.run() } catch { throw WarmCLI.Failure.cannotStart }
    }

    /// Sends `payload`, reads the answer and calls `done` exactly once: with the cleaned text, or a failure.
    /// A timeout or `stop` calls it at once even if the process never closes its output.
    func converse(_ payload: Data, closeInput: Bool, done: @escaping (Result<String, WarmCLI.Failure>) -> Void) {
        lock.withLock { self.done = done }
        // A timer with a small leeway: asyncAfter's default leeway let 20 s become 21.
        let timeout = DispatchSource.makeTimerSource(queue: .global())
        timeout.schedule(deadline: .now() + WarmCLI.timeout, leeway: .milliseconds(100))
        timeout.setEventHandler { [self] in stop(.timedOut) }
        timeout.resume()
        DispatchQueue.global().async { [self] in
            do {
                try input.write(contentsOf: payload)
                if closeInput { try input.close() }
            } catch {
                timeout.cancel(); stop(.cannotWrite); return
            }
            let answer = readAnswer()
            if process.isRunning { process.terminate() }
            // The timer stays armed through the wait: a CLI that ignores SIGTERM can't hang the job.
            if answer == nil { process.waitUntilExit() }
            finish(answer ?? .failure(.noAnswer(exitCode: process.terminationStatus)))
            timeout.cancel()
        }
    }

    /// Ends the exchange now with `reason` (timeout or cancel) and kills the process.
    func stop(_ reason: WarmCLI.Failure) {
        if process.isRunning { process.terminate() }
        finish(.failure(reason))
    }

    private func finish(_ r: Result<String, WarmCLI.Failure>) {
        let d = lock.withLock { () -> ((Result<String, WarmCLI.Failure>) -> Void)? in
            defer { done = nil }
            return done
        }
        d?(r)
    }

    /// Reads JSON lines until claude's `result` line, codex's `turn.completed` or the end of output. Codex: the last `agent_message`
    /// item is the answer, `turn.failed` means it failed (an `error` event counts only if no answer came).
    /// nil = the output ended with nothing usable.
    private func readAnswer() -> Result<String, WarmCLI.Failure>? {
        var buf = Data(), codexText: String?, turnFailed = false, sawError = false, codexKind: String?
        read: while true {
            let chunk = output.availableData
            if chunk.isEmpty { break }
            buf.append(chunk)
            while let nl = buf.firstIndex(of: 10) {
                let line = buf.subdata(in: buf.startIndex..<nl)
                buf.removeSubrange(buf.startIndex...nl)
                guard let j = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                      let type = j["type"] as? String else { continue }
                switch type {
                case "result": // claude
                    if j["is_error"] as? Bool == true { return .failure(.cliError(Self.claudeErrorKind(j))) }
                    return Self.cleaned(j["result"] as? String)
                case "item.completed": // codex
                    if let item = j["item"] as? [String: Any], item["type"] as? String == "agent_message" {
                        codexText = item["text"] as? String
                    }
                case "turn.failed": turnFailed = true; codexKind = codexKind ?? Self.codexErrorKind(j)
                case "error": sawError = true; codexKind = codexKind ?? Self.codexErrorKind(j)
                case "turn.completed": break read // codex: the answer is final, don't wait for the process to exit
                default: break
                }
            }
        }
        if turnFailed { return .failure(.cliError(codexKind)) }
        if let codexText { return Self.cleaned(codexText) }
        return sawError ? .failure(.cliError(codexKind)) : nil
    }

    private static func cleaned(_ text: String?) -> Result<String, WarmCLI.Failure> {
        AnswerText.clean(text).map { .success($0) } ?? .failure(.emptyAnswer)
    }

    /// Codex's error as a fixed tag, never its message. Signed in with ChatGPT, it refuses models the plan
    /// doesn't include ("The 'gpt-6.2-sol' model is not supported when using Codex with a ChatGPT account.").
    private static func codexErrorKind(_ j: [String: Any]) -> String? {
        let message = (j["message"] as? String) ?? ((j["error"] as? [String: Any])?["message"] as? String) ?? ""
        return message.lowercased().contains("is not supported when using codex") ? "model not supported" : nil
    }

    /// Claude's error subtype (only if it is a plain identifier) and HTTP status: never its message.
    private static func claudeErrorKind(_ j: [String: Any]) -> String? {
        var parts: [String] = []
        if let s = j["subtype"] as? String, (1...40).contains(s.count), s.allSatisfy({ $0.isASCII && ($0.isLetter || $0 == "_") }) {
            parts.append(s)
        }
        if let status = j["api_error_status"] as? Int { parts.append("status \(status)") }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }
}
