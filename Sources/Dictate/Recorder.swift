import AVFoundation
import AudioToolbox
import CoreAudio
import DictateCore

// MARK: - Recorder (16 kHz mono Float32)

final class Recorder {
    private var engine = AVAudioEngine()
    private var engineDevice: AudioDeviceID? // the input `engine` was pointed at; nil until it has been
    private var defaultAtEngine: AudioDeviceID? // the system default input when `engine` was made for it
    private var converter: AVAudioConverter?
    private let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false)!
    private let lock = NSLock()
    private var samples: [Float] = []
    private var session = 0 // counts recordings, so a reader of an earlier one can't read this one
    private(set) var running = false
    private var buffers = 0, convertErrors = 0 // for the stop log
    var onLevel: ((Float) -> Void)?

    /// `micUID`: the microphone chosen in Settings (nil: the system default). A chosen microphone that is
    /// gone, or gives no audio format, falls back to the system default (logged as `mic fallback`).
    /// Returns the new recording's session, for `samples(from:session:)`.
    @discardableResult
    func start(micUID: String?) throws -> Int {
        lock.lock(); samples.removeAll(keepingCapacity: true); session += 1; let current = session; lock.unlock()
        let chosen = micUID.flatMap(Self.device(uid:))
        if micUID != nil && chosen == nil { log("mic fallback") }
        var fmt = use(chosen)
        if chosen != nil && (fmt.sampleRate == 0 || fmt.channelCount == 0) {
            log("mic fallback")
            fmt = use(nil)
        }
        guard fmt.sampleRate > 0, fmt.channelCount > 0 else { throw DictateError(description: "No microphone input") }
        let input = engine.inputNode
        converter = nil // made from the first buffer's real format: the device's rate can change under us
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 4096, format: nil) { [weak self] buf, _ in // nil: the hardware's format, never a mismatch
            self?.append(buf)
        }
        engine.prepare()
        try engine.start()
        log("mic \(Int(fmt.sampleRate)) Hz x\(fmt.channelCount)")
        running = true
        return current
    }

    /// A copy of the recording so far from sample `start` on, while it is still recording (live words).
    /// Empty once `session`'s recording has stopped or another has started. Callable from any thread.
    func samples(from start: Int, session: Int) -> [Float] {
        lock.lock(); defer { lock.unlock() }
        guard session == self.session, start < samples.count else { return [] }
        return Array(samples[start...])
    }

    private func append(_ buf: AVAudioPCMBuffer) {
        if converter?.inputFormat != buf.format { converter = AVAudioConverter(from: buf.format, to: target) }
        guard let conv = converter else { return }
        let ratio = target.sampleRate / buf.format.sampleRate
        let cap = AVAudioFrameCount(Double(buf.frameLength) * ratio) + 32
        guard let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: cap) else { return }
        var fed = false
        var err: NSError?
        conv.convert(to: out, error: &err) { _, status in
            if fed { status.pointee = .noDataNow; return nil }
            fed = true; status.pointee = .haveData; return buf
        }
        lock.lock(); buffers += 1; if err != nil { convertErrors += 1 }; lock.unlock()
        guard err == nil, let ch = out.floatChannelData else { return }
        let n = Int(out.frameLength)
        let chunk = UnsafeBufferPointer(start: ch[0], count: n)
        lock.lock(); samples.append(contentsOf: chunk); lock.unlock()
        if n > 0, let cb = onLevel {
            var sum: Float = 0
            for v in chunk { sum += v * v }
            let rms = (sum / Float(n)).squareRoot()
            let level = min(1, max(0, (20 * log10(max(rms, 1e-5)) + 50) / 40)) // -50 dB..-10 dB -> 0..1
            DispatchQueue.main.async { cb(level) }
        }
    }

    /// Points the input at `device` and returns the input's format, read after the switch. A device other
    /// than last time gets a fresh engine: a used engine keeps its old formats after a switch, and a tap
    /// installed with a stale format raises an exception. nil (no input device at all) changes nothing.
    /// nil: the system default, on a fresh engine left alone (setting the default device explicitly gives a
    /// tap that never receives audio).
    private func use(_ device: AudioDeviceID?) -> AVAudioFormat {
        if device == nil {
            // A fresh engine whenever the system default changed (AirPods in or out): the old one stays
            // bound to the device that was default when it was made, and gets silence from it.
            let now = Self.defaultInput()
            if engineDevice != nil || now != defaultAtEngine { engine = AVAudioEngine(); engineDevice = nil; defaultAtEngine = now }
        }
        if var id = device, id != engineDevice {
            engine = AVAudioEngine()
            engineDevice = nil
            if let unit = engine.inputNode.audioUnit {
                let err = AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
                                               &id, UInt32(MemoryLayout<AudioDeviceID>.size))
                if err == noErr { engineDevice = id } else { log("mic select failed (\(err))") }
            }
        }
        return engine.inputNode.outputFormat(forBus: 0)
    }

    /// The system's default input device right now.
    static func defaultInput() -> AudioDeviceID? {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var id = AudioDeviceID(kAudioObjectUnknown), size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let err = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &id)
        return err == noErr && id != kAudioObjectUnknown ? id : nil
    }

    /// The audio device with this UID, nil if it isn't connected.
    static func device(uid: String) -> AudioDeviceID? {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyTranslateUIDToDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var cfUID = uid as CFString
        var id = AudioDeviceID(kAudioObjectUnknown), size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let err = withUnsafePointer(to: &cfUID) {
            AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address,
                                       UInt32(MemoryLayout<CFString>.size), $0, &size, &id)
        }
        return err == noErr && id != kAudioObjectUnknown ? id : nil
    }

    func stop() -> [Float] {
        if running {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
            running = false
        }
        lock.lock(); defer { lock.unlock() }
        log("recorded \(buffers) buffers, \(convertErrors) convert errors, \(samples.count) samples")
        buffers = 0; convertErrors = 0
        let s = samples; samples.removeAll()
        return s
    }
}

extension AVAudioPCMBuffer {
    /// A recording (16 kHz mono Float32 samples) as a buffer in that format.
    static func mono16k(_ samples: [Float]) -> AVAudioPCMBuffer {
        let fmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false)!
        let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(samples.count))!
        buf.frameLength = buf.frameCapacity
        samples.withUnsafeBufferPointer { buf.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count) }
        return buf
    }
}

/// Saves a recording as a 16 kHz mono 16-bit WAV in recordings/, for the A/B harness (`Dictate --ab`).
/// Opt-in through `keepRecordingsForAB`.
/// Arabic dictations go to recordings/arabic/, which `--ab` (top-level files only, English models) skips.
func saveRecordingForAB(_ samples: [Float], arabic: Bool) {
    let date = Date()
    DispatchQueue.global(qos: .utility).async {
        do {
            let dir = appSupport.appendingPathComponent(arabic ? "recordings/arabic" : "recordings", isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = "yyyy-MM-dd-HHmmss-SSS"
            let wav: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16000, AVNumberOfChannelsKey: 1,
                                      AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false]
            let file = try AVAudioFile(forWriting: dir.appendingPathComponent(f.string(from: date) + ".wav"), settings: wav,
                                       commonFormat: .pcmFormatFloat32, interleaved: false)
            try file.write(from: .mono16k(samples))
        } catch {
            log("recording save failed: \(errorKind(error))")
        }
    }
}
