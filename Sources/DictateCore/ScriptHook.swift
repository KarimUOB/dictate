import Foundation

/// The user's optional script (Settings: script hook), run on each text just before it is pasted.
public enum ScriptHook {
    public static let timeout: TimeInterval = 3

    /// What gets pasted: the script's output when it exited 0 with some output (its trailing line breaks
    /// dropped, as `$(…)` does), else the original text. `exitCode` nil = it was killed by a signal.
    public static func result(original: String, exitCode: Int32?, stdout: Data) -> String {
        guard exitCode == 0 else { return original }
        var out = String(decoding: stdout, as: UTF8.self)
        while out.last?.isNewline == true { out.removeLast() }
        return out.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? original : out
    }
}
