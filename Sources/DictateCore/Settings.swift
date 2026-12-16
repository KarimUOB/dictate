import Foundation

public enum TapWhileProcessing: String, Codable, CaseIterable, Sendable { case skipCleanup, newRecording }
/// The dictation engine. Cohere = Cohere Transcribe 2.0 Nano, 14 languages, downloaded like Parakeet.
public enum Engine: String, Codable, CaseIterable, Sendable { case parakeet, apple, cohere }
/// Arabic's transcriber: Apple's built-in dictation model, or Cohere (the same download as dictation's).
public enum ArabicModel: String, Codable, CaseIterable, Sendable { case apple, cohere }
/// `claude` and `codex` are command-line tools; `api` is an HTTP API with the user's own key, or a local server.
public enum Provider: String, Codable, CaseIterable, Sendable {
    case claude, codex, api
    public var isCLI: Bool { self != .api }
}
public enum Effort: String, Codable, CaseIterable, Sendable { case low, medium, high }
public enum Style: String, Codable, CaseIterable, Sendable { case standard, casual, formal, email, code }
/// `auto` = the notch if the screen has one, else the top.
public enum PillPosition: String, Codable, CaseIterable, Sendable { case auto, top, bottom }
public enum Action: String, Codable, CaseIterable, Sendable { case dictate, dictateArabic, edit, translate, pasteLast }
/// `mouse(button:)` is the 0-based button number, so 3 = mouse 4.
public enum Trigger: Codable, Hashable, Sendable { case fn, key(code: Int, modifiers: UInt64), mouse(button: Int) }
public enum PressMode: String, Codable, CaseIterable, Sendable { case tap, hold, both }

public struct ShortcutBinding: Codable, Equatable, Sendable {
    public var trigger: Trigger
    public var action: Action
    public var mode: PressMode
    public init(trigger: Trigger, action: Action, mode: PressMode) {
        self.trigger = trigger; self.action = action; self.mode = mode
    }
}

public struct AppRule: Codable, Equatable, Sendable {
    public var bundleID: String
    public var name: String
    public var autoSend: Bool
    public var style: Style
    public init(bundleID: String, name: String, autoSend: Bool, style: Style) {
        self.bundleID = bundleID; self.name = name; self.autoSend = autoSend; self.style = style
    }
}

/// A dictation model as Settings lists it: Apple's, a Parakeet model (its `parakeetModel` id), or Cohere.
public enum DictationModel: Hashable, Sendable { case apple, parakeet(String), cohere }

/// Everything in settings.json. The defaults are the values written here.
public struct Settings: Codable, Equatable, Sendable {
    public var shortcuts: [ShortcutBinding] = [.init(trigger: .fn, action: .dictate, mode: .both),
                                               .init(trigger: .mouse(button: 3), action: .dictate, mode: .both)]
    public var tapWhileProcessing = TapWhileProcessing.skipCleanup
    public var engine = Engine.parakeet
    public var parakeetModel = "tdt-v2"
    public var boostVocabulary = true // dictionary words boost Parakeet (extra CTC model, ~100 MB)
    public var arabicEnabled = false // "Add Arabic…" was used: the Arabic model is installed or downloading
    public var arabicActive = false // the Arabic toggle: `.dictate` uses Arabic (only while arabicEnabled)
    public var arabicModel = ArabicModel.apple
    public var cleanupEnabled = false
    public var skipCleanupOffline = true // no internet: paste the transcript, don't wait on the CLI
    public var provider = Provider.claude
    public var claudeModel = ModelCatalog.recommendedModel(.claude)
    public var codexModel = "" // "" = the recommended model
    public var claudeEffort = ModelCatalog.recommendedEffort(.claude)
    public var codexEffort = ModelCatalog.recommendedEffort(.codex)
    public var apiService = APIService.openai
    public var apiBaseURL = "" // "" = the service's default address
    public var apiModel = ""
    public var skipShortDictations = true
    public var appRules: [AppRule] = []
    public var autoSendURLs: [String] = [] // "host:port", e.g. "localhost:8080"
    public var useContext = true
    public var translateTo = "English"
    public var muteWhileRecording = true
    public var boostQuietSpeech = true
    public var typingFallback = true
    public var keepOnClipboard = false // the dictation stays on the clipboard after pasting
    public var showStats = true
    public var scriptHookPath: String? = nil
    public var micDeviceUID: String? = nil
    public var sounds = true
    public var pillPosition = PillPosition.auto
    public var launchAtLogin = false
    public var autoInstallUpdates = false
    public var keepRecordingsForAB = false
    public var onboardingDone = false
}

