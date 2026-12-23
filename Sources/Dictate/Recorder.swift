import AppKit
import AVFoundation
import AudioToolbox
import CoreAudio
import DictateCore

// MARK: - Recorder (16 kHz mono Float32)

/// Main thread only, apart from `samples(from:session:)`. It never waits for the microphone: macOS can take forever to
/// open or close one (67 minutes on one Mac, after a night's sleep, with the whole app frozen), so that happens on
/// the rig's own queue. A microphone that isn't open after `patience` is given up on, with its rig.
final class Recorder {
    static let patience: TimeInterval = 5 // Bluetooth headsets need a second or two
    private var rig = MicRig()
    private var opening: [Int: (Error?) -> Void] = [:] // the sessions whose microphone hasn't answered yet
    private let lock = NSLock()
    private var samples: [Float] = []
    private var session = 0 // counts recordings, so a reader of an earlier one can't read this one
    private var running = false
    private var buffers = 0, convertErrors = 0 // for the stop log
    private var wake: NSObjectProtocol?
    var onLevel: ((Float) -> Void)?

    init() {
        wake = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) {
            [weak self] _ in self?.rig.refresh()
        }
    }

    /// Starts a recording and returns its session at once, for `samples(from:session:)`. `micUID`: the microphone chosen
    /// in Settings (nil: the system default). `opened` comes later, on the main thread, also when the recording was
    /// stopped meanwhile: nil once the microphone runs, else why it doesn't.
    @discardableResult
    func start(micUID: String?, opened: @escaping (Error?) -> Void) -> Int {
        lock.lock(); samples.removeAll(keepingCapacity: true); session += 1; let current = session; lock.unlock()
        running = true
        opening[current] = opened
        let rig = rig
        rig.open(micUID: micUID, onBuffer: { [weak self] in self?.add($0, failed: $1, session: current) }) { [weak self] error in
            DispatchQueue.main.async {
                self?.opening.removeValue(forKey: current)?(error) // nothing left to call: given up on
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.patience) { [weak self] in
            guard let self, self.opening[current] != nil else { return }
            log("mic didn't open within \(Int(Self.patience)) s: given up on")
            rig.abandon()
            self.rig = MicRig()
            let waiting = self.opening // with any later press, queued behind the stuck one
            self.opening = [:]
            for opened in waiting.values { opened(DictateError(description: "The microphone didn't respond")) }
        }
        return current
    }

    /// A copy of the recording so far from sample `start` on, while it is still recording (live words).
    /// Empty once `session`'s recording has stopped or another has started. Callable from any thread.
    func samples(from start: Int, session: Int) -> [Float] {
        lock.lock(); defer { lock.unlock() }
        guard session == self.session, start < samples.count else { return [] }
        return Array(samples[start...])
    }

    /// One converted buffer, on the audio thread. Dropped when its recording is over.
    private func add(_ chunk: [Float], failed: Bool, session: Int) {
        lock.lock()
        guard session == self.session else { lock.unlock(); return }
        buffers += 1
        if failed { convertErrors += 1 }
        samples.append(contentsOf: chunk)
        lock.unlock()
        guard !chunk.isEmpty, let cb = onLevel else { return }
        var sum: Float = 0
        for v in chunk { sum += v * v }
        let rms = (sum / Float(chunk.count)).squareRoot()
        let level = min(1, max(0, (20 * log10(max(rms, 1e-5)) + 50) / 40)) // -50 dB..-10 dB -> 0..1
        DispatchQueue.main.async { cb(level) }
    }

    /// Ends the recording and returns it. The microphone closes on its own time.
    func stop() -> [Float] {
        if running { running = false; rig.close() }
        lock.lock(); defer { lock.unlock() }
        session += 1 // late buffers belong to no recording
        log("recorded \(buffers) buffers, \(convertErrors) convert errors, \(samples.count) samples")
        buffers = 0; convertErrors = 0
        let s = samples; samples.removeAll()
        return s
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
}

/// One audio engine and the queue everything about it runs on, in order. If macOS never returns from a call, only this
/// queue is stuck: `Recorder` leaves the rig behind and makes a new one.
private final class MicRig: @unchecked Sendable {
    private let queue = DispatchQueue(label: "microphone", qos: .userInteractive)
    private let lock = NSLock()
    private var abandoned = false // guarded by `lock`; the rest is only touched on `queue` (the converter on the audio thread)
    private var engine = AVAudioEngine()
    private var engineDevice: AudioDeviceID? // the input `engine` was pointed at; nil until it has been
    private var defaultAtEngine: AudioDeviceID? // the system default input when `engine` was made for it
    private var stale = false // the next recording gets a new engine
    private var converter: AVAudioConverter?
    private let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false)!

    /// `onBuffer` gets each buffer in `target`'s format, on the audio thread, and whether converting it failed.
    /// `done` is called on `queue`; never for an abandoned rig.
    func open(micUID: String?, onBuffer: @escaping ([Float], Bool) -> Void, done: @escaping (Error?) -> Void) {
        queue.async { [self] in
            guard !isAbandoned else { return }
            do {
                do { try run(micUID, onBuffer) } catch {
                    // An engine from before a sleep or a device change can refuse its old format: once more with a new one.
                    log("mic start failed (\(errorKind(error))): trying a new engine")
                    stale = true
                    try run(micUID, onBuffer)
                }
                if !isAbandoned { done(nil) }
            } catch {
                stale = true
                if !isAbandoned { done(error) }
            }
        }
    }

    func close() {
        queue.async { [self] in
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
        }
    }

    /// The Mac slept: the engine's idea of the microphone may be out of date.
    func refresh() { queue.async { self.stale = true } }

    /// Given up on. Should macOS still return one day, the microphone is closed again.
    func abandon() {
        lock.lock(); abandoned = true; lock.unlock()
        close()
    }

    private var isAbandoned: Bool { lock.lock(); defer { lock.unlock() }; return abandoned }

    /// A chosen microphone that is gone, or gives no audio format, falls back to the system default (logged as `mic fallback`).
    private func run(_ micUID: String?, _ onBuffer: @escaping ([Float], Bool) -> Void) throws {
        if stale { engine = AVAudioEngine(); engineDevice = nil; defaultAtEngine = Recorder.defaultInput(); stale = false }
        let chosen = micUID.flatMap(Recorder.device(uid:))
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
            self?.convert(buf, onBuffer)
        }
        engine.prepare()
        try engine.start()
        log("mic \(Int(fmt.sampleRate)) Hz x\(fmt.channelCount)")
    }

    private func convert(_ buf: AVAudioPCMBuffer, _ onBuffer: ([Float], Bool) -> Void) {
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
        guard err == nil, let ch = out.floatChannelData else { return onBuffer([], true) }
        onBuffer(Array(UnsafeBufferPointer(start: ch[0], count: Int(out.frameLength))), false)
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
            let now = Recorder.defaultInput()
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
/// For development only: no switch in the app, `defaults write dev.karimarafa.dictate keepRecordings -bool YES`.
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
