import AppKit
import DictateCore

// MARK: - Installing and signing in to Claude Code or Codex
// Each action is a small script Terminal runs in a visible window (a .command file opened with NSWorkspace:
// AppleScript would ask for a permission). The setup window and Settings notice the result by themselves.

enum CLISetup {
    /// Install the official tool and then sign in (`install`), or only sign in.
    static func run(_ p: Provider, install: Bool) {
        let name = p.rawValue
        let path = WarmCLI.locate(name).map(quoted) ?? name
        let signIn = #"echo "Now sign in. When it says you're signed in, go back to Dictate.""#
        var lines = ["#!/bin/zsh"]
        switch (p, install) {
        case (.claude, true):
            lines += [#"echo "Dictate is running Anthropic's installer for Claude Code.""#,
                      "set -o pipefail",
                      "curl -fsSL https://claude.ai/install.sh | bash || { echo \"The install didn't finish. See https://code.claude.com/docs/en/setup\"; exit 1; }",
                      #"export PATH="$HOME/.local/bin:$PATH""#, signIn, "claude auth login"]
        case (.claude, false): lines += ["\(path) auth login"]
        case (.codex, true):
            lines += [#"export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH""#,
                      "if command -v brew >/dev/null 2>&1; then brew install --cask codex || exit 1",
                      "elif command -v npm >/dev/null 2>&1; then npm install -g @openai/codex || exit 1",
                      "else echo \"Codex needs Homebrew or Node.js first. Opening the instructions.\"; open https://developers.openai.com/codex/cli/; exit 1; fi",
                      signIn, "codex login"]
        case (.codex, false): lines += ["\(path) login"]
        case (.api, _): return
        }
        lines.append(#"echo "You can close this window.""#)
        let dir = appSupport.appendingPathComponent("setup", isDirectory: true)
        let file = dir.appendingPathComponent("\(install ? "install" : "sign-in")-\(name).command")
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try (lines.joined(separator: "\n") + "\n").write(to: file, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        } catch { log("setup script: \(errorKind(error))"); return }
        NSWorkspace.shared.open(file)
    }

    /// Single-quoted for the shell.
    private static func quoted(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
}
