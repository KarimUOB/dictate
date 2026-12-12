import AVFoundation

// MARK: - Recorder (16 kHz mono Float32)

final class Recorder {
    private let engine = AVAudioEngine()
    private var converter: AVAudioConverter?
    private let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false)!
    private let lock = NSLock()
    private var samples: [Float] = []
    private(set) var running = false
    var onLevel: ((Float) -> Void)?

    func start() throws {
        lock.lock(); samples.removeAll(keepingCapacity: true); lock.unlock()
        let input = engine.inputNode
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
