import CoreAudio
import DictateCore
import Foundation

// MARK: - AudioMute: the default output device is muted while recording (setting: mute while recording)

/// Uses the device's own mute control. A device without one (many HDMI and some USB outputs) keeps
/// playing, and that is logged: no volume fallback. Main thread only.
enum AudioMute {
    private static let ledgerURL = appSupport.appendingPathComponent("mute.json")
    private static let muteAddress = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyMute,
                                                                mScope: kAudioDevicePropertyScopeOutput,
                                                                mElement: kAudioObjectPropertyElementMain)
    private static var muted: AudioObjectID? // the device we muted, until restore
    private static var pending: DispatchWorkItem? // a mute waiting for the start sound to finish

    /// Mutes the default output device after `delay` (so the start sound is heard), unless the user
    /// muted it already. mute.json is written first, so a crash mid-recording is undone at next launch.
    static func muteIfNeeded(after delay: TimeInterval = 0) {
        pending?.cancel()
        let work = DispatchWorkItem { pending = nil; mute() }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    /// Unmutes the device we muted, and cancels a mute still waiting. A no-op otherwise.
    static func restore() {
        pending?.cancel()
        pending = nil
        guard let device = muted else { return }
        muted = nil
        if !set(device, muted: false) { log("unmute failed") }
        try? FileManager.default.removeItem(at: ledgerURL)
    }

    /// At launch: a mute.json left behind means Dictate quit while recording without restoring.
    static func onLaunch() {
        guard FileManager.default.fileExists(atPath: ledgerURL.path) else { return }
        let ledger = try? JSONDecoder().decode(MuteLedger.self, from: Data(contentsOf: ledgerURL))
        if MuteLedger.onLaunch(ledger), let device = defaultOutput() {
            log(set(device, muted: false) ? "unmuted after an unclean exit" : "unmute after an unclean exit failed")
        }
        try? FileManager.default.removeItem(at: ledgerURL)
    }

    private static func mute() {
        guard muted == nil, let device = defaultOutput() else { return }
        guard let already = isMuted(device) else { log("mute: output device has no mute control"); return }
        guard !already else { return } // the user's own mute: leave it, and leave it on afterwards
        do {
            try JSONEncoder().encode(MuteLedger(weMuted: true, priorMuted: false)).write(to: ledgerURL, options: .atomic)
        } catch {
            log("mute skipped: mute.json write failed (\(errorKind(error)))") // no ledger, no crash recovery
            return
        }
        guard set(device, muted: true) else {
            log("mute failed")
            try? FileManager.default.removeItem(at: ledgerURL)
            return
        }
        muted = device
    }

    private static func defaultOutput() -> AudioObjectID? {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var device = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let err = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device)
        return err == noErr && device != kAudioObjectUnknown ? device : nil
    }

    /// nil: the device has no mute control that can be set.
    private static func isMuted(_ device: AudioObjectID) -> Bool? {
        var address = muteAddress
        var settable: DarwinBoolean = false
        guard AudioObjectHasProperty(device, &address),
              AudioObjectIsPropertySettable(device, &address, &settable) == noErr, settable.boolValue else { return nil }
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value != 0
    }

    private static func set(_ device: AudioObjectID, muted: Bool) -> Bool {
        var address = muteAddress
        var value: UInt32 = muted ? 1 : 0
        return AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<UInt32>.size), &value) == noErr
    }
}
