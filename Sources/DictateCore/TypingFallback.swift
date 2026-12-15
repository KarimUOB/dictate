/// A focused text field's text and selection, read through Accessibility before and after a paste.
public struct FieldSnapshot: Equatable, Sendable {
    public var value: String
    public var selection: Range<Int>? // nil when the field doesn't report one

    public init(value: String, selection: Range<Int>?) {
        self.value = value; self.selection = selection
    }
}

/// When a paste didn't take, the text is typed instead. Typing must never double text that did go in.
public enum TypingFallback {
    /// Terminals where Cmd+V works but the text on screen doesn't show a paste reliably.
    public static let knownGoodTerminals: Set<String> = ["com.apple.Terminal", "com.googlecode.iterm2",
                                                         "dev.warp.Warp-Stable", "com.mitchellh.ghostty",
                                                         // Mail apps: the compose body takes the paste but doesn't report it, so typing doubled it
                                                         "com.apple.mail", "com.microsoft.Outlook"]

    /// Watch this paste, and type if it doesn't take? Never with Enter: a duplicate followed by
    /// auto-send is a sent message. Never in the known terminals.
    public static func applies(enabled: Bool, enter: Bool, bundleID: String) -> Bool {
        enabled && !enter && !knownGoodTerminals.contains(bundleID)
    }

    /// The paste went in: the field's text or its selection moved (pasting "hello" over a selected
    /// "hello" changes only the selection), or the field can't be read any more (`after` nil).
    public static func pasteSeen(before: FieldSnapshot, after: FieldSnapshot?) -> Bool {
        after != before
    }
}
