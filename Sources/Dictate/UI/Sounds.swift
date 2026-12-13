import AppKit

/// Dictate's sounds. None at all while "Play sounds" is off in Settings, the error beep included.
@MainActor enum Sounds {
    /// Plays the named system sound ("Tink", "Pop", "Funk"); returns its length, 0 when nothing plays.
    @discardableResult
    static func play(_ name: String) -> TimeInterval {
        guard Store.shared.settings.sounds, let sound = NSSound(named: name) else { return 0 }
        sound.play()
        return sound.duration
    }

    /// The alert sound: something didn't work (a dictation that can't start or failed, a refused key).
    static func beep() {
        if Store.shared.settings.sounds { NSSound.beep() }
    }
}
