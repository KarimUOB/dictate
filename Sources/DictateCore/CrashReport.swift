import Foundation

/// Reading macOS's crash report and turning it into a pre-filled GitHub issue. Nothing is sent from here.
public enum CrashReport {
    public struct Crash: Equatable {
        public let what: String
        public let frames: [String]
        public init(what: String, frames: [String]) { self.what = what; self.frames = frames }
    }

    /// From an .ips file's text (one-line JSON header, newline, then the report as JSON). nil if it can't be read.
    public static func parse(ips text: String) -> Crash? {
        guard let nl = text.firstIndex(of: "\n"),
              let j = try? JSONSerialization.jsonObject(with: Data(text[nl...].utf8)) as? [String: Any] else { return nil }
        let exception = j["exception"] as? [String: Any]
        let what = [exception?["type"], exception?["signal"]].compactMap { $0 as? String }.joined(separator: " ")
        let images = j["usedImages"] as? [[String: Any]] ?? []
        let thread = (j["threads"] as? [[String: Any]])?.first { $0["triggered"] as? Bool == true }
        let frames = ((thread?["frames"] as? [[String: Any]]) ?? []).prefix(8).map { f -> String in
            let text: String
            if let symbol = f["symbol"] as? String {
                text = symbol
            } else {
                let name = (f["imageIndex"] as? Int).flatMap { images.indices.contains($0) ? images[$0]["name"] as? String : nil } ?? "?"
                text = name + " 0x" + String((f["imageOffset"] as? Int) ?? 0, radix: 16)
            }
            return String(text.prefix(200))
        }
        return Crash(what: what, frames: frames)
    }

    /// GitHub's new-issue page, filled in; the person reads it there before sending.
    public static func issueURL(version: String, build: String, macOS: String, crash: Crash) -> URL {
        let fence = "```"
        let body = """
        **Dictate** \(version) (\(build))
        **macOS** \(macOS)

        **Crash**
        \(fence)
        \(([crash.what] + crash.frames).joined(separator: "\n"))
        \(fence)

        **What were you doing when it happened?**


        """
        // Not URLQueryItem: it leaves "+" alone, and GitHub reads that as a space.
        func encode(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "" }
        return URL(string: "https://github.com/KarimUOB/dictate/issues/new?title=\(encode("Crash in \(version) (\(build))"))&body=\(encode(body))")!
    }
}
