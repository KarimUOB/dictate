import DictateCore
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
}
