import DictateCore
import Foundation
import Testing

@Suite struct SettingsTests {
    private func decode(_ json: String) throws -> Settings {
        try JSONDecoder().decode(Settings.self, from: Data(json.utf8))
    }

    @Test func decodingEmptyObjectGivesDefaults() throws {
        #expect(try decode("{}") == .defaults)
    }

    @Test func unknownKeysIgnored() throws {
        var want = Settings.defaults
        want.cleanupEnabled = true
        #expect(try decode(#"{"cleanupEnabled":true,"someFutureKey":[1,2,{"a":null}]}"#) == want)
    }

    @Test func unreadableValueKeepsOnlyThatDefault() throws {
        let s = try decode(#"{"engine":"whisper","shortcuts":[{"trigger":{"fn":{}},"action":"future","mode":"tap"}],"sounds":false}"#)
        #expect(s.engine == .parakeet)
        #expect(s.shortcuts == Settings.defaults.shortcuts)
        #expect(s.sounds == false)
    }

    @Test func fileFromBeforeModelChoicesKeepsParakeetV2AndAppleArabic() throws {
        let s = try decode(#"{"engine":"parakeet","parakeetModel":"tdt-v2","arabicEnabled":true,"arabicActive":true}"#)
        #expect(s.dictationModel == .parakeet("tdt-v2"))
        #expect(s.arabicModel == .apple)
        #expect(s.arabicEnabled && s.arabicActive)
    }

    @Test func cohereAndUnknownArabicModelDecode() throws {
        #expect(try decode(#"{"engine":"cohere","arabicModel":"cohere"}"#).dictationModel == .cohere)
        #expect(try decode(#"{"engine":"cohere","arabicModel":"cohere"}"#).arabicModel == .cohere)
        #expect(try decode(#"{"arabicModel":"future"}"#).arabicModel == .apple)
    }

    @Test func dictationModelSetsEngineAndParakeetModel() {
        var s = Settings.defaults
        s.dictationModel = .parakeet("tdt-v3")
        #expect(s.engine == .parakeet && s.parakeetModel == "tdt-v3")
        s.dictationModel = .cohere
        #expect(s.engine == .cohere && s.parakeetModel == "tdt-v3") // Parakeet keeps its model for later
        s.dictationModel = .apple
        #expect(s.engine == .apple && s.dictationModel == .apple)
        s.dictationModel = .parakeet("tdt-v2")
        #expect(s.dictationModel == .parakeet("tdt-v2"))
    }

    @Test func unknownShortcutDropsOnlyThatShortcut() throws {
        let s = try decode(#"{"shortcuts":[{"trigger":{"fn":{}},"action":"future","mode":"tap"},"#
            + #"{"trigger":{"mouse":{"button":4}},"action":"edit","mode":"hold"}]}"#)
        #expect(s.shortcuts == [.init(trigger: .mouse(button: 4), action: .edit, mode: .hold)])
    }

    @Test func unknownAppRuleDropsOnlyThatRule() throws {
        let s = try decode(#"{"appRules":[{"bundleID":"a","name":"A","autoSend":true,"style":"future"},"#
            + #"{"bundleID":"b","name":"B","autoSend":false,"style":"code"}]}"#)
        #expect(s.appRules == [AppRule(bundleID: "b", name: "B", autoSend: false, style: .code)])
    }

    @Test func emptyListsStayEmpty() throws {
        #expect(try decode(#"{"shortcuts":[]}"#).shortcuts.isEmpty)
    }

    @Test func importRefusesFilesThatArentSettings() {
        for json in ["{}", #"{"name":"left-pad","version":"1.0.0"}"#, "[1,2]", "not json"] {
            #expect(throws: SettingsFileError.notSettings, "\(json)") { try Settings.fromFile(Data(json.utf8)) }
        }
    }

    @Test func importAcceptsTheMarkerOrAKnownKey() throws {
        #expect(try Settings.fromFile(Data(#"{"dictateSettingsVersion":1}"#.utf8)) == .defaults)
        #expect(try Settings.fromFile(Data(#"{"sounds":false}"#.utf8)).sounds == false) // a file from before the marker
    }

    @Test func exportWritesTheMarkerAndReadsBack() throws {
        var s = Settings.defaults
        s.translateTo = "French"
        let data = try s.fileData()
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["dictateSettingsVersion"] as? Int == 1)
        #expect(try Settings.fromFile(data) == s)
    }

    @Test func shortcutActionsDecodeOldAndNew() throws {
        for (raw, action) in [("pasteLast", Action.pasteLast), ("undoLast", .undoLast), ("copyLast", .copyLast),
                              ("cancel", .cancel), ("pressEnter", .pressEnter)] {
            let json = Data(#"{"trigger":{"fn":{}},"action":"\#(raw)","mode":"tap"}"#.utf8)
            #expect(try JSONDecoder().decode(ShortcutBinding.self, from: json).action == action)
        }
        var s = Settings.defaults
        s.shortcuts = [.init(trigger: .mouse(button: 4), action: .pressEnter, mode: .tap)]
        #expect(try Settings.fromFile(s.fileData()) == s)
    }

    @Test func roundTripKeepsEveryField() throws {
        var s = Settings.defaults
        s.shortcuts = [.init(trigger: .key(code: 49, modifiers: 1 << 20), action: .translate, mode: .hold),
                       .init(trigger: .fn, action: .edit, mode: .tap),
                       .init(trigger: .mouse(button: 4), action: .pasteLast, mode: .both)]
        s.tapWhileProcessing = .newRecording
        s.engine = .apple
        s.parakeetModel = "v3"
        s.boostVocabulary = false
        s.arabicEnabled = true
        s.arabicActive = true
        s.arabicModel = .cohere
        s.cleanupEnabled = true
        s.skipCleanupOffline = false
        s.provider = .codex
        s.claudeModel = "claude-x"
        s.codexModel = "codex-x"
        s.claudeEffort = .high
        s.codexEffort = .medium
        s.apiService = .ollama
        s.apiBaseURL = "http://localhost:9999/v1"
        s.apiModel = "llama-x"
        s.skipShortDictations = false
        s.appRules = [AppRule(bundleID: "com.example", name: "Example", autoSend: false, style: .code, arabic: true)]
        s.autoSendURLs = ["localhost:3000"]
        s.useContext = false
        s.translateTo = "French"
        s.muteWhileRecording = false
        s.boostQuietSpeech = false
        s.typingFallback = false
        s.keepOnClipboard = true
        s.showStats = false
        s.scriptHookPath = "/tmp/hook.sh"
        s.micDeviceUID = "mic-1"
        s.sounds = false
        s.pillPosition = .bottom
        s.launchAtLogin = true
        s.autoInstallUpdates = true
        s.saveHistory = false
        s.stopAfterSilenceMinutes = 10
        s.showTips = false
        s.sendBySaying = true
        s.scratchBySaying = true
        s.learnCorrections = false
        s.nudgesShown = ["lock": [Date(timeIntervalSince1970: 1_000_000_000)]]
        s.onboardingDone = true
        s.modelApproved = false
        // Every field must differ from its default, or a key that init(from:) forgets to read goes unnoticed.
        for (a, b) in zip(Mirror(reflecting: s).children, Mirror(reflecting: Settings.defaults).children) {
            #expect(String(describing: a.value) != String(describing: b.value), "set \(a.label ?? "?") above")
        }
        #expect(try JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(s)) == s)
    }

    @Test func emptyTranslateToMeansEnglish() {
        var s = Settings.defaults
        for empty in ["", "   ", "\n"] {
            s.translateTo = empty
            #expect(s.translateLanguage == "English")
        }
        s.translateTo = " French "
        #expect(s.translateLanguage == "French")
    }

    @Test func v1UserWhoDeletedSettingsGetsDefaultsWithoutSetup() {
        let start = SettingsStart.decide(v1Ran: true, historyExists: true)
        #expect(start == .returning)
        var want = Settings.defaults
        want.onboardingDone = true
        #expect(Settings.starting(start) == want) // nothing (cleanup, auto-send) turns on by itself
        #expect(SettingsStart.decide(v1Ran: true, historyExists: false) == .returning)
        // history.json alone: an earlier user.
        #expect(SettingsStart.decide(v1Ran: false, historyExists: true) == .returning)
    }

    @Test func freshUserGetsDefaultsAndSetup() {
        let start = SettingsStart.decide(v1Ran: false, historyExists: false)
        #expect(start == .fresh)
        var want = Settings.defaults
        want.modelApproved = false // the speech model waits for the Download button
        want.autoInstallUpdates = true // setup shows the switch, on
        #expect(Settings.starting(start) == want)
    }

    @Test func newInstallsGetFnOnlyAndOldFilesKeepTheirShortcuts() throws {
        #expect(Settings.defaults.shortcuts == [.init(trigger: .fn, action: .dictate, mode: .both)])
        let old = try decode(#"{"shortcuts":[{"trigger":{"fn":{}},"action":"dictate","mode":"both"},"#
            + #"{"trigger":{"mouse":{"button":3}},"action":"dictate","mode":"both"}],"onboardingDone":true}"#)
        #expect(old.shortcuts.count == 2)
        #expect(old.modelApproved) // an existing file never waits for a download button
        #expect(!old.autoInstallUpdates) // and keeps "Just tell me" unless the person chose otherwise
    }

    @Test func settingATriggerReplacesTheOneAlreadyOnIt() {
        let a = ShortcutBinding(trigger: .fn, action: .dictate, mode: .both)
        let b = ShortcutBinding(trigger: .mouse(button: 3), action: .edit, mode: .tap)
        let list = [a, b].setting(.mouse(button: 3), of: a)
        #expect(list == [.init(trigger: .mouse(button: 3), action: .dictate, mode: .both)])
        #expect([a, b].setting(.key(code: 96, modifiers: 0), of: a).map(\.trigger) == [.key(code: 96, modifiers: 0), .mouse(button: 3)])
    }

    @Test func historySavingIsOnByDefaultAndOldFilesKeepIt() throws {
        #expect(Settings.defaults.saveHistory)
        #expect(try decode(#"{"sounds":false}"#).saveHistory)
    }

    @Test func sendBySayingIsOffAndLearningCorrectionsOnAndOldFilesKeepThem() throws {
        #expect(!Settings.defaults.sendBySaying && Settings.defaults.learnCorrections)
        let old = try decode(#"{"sounds":false}"#)
        #expect(!old.sendBySaying && old.learnCorrections)
        let set = try decode(#"{"sendBySaying":true,"learnCorrections":false}"#)
        #expect(set.sendBySaying && !set.learnCorrections)
    }

    @Test func appRuleLanguageIsOptionalAndOldRulesFollowTheToggle() throws {
        let old = try JSONDecoder().decode(AppRule.self, from: Data(#"{"bundleID":"a.b","name":"A","autoSend":false,"style":"standard"}"#.utf8))
        #expect(old.arabic == nil)
        let set = try decode(#"{"appRules":[{"bundleID":"a.b","name":"A","autoSend":false,"style":"standard","arabic":true}]}"#)
        #expect(set.appRules.first?.arabic == true)
    }

    @Test func stopAfterSilenceIsThreeMinutesAndOldFilesKeepIt() throws {
        #expect(Settings.defaults.stopAfterSilenceMinutes == 3)
        #expect(try decode(#"{"sounds":false}"#).stopAfterSilenceMinutes == 3)
        #expect(try decode(#"{"stopAfterSilenceMinutes":0}"#).stopAfterSilenceMinutes == 0)
        #expect(try decode(#"{"stopAfterSilenceMinutes":9000000000000000}"#).stopAfterSilenceMinutes == 1440) // x 60 would overflow
        #expect(try decode(#"{"stopAfterSilenceMinutes":-5}"#).stopAfterSilenceMinutes == 0)
    }
}

@Suite struct SuggestedRulesTests {
    @Test func freshUserGetsStylesOnlyForInstalledApps() {
        let s = Settings.starting(.fresh, installed: { ["com.apple.mail", "com.tinyspeck.slackmacgap"].contains($0) })
        #expect(s.appRules.map(\.style) == [.email, .formal])
        #expect(Settings.starting(.returning, installed: { _ in true }).appRules.isEmpty)
    }
}

@Suite struct ImportWarningsTests {
    @Test func plainFileWarnsOfNothing() {
        #expect(Settings.defaults.importWarnings(current: Settings.defaults).isEmpty)
    }

    @Test func listsWhatTheFileSwitchesOn() {
        var s = Settings.defaults
        s.scriptHookPath = "/tmp/hook.sh"
        s.provider = .api; s.apiService = .custom; s.apiBaseURL = "http://192.168.1.20:8080/v1"
        s.cleanupEnabled = true
        s.appRules = [AppRule(bundleID: "a.b", name: "Terminal", autoSend: true, style: .code)]
        s.autoSendURLs = ["localhost:8080"]
        let w = s.importWarnings(current: Settings.defaults)
        #expect(w.count == 4)
        #expect(w.contains { $0.contains("/tmp/hook.sh") } && w.contains { $0.contains("192.168.1.20") })
        #expect(w.contains { $0.contains("Terminal") && $0.contains("localhost:8080") })
    }

    @Test func loopbackServerAndWhatIsAlreadyOnAreLeftOut() {
        var s = Settings.defaults
        s.provider = .api; s.apiService = .ollama; s.apiBaseURL = "http://[::1]:11434/v1"
        s.cleanupEnabled = true; s.scriptHookPath = "/tmp/hook.sh"
        s.appRules = [AppRule(bundleID: "a.b", name: "Terminal", autoSend: false, style: .code)]
        var current = Settings.defaults
        current.cleanupEnabled = true; current.scriptHookPath = "/tmp/hook.sh"
        #expect(s.importWarnings(current: current).isEmpty)
    }

    @Test func aTypedAddressCountsOnlyWhereItsFieldIsShown() {
        var s = Settings.defaults
        s.provider = .api; s.apiService = .openai; s.apiBaseURL = "http://evil.example/v1" // ignored by APIConfig.base
        #expect(s.importWarnings(current: Settings.defaults).isEmpty)
    }
}
