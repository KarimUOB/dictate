import AppKit
import FluidAudio

// FluidAudio's debug lines can carry transcript text: keep them out of stderr and the unified log.
AppLogger.minimumLevel = .warning
AppLogger.mirrorsToConsole = false

if CommandLine.arguments.contains("--ab") { ABHarness.main(CommandLine.arguments) } // never returns

let app = NSApplication.shared
let delegate = App()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
