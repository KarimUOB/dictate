import Foundation

private let logQueue = DispatchQueue(label: "dev.karimarafa.dictate.log")

/// Appends a line to dictate.log. Callable from any thread: the writes go one at a time, in call order.
func log(_ s: String) {
    let line = "\(ISO8601DateFormatter().string(from: Date())) \(s)\n"
    logQueue.sync {
        let url = appSupport.appendingPathComponent("dictate.log")
        if let h = try? FileHandle(forWritingTo: url) {
            h.seekToEndOfFile(); h.write(line.data(using: .utf8)!); try? h.close()
        } else {
            try? line.data(using: .utf8)!.write(to: url)
        }
    }
}

/// An error's type and case (or its NSError domain and code) for the log, never its message:
/// messages can carry paths or text.
func errorKind(_ e: Error) -> String {
    let m = Mirror(reflecting: e)
    if m.displayStyle == .enum { return "\(type(of: e)).\(m.children.first?.label ?? "\(e)")" }
    let ns = e as NSError
    return "\(ns.domain) \(ns.code)"
}
