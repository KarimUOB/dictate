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
        s.appRules = [AppRule(bundleID: "com.example", name: "Example", autoSend: false, style: .code)]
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
        s.keepRecordingsForAB = true
        s.onboardingDone = true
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

    @Test func newUserGetsDefaults() {
        #expect(Settings.migrated(existingUser: false, oldCleanup: nil, oldAutoSend: nil, t3Port: 3773) == .defaults)
    }

    @Test func existingUserKeepsCleanupAndT3AutoSend() {
        let s = Settings.migrated(existingUser: true, oldCleanup: nil, oldAutoSend: nil, t3Port: 3773)
        #expect(s.cleanupEnabled == true)
        #expect(s.appRules == [AppRule(bundleID: "com.t3tools.t3code", name: "T3 Code", autoSend: true, style: .standard)])
        #expect(s.autoSendURLs == ["localhost:3773"])
        #expect(s.onboardingDone == true)
        #expect(Settings.migrated(existingUser: true, oldCleanup: true, oldAutoSend: true, t3Port: 4100).autoSendURLs == ["localhost:4100"])
    }

    @Test func preV1UserIsMigrated() {
        #expect(SettingsStart.decide(preV1Defaults: true, v1Ran: false, historyExists: true) == .migrate)
        #expect(SettingsStart.decide(preV1Defaults: true, v1Ran: false, historyExists: false) == .migrate)
        let s = Settings.starting(.migrate, oldCleanup: nil, oldAutoSend: nil, t3Port: 3773)
        #expect(s == Settings.migrated(existingUser: true, oldCleanup: nil, oldAutoSend: nil, t3Port: 3773))
    }

    @Test func v1UserWhoDeletedSettingsGetsDefaultsWithoutSetup() {
        // The pre-v1 keys are still there, but v1 wrote settings here before: nothing turns on by itself.
        let start = SettingsStart.decide(preV1Defaults: true, v1Ran: true, historyExists: true)
        #expect(start == .returning)
        var want = Settings.defaults
        want.onboardingDone = true
        #expect(Settings.starting(start, oldCleanup: true, oldAutoSend: true, t3Port: 3773) == want)
        #expect(SettingsStart.decide(preV1Defaults: false, v1Ran: true, historyExists: false) == .returning)
    }

    @Test func freshUserGetsDefaultsAndSetup() {
        let start = SettingsStart.decide(preV1Defaults: false, v1Ran: false, historyExists: false)
        #expect(start == .fresh)
        #expect(Settings.starting(start, oldCleanup: nil, oldAutoSend: nil, t3Port: 3773) == .defaults)
    }

    @Test func unreadableSettingsFileMeansV1RanHere() {
        // settings.json.bad (or an unreadable settings.json) is passed as v1Ran: never a migration.
        #expect(SettingsStart.decide(preV1Defaults: true, v1Ran: true, historyExists: false) == .returning)
        #expect(SettingsStart.decide(preV1Defaults: false, v1Ran: true, historyExists: false) == .returning)
        // history.json alone (no pre-v1 keys): an earlier user, cleanup stays off.
        #expect(SettingsStart.decide(preV1Defaults: false, v1Ran: false, historyExists: true) == .returning)
        #expect(Settings.starting(.returning, oldCleanup: nil, oldAutoSend: nil, t3Port: 3773).cleanupEnabled == false)
    }

    @Test func existingUserWhoTurnedThingsOff() {
        let s = Settings.migrated(existingUser: true, oldCleanup: false, oldAutoSend: false, t3Port: 3773)
        #expect(s.cleanupEnabled == false)
        #expect(s.appRules.isEmpty)
        #expect(s.autoSendURLs.isEmpty)
        #expect(s.onboardingDone == true)
    }
}

@Suite struct SuggestedRulesTests {
    @Test func freshUserGetsStylesOnlyForInstalledApps() {
        let s = Settings.starting(.fresh, oldCleanup: nil, oldAutoSend: nil, t3Port: 3773,
                                  installed: { ["com.apple.mail", "com.tinyspeck.slackmacgap"].contains($0) })
        #expect(s.appRules.map(\.style) == [.email, .formal])
        #expect(Settings.starting(.returning, oldCleanup: nil, oldAutoSend: nil, t3Port: 3773, installed: { _ in true }).appRules.isEmpty)
    }
}
