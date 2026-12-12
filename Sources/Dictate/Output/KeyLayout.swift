import Carbon

// MARK: - KeyLayout: key codes by character on the current keyboard layout

enum KeyLayout {
    /// The key that types `char` with Command held on the current layout, e.g. "v" is 47 on Dvorak, or nil.
    /// Command because layouts like "Dvorak - QWERTY ⌘" move shortcuts back to QWERTY positions.
    /// TIS calls belong on the main thread.
    @MainActor static func keyCode(for char: Character) -> CGKeyCode? {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data
        let target = String(char)
        return data.withUnsafeBytes { buf -> CGKeyCode? in
            guard let layout = buf.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else { return nil }
            for code in 0..<128 {
                var dead: UInt32 = 0, length = 0
                var chars = [UniChar](repeating: 0, count: 4)
                let err = UCKeyTranslate(layout, UInt16(code), UInt16(kUCKeyActionDisplay), UInt32((cmdKey >> 8) & 0xFF),
                                         UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysMask),
                                         &dead, chars.count, &length, &chars)
                if err == noErr, String(utf16CodeUnits: chars, count: length) == target { return CGKeyCode(code) }
            }
            return nil
        }
    }
}
