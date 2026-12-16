import Foundation

private let logQueue = DispatchQueue(label: "dev.karimarafa.dictate.log")

/// Once per launch, before the first line: a log over 1 MB keeps its last 256 KB, from a line start.
private let trimmedAtLaunch: Void = {
    let url = appSupport.appendingPathComponent("dictate.log")
    guard let d = try? Data(contentsOf: url), d.count > 1 << 20 else { return }
    var tail = d.suffix(256 << 10)
    if let nl = tail.firstIndex(of: 10) { tail = tail[(nl + 1)...] }
    try? Data(tail).write(to: url, options: .atomic)
}()

/// Appends a line to dictate.log. Callable from any thread: the writes go one at a time, in call order.
func log(_ s: String) {
    let line = "\(ISO8601DateFormatter().string(from: Date())) \(s)\n"
    logQueue.sync {
        _ = trimmedAtLaunch
        let url = appSupport.appendingPathComponent("dictate.log")
        if let h = try? FileHandle(forWritingTo: url) {
            h.seekToEndOfFile(); h.write(line.data(using: .utf8)!); try? h.close()
        } else {
            try? line.data(using: .utf8)!.write(to: url)
        }
    }
}
