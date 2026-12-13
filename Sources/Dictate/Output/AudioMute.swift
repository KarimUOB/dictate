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

    /// At launch: a mute.json left behind means Dictate quit while recording without restoring. Unmutes the
    /// device it names (not found: unplugged, left alone), or the default output for a ledger without one.
    static func onLaunch() {
        guard FileManager.default.fileExists(atPath: ledgerURL.path) else { return }
        let ledger = try? JSONDecoder().decode(MuteLedger.self, from: Data(contentsOf: ledgerURL))
        let device: AudioObjectID?
        switch MuteLedger.onLaunch(ledger) {
        case nil: device = nil
        case .device(let uid)?:
            device = Recorder.device(uid: uid)
            if device == nil { log("muted output device not found after an unclean exit") }
        case .defaultOutput?: device = defaultOutput()
        }
        if let device {
            log(set(device, muted: false) ? "unmuted after an unclean exit" : "unmute after an unclean exit failed")
        }
        try? FileManager.default.removeItem(at: ledgerURL)
    }

    private static func mute() {
        guard muted == nil, let device = defaultOutput() else { return }
        guard let already = isMuted(device) else { log("mute: output device has no mute control"); return }
        guard !already else { return } // the user's own mute: leave it, and leave it on afterwards
        do {
            let ledger = MuteLedger(weMuted: true, priorMuted: false, deviceUID: uid(of: device))
            try JSONEncoder().encode(ledger).write(to: ledgerURL, options: .atomic)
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

    /// The device's persistent UID, nil if it can't be read.
    private static func uid(of device: AudioObjectID) -> String? {
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDeviceUID,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var uid: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &uid) == noErr, let uid else { return nil }
        return uid.takeRetainedValue() as String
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
