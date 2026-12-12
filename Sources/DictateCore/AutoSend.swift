import Foundation

/// Whether to press Enter after pasting. Decided when recording starts, from the front app's rule
/// or, in a browser, from the current tab's address.
public enum AutoSend {
    /// Browsers whose current tab address Dictate can read.
    static let browsers: Set<String> = ["com.brave.Browser", "com.google.Chrome", "com.apple.Safari", "company.thebrowser.Browser"]

    public static func needsTabURL(bundleID: String) -> Bool { browsers.contains(bundleID) }

    /// True when the app's rule has auto-send on, or the tab is on one of `urls` ("host:port", or
    /// "host" for any port). localhost, 127.0.0.1 and ::1 count as the same host.
    public static func shouldSend(bundleID: String, tabURL: String?, rules: [AppRule], urls: [String]) -> Bool {
        if rules.contains(where: { $0.bundleID == bundleID && $0.autoSend }) { return true }
        guard let tabURL, let tab = address(tabURL) else { return false }
        let tabPort = tab.port ?? (tab.scheme == "https" ? 443 : 80)
        return urls.contains { entry in
            guard let e = address(entry) else { return false }
            return e.host == tab.host && (e.port == nil || e.port == tabPort)
        }
    }

    private static func address(_ s: String) -> (scheme: String?, host: String, port: Int?)? {
        let t = s.trimmingCharacters(in: .whitespaces)
        guard let c = URLComponents(string: t.contains("://") ? t : "http://" + t),
              let host = c.host?.lowercased(), !host.isEmpty else { return nil }
        let loopback = ["localhost", "127.0.0.1", "::1", "[::1]"].contains(host)
        return (c.scheme?.lowercased(), loopback ? "localhost" : host, c.port)
    }
}
