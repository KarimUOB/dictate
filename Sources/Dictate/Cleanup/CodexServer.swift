import DictateCore
import Foundation

// MARK: - One long-lived `codex app-server`
// Codex's own server: JSON-RPC, one JSON object per line. A clean-up is a fresh ephemeral thread with the
// system prompt as its base instructions and one turn. Nothing the server prints reaches the log.
// `WarmCLI` falls back to `codex exec` when this can't be used (the protocol is experimental in Codex).

/// `@unchecked Sendable`: its mutable state is only touched on `queue`, except the two flags behind `lock`.
final class CodexServer: @unchecked Sendable {
    private enum Stage { case threadStart, turnStart, turn }
    private struct Job {
        let config: WarmCLI.Config
        let message: String
        let done: (Result<String, WarmCLI.Failure>) -> Void
        let timer: DispatchSourceTimer
        var stage = Stage.threadStart
        var threadID: String?
        var turnID: String?
        var text: String?
        var errorCode: String?
    }
    /// A request waiting for its answer. Kept after its job ended: a late `thread/start` or `turn/start`
    /// answer still has to be cleaned up.
    private struct Request { let job: UUID; let stage: Stage; let threadID: String? }

    private let process = Process()
    private let input: FileHandle
    private let output: FileHandle
    private let queue = DispatchQueue(label: "codex-server")
    private let lock = NSLock()
    private var running = true, answered = false
    // Below: only on `queue`.
    private var nextID = 0
    private var initID = 0
    private var ready = false // `initialize` has been answered
    private var waiting: [UUID] = [] // jobs that arrived before that
    private var jobs: [UUID: Job] = [:]
    private var requests: [Int: Request] = [:]
    private var threads: [String: UUID] = [:]

    var isRunning: Bool { lock.withLock { running } }
    /// True once any turn has ended with text: from then on a dead server is a crash, not an unusable one.
    var everAnswered: Bool { lock.withLock { answered } }

    init(exe: String) throws {
        let cwd = Self.cwd
        try? FileManager.default.createDirectory(at: cwd, withIntermediateDirectories: true)
        process.executableURL = URL(fileURLWithPath: exe)
        process.arguments = CodexRPC.launchArguments
        process.environment = WarmCLI.environment(for: exe)
        process.currentDirectoryURL = cwd
        let inPipe = Pipe(), outPipe = Pipe()
        process.standardInput = inPipe; process.standardOutput = outPipe; process.standardError = FileHandle.nullDevice
        input = inPipe.fileHandleForWriting
        output = outPipe.fileHandleForReading
        _ = fcntl(input.fileDescriptor, F_SETNOSIGPIPE, 1) // a dead server makes the write fail, not kill us
        do { try process.run() } catch { throw WarmCLI.Failure.cannotStart }
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"
        initID = newID()
        do { try input.write(contentsOf: CodexRPC.initialize(id: initID, version: version)) } catch {
            process.terminate()
            throw WarmCLI.Failure.cannotStart
        }
        Thread.detachNewThread { [self] in readLines() }
    }

    /// The folder the CLIs run in, with no project files.
    static var cwd: URL { appSupport.appendingPathComponent("cleanup-cwd", isDirectory: true) }

