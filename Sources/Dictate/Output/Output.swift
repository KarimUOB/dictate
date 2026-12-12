import AppKit

// MARK: - Output

enum Output {
    static func key(_ code: CGKeyCode, flags: CGEventFlags = []) {
        let src = CGEventSource(stateID: .combinedSessionState)
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: down)
            e?.flags = flags
            e?.post(tap: .cghidEventTap)
        }
    }

    /// Paste text into the focused app, then restore the clipboard.
    static func paste(_ text: String, thenEnter: Bool) {
        let pb = NSPasteboard.general
        let saved = pb.pasteboardItems?.map { item -> [NSPasteboard.PasteboardType: Data] in
            var m: [NSPasteboard.PasteboardType: Data] = [:]
            for t in item.types { if let d = item.data(forType: t) { m[t] = d } }
            return m
        } ?? []
        pb.clearContents()
        pb.setString(text, forType: .string)
        key(9, flags: .maskCommand) // Cmd+V
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            if thenEnter { key(36) } // Return
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                guard pb.string(forType: .string) == text else { return }
                pb.clearContents()
                let items = saved.map { m -> NSPasteboardItem in
                    let it = NSPasteboardItem()
                    for (t, d) in m { it.setData(d, forType: t) }
                    return it
                }
                if !items.isEmpty { pb.writeObjects(items) }
            }
        }
    }

    static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}
