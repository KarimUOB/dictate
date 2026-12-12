import AppKit

// MARK: - Is T3 in front? (desktop app, or a browser tab on T3's localhost port)

let browserScripts: [String: String] = [
    "com.brave.Browser": "tell application id \"com.brave.Browser\" to get URL of active tab of front window",
    "com.google.Chrome": "tell application id \"com.google.Chrome\" to get URL of active tab of front window",
    "com.apple.Safari": "tell application id \"com.apple.Safari\" to get URL of current tab of front window",
]

func t3Port() -> Int {
    let url = t3Home.appendingPathComponent("server-runtime.json")
    if let d = try? Data(contentsOf: url),
       let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
       let p = j["port"] as? Int { return p }
    return 3773
}

func isT3Frontmost() -> Bool {
    let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? ""
    if autoSendApps.contains(front) { return true }
    guard let src = browserScripts[front] else { return false }
    var err: NSDictionary?
    let urlString = NSAppleScript(source: src)?.executeAndReturnError(&err).stringValue ?? ""
    if let err { log("browser URL lookup failed for \(front): \(err[NSAppleScript.errorMessage] ?? err)"); return false }
    guard let u = URL(string: urlString), let host = u.host else { return false }
    let local = ["localhost", "127.0.0.1", "[::1]", "::1"].contains(host)
    let ok = local && (u.port ?? 80) == t3Port()
    if local && !ok { log("localhost tab on port \(u.port ?? 80) is not T3 (\(t3Port())); no auto-send") }
    return ok
}
