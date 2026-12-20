import AppKit
import FluidAudio

// FluidAudio's debug lines can carry transcript text: keep them out of stderr and the unified log.
AppLogger.minimumLevel = .warning
AppLogger.mirrorsToConsole = false

if CommandLine.arguments.contains("--ab") { ABHarness.main(CommandLine.arguments) } // never returns
if CommandLine.arguments.contains("--time-cleanup") { TimeCleanup.main(CommandLine.arguments) } // never returns
if CommandLine.arguments.contains("--screenshots") { MainActor.assumeIsolated { Screenshots.main(CommandLine.arguments) } } // never returns

MainActor.assumeIsolated { // top-level code runs on the main thread
    let app = NSApplication.shared
    let delegate = App() // NSApplication holds its delegate weakly: this local keeps it alive while run() runs
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}
