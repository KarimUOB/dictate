import Carbon

// MARK: - KeyLayout: key codes and key names on the current keyboard layout

enum KeyLayout {
    /// F1 to F20, in order.
    static let fKeys = [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111, 105, 107, 113, 106, 64, 79, 80, 90]
    /// The keypad: 0 to 9, then . * + Clear / Enter - =, named in `keypadNames`.
    static let keypad = [82, 83, 84, 85, 86, 87, 88, 89, 91, 92, 65, 67, 69, 71, 75, 76, 78, 81]
    private static let keypadNames = (0...9).map(String.init) + [".", "*", "+", "Clear", "/", "Enter", "-", "="]
    /// Keys that never type text, so they can be a shortcut on their own: F-keys, Home, End, Page Up,
    /// Page Down, Forward Delete and the keypad.
    static let bareKeys = Set(fKeys + [115, 119, 116, 121, 117] + keypad)
    private static let named = [36: "Return", 48: "Tab", 49: "Space", 51: "Delete", 53: "Esc", 117: "⌦",
                                115: "Home", 119: "End", 116: "Page Up", 121: "Page Down",
                                123: "←", 124: "→", 125: "↓", 126: "↑"]

    /// The key that types `char` with Command held on the current layout, e.g. "v" is 47 on Dvorak, or nil.
    /// Command because layouts like "Dvorak - QWERTY ⌘" move shortcuts back to QWERTY positions.
    /// TIS calls belong on the main thread.
    @MainActor static func keyCode(for char: Character) -> CGKeyCode? {
        let target = String(char)
        return withLayout { layout in
            (0..<128).first { translate(layout, $0, modifiers: UInt32((cmdKey >> 8) & 0xFF)) == target }.map { CGKeyCode($0) }
        }
    }

    /// A key's name for the UI: "F5", "Space", "←", or what it types on the current layout, e.g. "D".
    @MainActor static func name(for code: Int) -> String {
        if let i = fKeys.firstIndex(of: code) { return "F\(i + 1)" }
        if let i = keypad.firstIndex(of: code) { return "Keypad " + keypadNames[i] }
        if let n = named[code] { return n }
        let typed = withLayout { translate($0, code, modifiers: 0) }?.trimmingCharacters(in: .controlCharacters) ?? ""
        return typed.isEmpty ? "Key \(code)" : typed.uppercased()
    }

    @MainActor private static func withLayout<T>(_ body: (UnsafePointer<UCKeyboardLayout>) -> T?) -> T? {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data
        return data.withUnsafeBytes { buf -> T? in
            guard let layout = buf.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else { return nil }
            return body(layout)
        }
    }

    private static func translate(_ layout: UnsafePointer<UCKeyboardLayout>, _ code: Int, modifiers: UInt32) -> String? {
        var dead: UInt32 = 0, length = 0
        var chars = [UniChar](repeating: 0, count: 4)
        let err = UCKeyTranslate(layout, UInt16(code), UInt16(kUCKeyActionDisplay), modifiers, UInt32(LMGetKbdType()),
                                 OptionBits(kUCKeyTranslateNoDeadKeysMask), &dead, chars.count, &length, &chars)
        return err == noErr ? String(utf16CodeUnits: chars, count: length) : nil
    }
}
