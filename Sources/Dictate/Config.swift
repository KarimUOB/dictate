import Foundation

// MARK: - Config

let kFn: Int64 = 63          // kVK_Function, arrives as flagsChanged
let kSpace: Int64 = 49
let kMouse4: Int64 = 3       // otherMouse buttonNumber (0-based)
let fnHoldDelay: TimeInterval = 0.25 // fn held this long with no other key = push-to-talk starts
let autoSendApps: Set<String> = ["com.t3tools.t3code"] // auto-send (Enter) only in these apps
let kEscape: Int64 = 53
let holdThreshold: TimeInterval = 0.30
let maxHistory = 100
let keychainService = "dictate-t3-token"
let appSupport = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("Library/Application Support/Dictate", isDirectory: true)
let t3Home = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".t3/userdata")
