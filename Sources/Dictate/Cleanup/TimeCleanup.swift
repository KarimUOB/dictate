import DictateCore
import Foundation

// MARK: - Clean-up timing (hidden): `Dictate --time-cleanup claude|codex [runs]`
// Sends sample dictations through the same path a real one takes (the waiting `claude`, the codex server)
// with the recommended model, and prints each one's time. Doesn't start the app. Each run uses the plan's quota.

enum TimeCleanup {
    static func main(_ args: [String]) -> Never {
        guard let i = args.firstIndex(of: "--time-cleanup"), i + 1 < args.count,
              let p = Provider(rawValue: args[i + 1]), p.isCLI else {
            print("usage: Dictate --time-cleanup claude|codex [runs]")
            exit(2)
        }
        let runs = (i + 2 < args.count ? Int(args[i + 2]) : nil) ?? 3
        let samples = ["um so can you uh send me the report by friday, no wait, thursday",
                       "okay so basically I think we should uh we should move the meeting to like three pm because um sara can't make it earlier",
                       "hi ashley thanks for the notes I'll send the revised plan tomorrow morning best sam"]
        LoginShell.capturePATH()
        let cli = WarmCLI(p)
        cli.refresh(.init(model: ModelCatalog.recommendedModel(p), effort: ModelCatalog.recommendedEffort(p),
                          systemPrompt: Prompts.cleanupSystem(hints: "")))
        Task {
            try? await Task.sleep(for: .seconds(3)) // as in the app: the tool has been waiting since launch
            for n in 0..<runs {
                let raw = samples[n % samples.count], started = Date()
                do {
                    let out = try await cli.run(userMessage(CleanupInput(transcript: raw, style: .standard, context: nil)), jobID: UUID())
                    print(String(format: "%@ %.2fs: %@", p.rawValue, Date().timeIntervalSince(started), out.replacingOccurrences(of: "\n", with: " / ")))
                } catch {
                    print(String(format: "%@ failed after %.2fs: %@", p.rawValue, Date().timeIntervalSince(started), WarmCLI.kind(error)))
                }
                try? await Task.sleep(for: .seconds(2))
            }
            exit(0)
        }
        dispatchMain()
    }
}