public extension Settings {
    static let defaults = Settings()

    /// The language the translate shortcut writes: "Translate to", or English when it is empty.
    var translateLanguage: String {
        let t = translateTo.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? "English" : t
    }

    /// `engine` and, for Parakeet, `parakeetModel` as the one choice Settings lists. Choosing Apple or
    /// Cohere keeps `parakeetModel`, so Parakeet comes back with the model it had.
    var dictationModel: DictationModel {
        get {
            switch engine {
            case .apple: return .apple
            case .parakeet: return .parakeet(parakeetModel)
            case .cohere: return .cohere
            }
        }
        set {
            switch newValue {
            case .apple: engine = .apple
            case .parakeet(let model): engine = .parakeet; parakeetModel = model
            case .cohere: engine = .cohere
            }
        }
    }

    /// Each key is read on its own: a missing or unreadable one keeps its default, so files from
    /// older and newer versions still load. A new field must get a line here.
    init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys, _ value: inout T) {
            if let v = try? c.decodeIfPresent(T.self, forKey: key) { value = v }
        }
        /// A list keeps the elements it can read; one that has elements but none readable keeps its default.
        func readEach<T: Decodable>(_ key: CodingKeys, _ value: inout [T]) {
            guard let v = try? c.decodeIfPresent([Lossy<T>].self, forKey: key) else { return }
            let readable = v.compactMap(\.value)
            if !readable.isEmpty || v.isEmpty { value = readable }
        }
        readEach(.shortcuts, &shortcuts)
        read(.tapWhileProcessing, &tapWhileProcessing)
        read(.engine, &engine)
        read(.parakeetModel, &parakeetModel)
        read(.boostVocabulary, &boostVocabulary)
        read(.arabicEnabled, &arabicEnabled)
        read(.arabicActive, &arabicActive)
        read(.arabicModel, &arabicModel)
        read(.cleanupEnabled, &cleanupEnabled)
        read(.skipCleanupOffline, &skipCleanupOffline)
        read(.provider, &provider)
        read(.claudeModel, &claudeModel)
        read(.codexModel, &codexModel)
        read(.claudeEffort, &claudeEffort)
        read(.codexEffort, &codexEffort)
        read(.apiService, &apiService)
        read(.apiBaseURL, &apiBaseURL)
        read(.apiModel, &apiModel)
        read(.skipShortDictations, &skipShortDictations)
        readEach(.appRules, &appRules)
        read(.autoSendURLs, &autoSendURLs)
        read(.useContext, &useContext)
        read(.translateTo, &translateTo)
        read(.muteWhileRecording, &muteWhileRecording)
        read(.boostQuietSpeech, &boostQuietSpeech)
        read(.typingFallback, &typingFallback)
        read(.keepOnClipboard, &keepOnClipboard)
        read(.showStats, &showStats)
        read(.scriptHookPath, &scriptHookPath)
        read(.micDeviceUID, &micDeviceUID)
        read(.sounds, &sounds)
        read(.pillPosition, &pillPosition)
        read(.launchAtLogin, &launchAtLogin)
        read(.autoInstallUpdates, &autoInstallUpdates)
        read(.keepRecordingsForAB, &keepRecordingsForAB)
        read(.onboardingDone, &onboardingDone)
    }

    /// First run with no settings.json. New users get the defaults. Existing users keep today's
    /// behaviour (cleanup on, Enter after pasting into T3) unless they had turned it off, and skip setup.
    static func migrated(existingUser: Bool, oldCleanup: Bool?, oldAutoSend: Bool?, t3Port: Int) -> Settings {
        var s = Settings()
        guard existingUser else { return s }
        s.cleanupEnabled = oldCleanup ?? true
        if oldAutoSend ?? true {
            s.appRules = [AppRule(bundleID: "com.t3tools.t3code", name: "T3 Code", autoSend: true, style: .standard)]
            s.autoSendURLs = ["localhost:\(t3Port)"]
        }
        s.onboardingDone = true
        return s
    }

    /// A new user's app styles, for the apps they have: mail apps write emails, work chat writes formally.
    /// Personal chat and social apps are left out (Standard), so nobody's texts come out stiff.
    static let suggestedStyles: [(bundleID: String, name: String, style: Style)] = [
        ("com.apple.mail", "Mail", .email), ("com.microsoft.Outlook", "Outlook", .email),
        ("com.readdle.smartemail-Mac", "Spark", .email), ("com.superhuman.electron", "Superhuman", .email),
        ("com.tinyspeck.slackmacgap", "Slack", .formal), ("com.microsoft.teams2", "Microsoft Teams", .formal),
    ]

    static func suggestedRules(installed: (String) -> Bool) -> [AppRule] {
        suggestedStyles.filter { installed($0.bundleID) }
            .map { AppRule(bundleID: $0.bundleID, name: $0.name, autoSend: false, style: $0.style) }
    }

    /// The settings a missing or unreadable settings.json is rebuilt from (see `SettingsStart`). The old
    /// values are the pre-v1 app's UserDefaults, used only for `.migrate`.
    static func starting(_ start: SettingsStart, oldCleanup: Bool?, oldAutoSend: Bool?, t3Port: Int,
                         installed: (String) -> Bool = { _ in false }) -> Settings {
        switch start {
        case .fresh:
            var s = Settings()
            s.appRules = suggestedRules(installed: installed)
            return s
        case .migrate: return migrated(existingUser: true, oldCleanup: oldCleanup, oldAutoSend: oldAutoSend, t3Port: t3Port)
        case .returning:
            var s = Settings()
            s.onboardingDone = true
            return s
        }
    }
}

