import DictateCore
import Foundation

// MARK: - Script hook: the user's own script, run on each text before it is pasted

extension ScriptHook {
    /// Runs the script at `path` with `text` on its stdin, off the main thread. Its output replaces the
    /// text when it exits 0 with some output within 3 s (`result`); otherwise the text is kept. The log
    /// gets its exit code, time and lengths, never its output.
    static func run(_ path: String, _ text: String) async -> String {
        await withCheckedContinuation { c in
            DispatchQueue.global(qos: .userInitiated).async { c.resume(returning: runNow(path, text)) }
        }
    }

    private static func runNow(_ path: String, _ text: String) -> String {
        final class Output: @unchecked Sendable { var data = Data() }
        let t0 = Date(), deadline = DispatchTime.now() + timeout
        let p = Process(), inPipe = Pipe(), outPipe = Pipe(), output = Output()
        let exited = DispatchSemaphore(value: 0), read = DispatchSemaphore(value: 0)
        p.executableURL = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = [LoginShell.path, env["PATH"] ?? "", "/usr/bin:/bin:/usr/sbin:/sbin"].filter { !$0.isEmpty }.joined(separator: ":")
        p.environment = env
        p.standardInput = inPipe; p.standardOutput = outPipe; p.standardError = FileHandle.nullDevice
        p.terminationHandler = { _ in exited.signal() }
        let input = inPipe.fileHandleForWriting
        _ = fcntl(input.fileDescriptor, F_SETNOSIGPIPE, 1) // a script that never reads its input can't kill us
        do { try p.run() } catch {
            log("script hook: cannot start (\(errorKind(error)))")
            return text
        }
        DispatchQueue.global().async { try? input.write(contentsOf: Data(text.utf8)); try? input.close() }
        DispatchQueue.global().async { output.data = outPipe.fileHandleForReading.readDataToEndOfFile(); read.signal() }
        guard exited.wait(timeout: deadline) == .success, read.wait(timeout: deadline) == .success else {
            if p.isRunning { p.terminate() }
            log("script hook: timeout")
            return text
        }
        let code = p.terminationReason == .exit ? p.terminationStatus : nil
        let result = result(original: text, exitCode: code, stdout: output.data)
        log(String(format: "script hook exit %@, %.2fs, %d -> %d chars", code.map { "\($0)" } ?? "signal",
                   Date().timeIntervalSince(t0), text.count, result.count))
        return result
    }
}
