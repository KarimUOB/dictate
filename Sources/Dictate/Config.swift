import Foundation

// MARK: - Config

let kFn = 63     // kVK_Function, arrives as flagsChanged
let kSpace = 49
let kTab = 48
let kEscape = 53
let maxHistory = 100
let appSupport = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("Library/Application Support/Dictate", isDirectory: true)