/// Where settings.json starts from when it is missing or unreadable.
public enum SettingsStart: Equatable, Sendable {
    /// No sign of Dictate on this Mac: the defaults, and the setup window.
    case fresh
    /// The app from before settings.json, and v1 never ran here: its UserDefaults carried over (`migrated`).
    case migrate
    /// Dictate ran here before: the defaults without the setup window. Nothing (cleanup, auto-send) turns on.
    case returning

    /// `preV1Defaults`: the pre-v1 app's UserDefaults keys exist. `v1Ran`: v1 wrote settings here before
    /// (its flag, or a settings.json or settings.json.bad on disk). `historyExists`: history.json exists.
    public static func decide(preV1Defaults: Bool, v1Ran: Bool, historyExists: Bool) -> SettingsStart {
        if preV1Defaults && !v1Ran { return .migrate }
        return preV1Defaults || v1Ran || historyExists ? .returning : .fresh
    }
}

/// Why a file can't be imported as settings.
public enum SettingsFileError: Error, Equatable { case notSettings }

public extension Settings {
    /// Marks a file Dictate wrote, so an import can tell it from any other JSON.
    static let formatKey = "dictateSettingsVersion"

    /// settings.json and exports: the settings plus the format marker, pretty-printed with sorted keys.
    func fileData() throws -> Data {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try enc.encode(Marked(settings: self))
    }

    /// An imported file: a JSON object with the marker, or with at least one settings key (a file from before
    /// the marker), read as leniently as settings.json. Anything else, even `{}`, throws `notSettings`
    /// instead of resetting every setting to its default.
    static func fromFile(_ data: Data) throws -> Settings {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              object[formatKey] != nil || object.keys.contains(where: knownKeys.contains) else { throw SettingsFileError.notSettings }
        return try JSONDecoder().decode(Settings.self, from: data)
    }

    /// The keys settings.json can hold: the property names (the coding keys are synthesized from them).
    private static let knownKeys = Set(Mirror(reflecting: Settings()).children.compactMap(\.label))
}

/// The settings with the format marker added beside them.
private struct Marked: Encodable {
    let settings: Settings
    struct Key: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }
    func encode(to encoder: Encoder) throws {
        try settings.encode(to: encoder)
        var c = encoder.container(keyedBy: Key.self) // the same JSON object the settings went into
        try c.encode(1, forKey: Key(stringValue: Settings.formatKey))
    }
}

/// One element of a list in settings.json: nil when it can't be read (e.g. an action from a newer version).
private struct Lossy<T: Decodable>: Decodable {
    let value: T?
    init(from decoder: Decoder) throws { value = try? T(from: decoder) }
}
