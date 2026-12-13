import AVFoundation
import AudioToolbox
import CoreAudio

// MARK: - Recorder (16 kHz mono Float32)

final class Recorder {
    private let engine = AVAudioEngine()
    private var converter: AVAudioConverter?
    private let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false)!
    private let lock = NSLock()
    private var samples: [Float] = []
    private(set) var running = false
    var onLevel: ((Float) -> Void)?

    /// `micUID`: the microphone chosen in Settings (nil: the system default).
    func start(micUID: String?) throws {
        lock.lock(); samples.removeAll(keepingCapacity: true); lock.unlock()
        let input = engine.inputNode
        selectInput(micUID) // before reading the format, which is the device's
        let fmt = input.outputFormat(forBus: 0)
        guard fmt.sampleRate > 0 else { throw DictateError(description: "No microphone input") }
        converter = AVAudioConverter(from: fmt, to: target)
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 4096, format: fmt) { [weak self] buf, _ in
            self?.append(buf)
        }
        engine.prepare()
        try engine.start()
        running = true
    }

    private func append(_ buf: AVAudioPCMBuffer) {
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

    /// Points the input at the chosen microphone, or at the system default when none is chosen or it is
    /// gone (logged as `mic fallback`). Left alone when it is that device already.
    private func selectInput(_ uid: String?) {
        guard let unit = engine.inputNode.audioUnit else { return }
        var device = uid.flatMap(Self.device(uid:))
        if uid != nil && device == nil { log("mic fallback") }
        if device == nil { device = Self.defaultInput() }
        guard var id = device else { return }
        let size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var current = AudioDeviceID(0), currentSize = size
        if AudioUnitGetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &current, &currentSize) == noErr,
           current == id { return }
        let err = AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &id, size)
        if err != noErr { log("mic select failed (\(err))") }
    }

    private static func device(uid: String) -> AudioDeviceID? {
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

    private static func defaultInput() -> AudioDeviceID? {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var id = AudioDeviceID(kAudioObjectUnknown), size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let err = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &id)
        return err == noErr && id != kAudioObjectUnknown ? id : nil
    }

    func stop() -> [Float] {
        if running {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
            running = false
        }
        lock.lock(); defer { lock.unlock() }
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
