import Foundation

// MARK: - Context: what the focused app shows, cut down to what is safe and useful to send with a dictation

public enum ContextSanitizer {
    /// Password fields. Their text is never read, so their snapshot has only the app's name.
    public static func isSecure(role: String?, subrole: String?) -> Bool {
        role == "AXSecureTextField" || subrole == "AXSecureTextField"
    }

    /// Whether a field's text may be read at all: only when its role is known (`role` nil = it couldn't be
    /// read, a timeout or an error, so it might be a password field) and it isn't a password field.
    public static func mayRead(role: String?, subrole: String?) -> Bool {
        role != nil && !isSecure(role: role, subrole: subrole)
    }

    /// The app's name, the selection (its first `contextCap` characters) and up to `contextCap` characters
    /// of `value` centred on the cursor: the start of `selectedRange` (UTF-16 offsets, as Accessibility
    /// gives them), or the end of the text without one. Only the app's name when the field's text may not
    /// be read (`mayRead`). nil when there is nothing at all.
    public static func make(appName: String, role: String?, subrole: String?, value: String?,
                            selectedRange: NSRange?, selected: String?) -> ContextSnapshot? {
        guard mayRead(role: role, subrole: subrole) else { return appName.isEmpty ? nil : ContextSnapshot(appName: appName) }
        let cursor = selectedRange.flatMap { $0.location == NSNotFound ? nil : $0.location }
        let nearby = value.flatMap { nonEmpty(window($0, around: cursor ?? ($0 as NSString).length)) }
        let selection = selected.flatMap { nonEmpty(window($0, around: 0)) }
        if appName.isEmpty && nearby == nil && selection == nil { return nil }
        return ContextSnapshot(appName: appName, selected: selection, nearby: nearby)
    }

    /// At most `contextCap` UTF-16 units of `text` centred on `cursor`, shifted to fit inside the text.
    /// Never splits a character (an emoji, a letter and its accents).
    static func window(_ text: String, around cursor: Int) -> String {
        let ns = text as NSString
        guard ns.length > contextCap else { return text }
        var start = min(max(cursor - contextCap / 2, 0), ns.length - contextCap)
        var end = start + contextCap
        let first = ns.rangeOfComposedCharacterSequence(at: start)
        if first.location < start { start = NSMaxRange(first) }
        if end < ns.length {
            let last = ns.rangeOfComposedCharacterSequence(at: end)
            if last.location < end { end = last.location }
        }
        return end > start ? ns.substring(with: NSRange(location: start, length: end - start)) : ""
    }

    private static func nonEmpty(_ s: String) -> String? {
        s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : s
    }
}
