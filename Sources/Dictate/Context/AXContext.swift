import AppKit
import ApplicationServices
import DictateCore

// MARK: - AXContext: what the dictation's app shows, read through Accessibility
// Off the main thread, one read at a time. Every Accessibility call times out after 0.15 s, so a hung
// app can't hold a read for long. Password fields are never read.

enum AXContext {
    private static let queue = DispatchQueue(label: "ax-context")
    private static let timeout: Float = 0.15
    /// Apps already checked for Electron. Only touched on `queue`.
    private static var checked = Set<pid_t>()

    /// The app's name, its selected text and the text around the cursor in its focused element, cut down
    /// by `ContextSanitizer`. nil when there is nothing.
    static func read(pid: pid_t) async -> ContextSnapshot? { await onQueue { readNow(pid) } }

    /// The focused element's selected text, whole (an edit replaces all of it). nil when nothing is
    /// selected or the field is a password field.
    static func selectedText(pid: pid_t) async -> String? { await onQueue { selectedNow(pid) } }

    private static func onQueue<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { c in queue.async { c.resume(returning: work()) } }
    }

    private static func readNow(_ pid: pid_t) -> ContextSnapshot? {
        let name = NSRunningApplication(processIdentifier: pid)?.localizedName ?? ""
        guard let e = focusedElement(pid) else {
            return ContextSanitizer.make(appName: name, role: nil, subrole: nil, value: nil, selectedRange: nil, selected: nil)
        }
        let role = string(e, kAXRoleAttribute), subrole = string(e, kAXSubroleAttribute)
        let secure = ContextSanitizer.isSecure(role: role, subrole: subrole) // its text is never read at all
        return ContextSanitizer.make(appName: name, role: role, subrole: subrole,
                                     value: secure ? nil : string(e, kAXValueAttribute),
                                     selectedRange: secure ? nil : selectedRange(e),
                                     selected: secure ? nil : string(e, kAXSelectedTextAttribute))
    }

    private static func selectedNow(_ pid: pid_t) -> String? {
        guard let e = focusedElement(pid),
              !ContextSanitizer.isSecure(role: string(e, kAXRoleAttribute), subrole: string(e, kAXSubroleAttribute)),
              let s = string(e, kAXSelectedTextAttribute), !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return nil }
        return s
    }

    /// The app's focused element. Never Dictate's own: that would wait on its main thread.
    private static func focusedElement(_ pid: pid_t) -> AXUIElement? {
        guard pid > 0, pid != getpid() else { return nil }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, timeout)
        enableElectronAccessibility(app, pid)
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
        log("electron accessibility for \(running.bundleIdentifier ?? "?"): \(err == .success ? "on" : "error \(err.rawValue)")")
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
