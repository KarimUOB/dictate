import AppKit
import ApplicationServices
import DictateCore

// MARK: - AXContext: what the dictation's app shows, read through Accessibility
// Off the main thread, one read at a time. Every Accessibility call times out after 0.15 s, so a hung
// app can't hold a read for long. Password fields are never read, and neither is a field whose role or
// subrole can't be read (it might be one).

enum AXContext {
    private static let queue = DispatchQueue(label: "ax-context")
    private static let timeout: Float = 0.15
    /// Apps already checked for Electron. Only touched on `queue`.
    private static var checked = Set<pid_t>()

    /// The app's name, its selected text and the text around the cursor in its focused element, cut down
    /// by `ContextSanitizer`. nil when there is nothing.
    static func read(pid: pid_t, electron: Bool = true) async -> ContextSnapshot? { await onQueue { readNow(pid, electron) } }

    /// The focused element's selected text, whole (an edit replaces all of it). nil when nothing is
    /// selected or the field is a password field.
    static func selectedText(pid: pid_t) async -> String? { await onQueue { selectedNow(pid) } }

    /// Up to 8 UTF-16 units of text left of the cursor (or of the selection) in the focused element, for
    /// `Spacing`. nil at the start of the text, when it can't be read, and in a password field or one of
    /// unknown role. `electron` false: an Electron app's accessibility tree isn't switched on for this.
    static func textBeforeCursor(pid: pid_t, electron: Bool) async -> String? {
        await onQueue { textBeforeNow(pid, electron) }
    }

    /// The selection (or the cursor, with length 0) in the focused element, only when that is an editable text field
    /// that isn't a password field. nil otherwise, or when it can't be read.
    static func editableSelection(pid: pid_t, electron: Bool) async -> NSRange? {
        await onQueue {
            guard let e = focusedElement(pid, electron: electron), let field = kind(e),
                  ContextSanitizer.mayRead(role: field.role, subrole: field.subrole) else { return nil }
            var ref: CFTypeRef?
            guard [kAXTextAreaRole, kAXTextFieldRole, kAXComboBoxRole].contains(field.role)
                || (AXUIElementCopyAttributeValue(e, "AXEditableAncestor" as CFString, &ref) == .success && ref != nil) // rich text on a web page
            else { return nil }
            return selectedRange(e)
        }
    }

    private static func textBeforeNow(_ pid: pid_t, _ electron: Bool) -> String? {
        guard let e = focusedElement(pid, electron: electron), let field = kind(e),
              ContextSanitizer.mayRead(role: field.role, subrole: field.subrole),
              let location = selectedRange(e)?.location, location > 0 else { return nil }
        let start = max(0, location - 8)
        var ref: CFTypeRef?, range = CFRange(location: start, length: location - start)
        if let param = AXValueCreate(.cfRange, &range),
           AXUIElementCopyParameterizedAttributeValue(e, kAXStringForRangeParameterizedAttribute as CFString, param, &ref) == .success,
           let s = ref as? String, !s.isEmpty { return s }
        guard let value = string(e, kAXValueAttribute) as NSString?, location <= value.length else { return nil }
        // Start on a composed character's edge, so the tail never begins in the middle of one.
        let from = value.rangeOfComposedCharacterSequence(at: start).location
        return value.substring(with: NSRange(location: from, length: location - from))
    }

    private static func onQueue<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { c in queue.async { c.resume(returning: work()) } }
    }

    private static func readNow(_ pid: pid_t, _ electron: Bool) -> ContextSnapshot? {
        let name = NSRunningApplication(processIdentifier: pid)?.localizedName ?? ""
        // No focused element, an unknown role or a password field: the app's name only, its text never read.
        guard let e = focusedElement(pid, electron: electron), let field = kind(e), ContextSanitizer.mayRead(role: field.role, subrole: field.subrole) else {
            return ContextSanitizer.make(appName: name, role: nil, subrole: nil, value: nil, selectedRange: nil, selected: nil)
        }
        return ContextSanitizer.make(appName: name, role: field.role, subrole: field.subrole,
                                     value: string(e, kAXValueAttribute), selectedRange: selectedRange(e),
                                     selected: string(e, kAXSelectedTextAttribute))
    }

    private static func selectedNow(_ pid: pid_t) -> String? {
        guard let e = focusedElement(pid), let field = kind(e), ContextSanitizer.mayRead(role: field.role, subrole: field.subrole),
              let s = string(e, kAXSelectedTextAttribute), !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return nil }
        return s
    }

    /// The element's role and subrole, or nil when either couldn't be read (a timeout or an error). An
    /// element without a subrole is fine; one without a role is not.
    static func kind(_ e: AXUIElement) -> (role: String, subrole: String?)? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(e, kAXRoleAttribute as CFString, &ref) == .success,
              let role = ref as? String else { return nil }
        ref = nil
        switch AXUIElementCopyAttributeValue(e, kAXSubroleAttribute as CFString, &ref) {
        case .success:
            guard let subrole = ref as? String else { return nil }
            return (role, subrole)
        case .noValue, .attributeUnsupported: return (role, nil)
        default: return nil
        }
    }

    /// The app's focused element. Never Dictate's own: that would wait on its main thread.
    private static func focusedElement(_ pid: pid_t, electron: Bool = true) -> AXUIElement? {
        guard pid > 0, pid != getpid() else { return nil }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, timeout)
        if electron { enableElectronAccessibility(app, pid) }
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &ref) == .success,
              let ref, CFGetTypeID(ref) == AXUIElementGetTypeID() else { return nil }
        let element = ref as! AXUIElement
        AXUIElementSetMessagingTimeout(element, timeout)
        return element
    }

    /// Electron apps (Slack, VS Code) only build their accessibility tree once asked to. Once per app;
    /// the tree arrives a moment later, so that app's first read may find nothing.
    private static func enableElectronAccessibility(_ app: AXUIElement, _ pid: pid_t) {
        guard checked.insert(pid).inserted, let running = NSRunningApplication(processIdentifier: pid),
              let url = running.bundleURL,
              FileManager.default.fileExists(atPath: url.appendingPathComponent("Contents/Frameworks/Electron Framework.framework").path)
        else { return }
        let err = AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        log("electron accessibility: \(err == .success ? "on" : "error \(err.rawValue)")")
    }

    private static func string(_ e: AXUIElement, _ attribute: String) -> String? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(e, attribute as CFString, &ref) == .success else { return nil }
        return ref as? String
    }

    private static func selectedRange(_ e: AXUIElement) -> NSRange? {
        var ref: CFTypeRef?, range = CFRange()
        guard AXUIElementCopyAttributeValue(e, kAXSelectedTextRangeAttribute as CFString, &ref) == .success,
              let ref, CFGetTypeID(ref) == AXValueGetTypeID(), AXValueGetValue(ref as! AXValue, .cfRange, &range)
        else { return nil }
        return NSRange(location: range.location, length: range.length)
    }
}
