import Foundation

// MARK: - Config

let kFn = 63     // kVK_Function, arrives as flagsChanged
let kSpace = 49
let kTab = 48
let kEscape = 53
let maxHistory = 100
/// `DICTATE_HOME`: a clean data folder for tests and screenshots. Release builds honour it only for `--screenshots`,
/// so no other process can point Dictate at a planted settings file.
let dictateHome: String? = {
    #if !DEBUG
    guard CommandLine.arguments.contains("--screenshots") else { return nil }
    #endif
    return ProcessInfo.processInfo.environment["DICTATE_HOME"]
}()
/// Dictate's data folder.
let appSupport = dictateHome.map { URL(fileURLWithPath: $0, isDirectory: true) }
    ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Dictate", isDirectory: true)
