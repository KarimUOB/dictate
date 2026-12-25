import DictateCore
import Foundation
import Testing

@Suite struct SetupTests {
    @Test func downloadNeedsItsSizePlusOneGB() {
        #expect(DiskSpace.needed(mb: 450) == 1_450_000_000)
        #expect(DiskSpace.enough(available: 1_450_000_000, mb: 450))
        #expect(!DiskSpace.enough(available: 1_449_999_999, mb: 450))
        #expect(!DiskSpace.enough(available: 0, mb: 590))
    }

    @Test func everyDownloadHasASizeAndAppleHasNone() {
        #expect(DictationModel.apple.downloadMB == nil)
        #expect(DictationModel.parakeet("tdt-v2").sizeText == "About 450 MB")
        #expect(DictationModel.parakeet("tdt-v3").downloadMB == 460)
        #expect(DictationModel.cohere.downloadMB == 590)
        #expect(DictationModel.parakeet("unified-en").downloadMB == 600)
    }

    @Test func onlyDownloadsDesktopAndTranslocatedCopiesAreWrongPlaces() {
        let home = "/Users/ann"
        for p in ["/private/var/folders/x/AppTranslocation/ABC/d/Dictate.app", "/Users/ann/Downloads/Dictate.app",
                  "/Users/ann/Desktop/Dictate.app", "/Users/ann/Downloads/folder/Dictate.app"] {
            #expect(InstallLocation.isTemporary(bundlePath: p, home: home), "\(p)")
        }
        for p in ["/Applications/Dictate.app", "/Users/ann/Applications/Dictate.app", "/Users/ann/dev/dictate/build/Dictate.app",
                  "/Users/ann/DownloadsOld/Dictate.app", "/Users/bob/Downloads/Dictate.app"] {
            #expect(!InstallLocation.isTemporary(bundlePath: p, home: home), "\(p)")
        }
    }

    @Test func destinationIsTheSystemApplicationsFolderWhenWritable() {
        #expect(InstallLocation.destination(home: "/Users/ann", systemWritable: true) == "/Applications/Dictate.app")
        #expect(InstallLocation.destination(home: "/Users/ann", systemWritable: false) == "/Users/ann/Applications/Dictate.app")
    }

    @Test func onlyANewerOrUnreadableBuildReplacesTheInstalledOne() {
        #expect(InstallLocation.shouldInstall(ourBuild: "113", existingBuild: nil))
        #expect(InstallLocation.shouldInstall(ourBuild: "113", existingBuild: "112"))
        #expect(!InstallLocation.shouldInstall(ourBuild: "113", existingBuild: "113"))
        #expect(!InstallLocation.shouldInstall(ourBuild: "113", existingBuild: "120"))
        #expect(InstallLocation.shouldInstall(ourBuild: "113", existingBuild: "abc"))
        #expect(InstallLocation.shouldInstall(ourBuild: nil, existingBuild: "113"))
    }

    private let files = FileManager.default

    /// A new folder holding a fake app with a nested file, a relative link and quarantine marks.
    private func fakeApp() throws -> (root: URL, app: URL) {
        let root = files.temporaryDirectory.appendingPathComponent("SetupTests-\(UUID().uuidString)")
        let app = root.appendingPathComponent("Source.app"), nested = app.appendingPathComponent("Contents/file")
        try files.createDirectory(at: nested.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("new".utf8).write(to: nested)
        try files.createSymbolicLink(atPath: app.appendingPathComponent("link").path, withDestinationPath: "Contents/file")
        for path in [app.path, nested.path] { #expect(setxattr(path, "com.apple.quarantine", "x", 1, 0, 0) == 0) }
        return (root, app)
    }

    private func leftovers(in folder: URL) throws -> [String] {
        try files.contentsOfDirectory(atPath: folder.path).filter { $0.hasPrefix(".Dictate-moving-") }
    }

    @Test func installCopiesTheAppWithoutQuarantine() throws {
        let (root, app) = try fakeApp()
        defer { try? files.removeItem(at: root) }
        let dest = root.appendingPathComponent("Applications/Dictate.app")
        try InstallLocation.install(from: app, to: dest)
        #expect(try String(contentsOf: dest.appendingPathComponent("Contents/file"), encoding: .utf8) == "new")
        #expect(try files.destinationOfSymbolicLink(atPath: dest.appendingPathComponent("link").path) == "Contents/file")
        for path in [dest.path, dest.appendingPathComponent("Contents/file").path] {
            #expect(getxattr(path, "com.apple.quarantine", nil, 0, 0, 0) == -1)
        }
        #expect(try leftovers(in: dest.deletingLastPathComponent()).isEmpty)
        #expect(getxattr(app.path, "com.apple.quarantine", nil, 0, 0, 0) == 1) // the source is untouched
        #expect(try String(contentsOf: app.appendingPathComponent("Contents/file"), encoding: .utf8) == "new")
    }

    @Test func installReplacesAnExistingApp() throws {
        let (root, app) = try fakeApp()
        defer { try? files.removeItem(at: root) }
        let dest = root.appendingPathComponent("Dictate.app")
        try files.createDirectory(at: dest, withIntermediateDirectories: true)
        try Data().write(to: dest.appendingPathComponent("old"))
        try InstallLocation.install(from: app, to: dest)
        #expect(!files.fileExists(atPath: dest.appendingPathComponent("old").path))
        #expect(files.fileExists(atPath: dest.appendingPathComponent("Contents/file").path))
    }

    @Test func aFailedInstallLeavesTheExistingAppAlone() throws {
        let (root, _) = try fakeApp()
        defer { try? files.removeItem(at: root) }
        let dest = root.appendingPathComponent("Dictate.app")
        try files.createDirectory(at: dest, withIntermediateDirectories: true)
        try Data().write(to: dest.appendingPathComponent("old"))
        #expect(throws: (any Error).self) { try InstallLocation.install(from: root.appendingPathComponent("Missing.app"), to: dest) }
        #expect(files.fileExists(atPath: dest.appendingPathComponent("old").path))
        #expect(try leftovers(in: root).isEmpty)
    }
}
