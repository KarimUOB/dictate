import Foundation

// MARK: - Config

let kFn = 63     // kVK_Function, arrives as flagsChanged
let kSpace = 49
let kTab = 48
let kEscape = 53
let maxHistory = 100
/// Dictate's data folder. `DICTATE_HOME` points it elsewhere: a clean folder for tests and screenshots.
let appSupport = ProcessInfo.processInfo.environment["DICTATE_HOME"].map { URL(fileURLWithPath: $0, isDirectory: true) }
    ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Dictate", isDirectory: true)
