import DictateCore
import FluidAudio
import Foundation

// MARK: - A/B harness (hidden): `Dictate --ab <folder>`
// Transcribes every .wav in the folder with each Parakeet model and prints one line per file per
// model: file, model, time, then text. Writes to stdout only, never the log; doesn't start the app.
// Recordings come from `keepRecordingsForAB` (recordings/); models download into models/ if missing.

enum ABHarness {
    static func main(_ args: [String]) -> Never {
        guard let i = args.firstIndex(of: "--ab"), i + 1 < args.count else {
            print("usage: Dictate --ab <folder of .wav files>")
            exit(2)
        }
        let dir = URL(fileURLWithPath: (args[i + 1] as NSString).expandingTildeInPath, isDirectory: true)
        Task {
            await run(dir)
            exit(0)
        }
        dispatchMain()
    }

    private static func run(_ dir: URL) async {
        let files = ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension.lowercased() == "wav" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        guard !files.isEmpty else { print("no .wav files in \(dir.path)"); return }
        var engines: [ParakeetEngine] = []
        for id in ParakeetEngine.models {
            let engine = ParakeetEngine(model: id)
            let t0 = Date()
            do {
                try await engine.prepare { _ in }
                engines.append(engine)
                print(String(format: "# %@ ready in %.1fs", id, Date().timeIntervalSince(t0)))
            } catch {
                print("# \(id) unavailable: \(errorKind(error))")
            }
        }
        let converter = AudioConverter()
        for file in files {
            guard let samples = try? converter.resampleAudioFile(file) else {
                print("\(file.lastPathComponent)\tunreadable")
                continue
            }
            for engine in engines {
                let t0 = Date()
                let text: String
                do { text = try await engine.transcribe(samples) } catch { text = "(failed: \(errorKind(error)))" }
                print(String(format: "%@\t%@\t%.2fs\t%@", file.lastPathComponent, engine.model, Date().timeIntervalSince(t0), text))
            }
        }
    }
}