    /// Cleans `message` and calls `done` exactly once: with the cleaned text, or a failure. A timeout or
    /// `cancel` calls it at once, even if the server never answers.
    func run(jobID: UUID, config: WarmCLI.Config, message: String, done: @escaping (Result<String, WarmCLI.Failure>) -> Void) {
        queue.async { [self] in
            guard isRunning else { done(.failure(.noAnswer(exitCode: process.terminationStatus))); return }
            // A timer with a small leeway, as in `Proc.converse`.
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + WarmCLI.timeout, leeway: .milliseconds(100))
            timer.setEventHandler { [self] in finish(jobID, .failure(.timedOut), interrupt: true) }
            timer.resume()
            jobs[jobID] = Job(config: config, message: message, done: done, timer: timer)
            if ready { begin(jobID) } else { waiting.append(jobID) }
        }
    }

    /// Stops that job; its `done` gets `cancelled` at once.
    func cancel(jobID: UUID) { queue.async { self.finish(jobID, .failure(.cancelled), interrupt: true) } }

    /// Closes the server (it exits when its input closes) and fails what is still running.
    func stop() {
        queue.async { [self] in
            try? input.close()
            if process.isRunning { process.terminate() }
            ended(exitCode: 0, failure: .cancelled)
        }
    }

    // MARK: Internals (on `queue`)

    private func newID() -> Int { nextID += 1; return nextID }

    /// Whether the write went through.
    private func send(_ data: Data) -> Bool { (try? input.write(contentsOf: data)) != nil }

    private func request(_ job: UUID, _ stage: Stage, threadID: String? = nil, _ line: (Int) -> Data) -> Bool {
        let id = newID()
        requests[id] = Request(job: job, stage: stage, threadID: threadID)
        return send(line(id))
    }

    private func begin(_ id: UUID) {
        guard let j = jobs[id] else { return } // cancelled while waiting
        let sent = request(id, .threadStart) {
            CodexRPC.threadStart(id: $0, model: j.config.model, systemPrompt: j.config.systemPrompt, cwd: Self.cwd.path)
        }
        if !sent { finish(id, .failure(.cannotWrite)) }
    }

    /// Ends a job once: its timer, its thread and (if asked, and the turn is running) its turn go with it.
    private func finish(_ id: UUID, _ result: Result<String, WarmCLI.Failure>, interrupt: Bool = false) {
        guard let j = jobs.removeValue(forKey: id) else { return }
        j.timer.cancel()
        if let t = j.threadID {
            threads[t] = nil
            if interrupt, let turn = j.turnID { _ = send(CodexRPC.interrupt(id: newID(), threadID: t, turnID: turn)) }
            _ = send(CodexRPC.unsubscribe(id: newID(), threadID: t))
        }
        j.done(result)
    }

    private func handle(_ event: CodexRPC.Event) {
        switch event {
        case .response(let id, let threadID, let turnID, let failed):
            if id == initID {
                guard !failed else { ended(exitCode: -1, failure: nil); process.terminate(); return }
                ready = true
                _ = send(CodexRPC.initialized)
                _ = send(CodexRPC.rateLimitsRead(id: newID())) // answer ignored: opens the connection early
                let queued = waiting
                waiting = []
                queued.forEach(begin)
                return
            }
            guard let r = requests.removeValue(forKey: id) else { return } // rate limits, interrupt, unsubscribe
            guard jobs[r.job] != nil else { // the job ended first: don't leave its thread or turn behind
                if let t = threadID { _ = send(CodexRPC.unsubscribe(id: newID(), threadID: t)) }
                if let t = r.threadID, let u = turnID { _ = send(CodexRPC.interrupt(id: newID(), threadID: t, turnID: u)) }
                return
            }
            if failed { finish(r.job, .failure(.cliError(nil))); return }
            switch r.stage {
            case .threadStart:
                guard let t = threadID else { finish(r.job, .failure(.cliError(nil))); return }
                jobs[r.job]?.threadID = t
                jobs[r.job]?.stage = .turnStart
                threads[t] = r.job
                let j = jobs[r.job]!
                let sent = request(r.job, .turnStart, threadID: t) {
                    CodexRPC.turnStart(id: $0, threadID: t, message: j.message, effort: j.config.effort)
                }
                if !sent { finish(r.job, .failure(.cannotWrite)) }
            case .turnStart, .turn:
                jobs[r.job]?.turnID = turnID
                jobs[r.job]?.stage = .turn
            }
        case .agentMessage(let thread, let text):
            if let id = threads[thread] { jobs[id]?.text = text }
        case .error(let thread, let code):
            if let id = threads[thread], jobs[id]?.errorCode == nil { jobs[id]?.errorCode = code }
        case .turnEnded(let thread, let status, let code):
            guard let id = threads[thread], let j = jobs[id] else { return }
            switch status {
            case .completed:
                guard let text = AnswerText.clean(j.text) else { finish(id, .failure(.emptyAnswer)); return }
                lock.withLock { answered = true }
                finish(id, .success(text))
            case .failed: finish(id, .failure(.cliError(CodexRPC.failureKind(errorCode: code ?? j.errorCode))))
            case .interrupted: finish(id, .failure(.cliError(nil)))
            }
        case .serverRequest(let idJSON): _ = send(CodexRPC.notSupported(idJSON: idJSON)) // approvals: never
        case .other: break
        }
    }

    /// The process is gone (or being stopped): every job still waiting fails.
    private func ended(exitCode: Int32, failure: WarmCLI.Failure?) {
        lock.withLock { running = false }
        waiting = []
        for id in Array(jobs.keys) { finish(id, .failure(failure ?? .noAnswer(exitCode: exitCode))) }
    }

    // MARK: Reading

    /// Splits the output into lines until it closes, then waits for the exit. Runs on its own thread.
    private func readLines() {
        var buf = Data()
        while true {
            let chunk = output.availableData
            if chunk.isEmpty { break }
            buf.append(chunk)
            while let nl = buf.firstIndex(of: 10) {
                let event = CodexRPC.parse(buf.subdata(in: buf.startIndex..<nl))
                buf.removeSubrange(buf.startIndex...nl)
                queue.async { self.handle(event) }
            }
        }
        if process.isRunning { process.terminate() }
        process.waitUntilExit()
        let code = process.terminationStatus
        queue.async { self.ended(exitCode: code, failure: nil) }
    }
}
