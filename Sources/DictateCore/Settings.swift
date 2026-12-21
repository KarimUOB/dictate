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
public enum PillPosition: String, Codable, CaseIterable, Sendable {
    case auto, top, bottom, topLeft, topRight, left, right, bottomLeft, bottomRight

    /// Where it sits on the screen: 0, 0.5 or 1 across and down (down from the top).
    public var unit: (x: Double, y: Double) {
        switch self {
        case .auto, .top: (0.5, 0)
        case .topLeft: (0, 0)
        case .topRight: (1, 0)
        case .left: (0, 0.5)
        case .right: (1, 0.5)
        case .bottomLeft: (0, 1)
        case .bottom: (0.5, 1)
        case .bottomRight: (1, 1)
        }
    }

    /// The spot nearest a point (the pill's centre as 0...1 of the visible screen, y from the top). Each axis
    /// snaps to an edge or the middle; the dead centre is no spot, so its axis further from the middle goes to
    /// its nearer edge (a tie: the vertical one). Never `.auto`.
    public static func nearest(x: Double, y: Double) -> PillPosition {
        func snap(_ v: Double) -> Double { v < 1.0 / 3 ? 0 : v > 2.0 / 3 ? 1 : 0.5 }
        var (sx, sy) = (snap(x), snap(y))
        if sx == 0.5 && sy == 0.5 {
            if abs(y - 0.5) >= abs(x - 0.5) { sy = y < 0.5 ? 0 : 1 } else { sx = x < 0.5 ? 0 : 1 }
        }
        return allCases.first { $0 != .auto && $0.unit == (sx, sy) }!
    }
}
public enum Action: String, Codable, CaseIterable, Sendable { case dictate, dictateArabic, edit, translate, pasteLast, undoLast, copyLast, cancel, pressEnter }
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
    public var arabic: Bool? // nil = follow the Arabic toggle, true = always Arabic, false = always English
    public init(bundleID: String, name: String, autoSend: Bool, style: Style, arabic: Bool? = nil) {
        self.bundleID = bundleID; self.name = name; self.autoSend = autoSend; self.style = style; self.arabic = arabic
    }
}

public extension [ShortcutBinding] {
    /// These with `b` on trigger `t`; another shortcut already on `t` is removed (one action per trigger).
    func setting(_ t: Trigger, of b: ShortcutBinding) -> [ShortcutBinding] {
        var list = filter { $0.trigger != t || $0 == b }
        if let i = list.firstIndex(of: b) { list[i].trigger = t }
        return list
    }
}

/// A dictation model as Settings lists it: Apple's, a Parakeet model (its `parakeetModel` id), or Cohere.
public enum DictationModel: Hashable, Sendable { case apple, parakeet(String), cohere }

/// Everything in settings.json. The defaults are the values written here.
public struct Settings: Codable, Equatable, Sendable {
    public var shortcuts: [ShortcutBinding] = [.init(trigger: .fn, action: .dictate, mode: .both)]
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
    public var codexModel = ModelCatalog.recommendedModel(.codex)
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
    public var stopAfterSilenceMinutes = 3 // a recording with no voice for this long stops by itself; 0 = never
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
    public var saveHistory = true // the last 100 dictations are kept in history.json
    public var showTips = true // tips in the pill (nudges)
    public var sendBySaying = false // a dictation ending in "send it" or "press enter" is sent with Enter
    public var scratchBySaying = false // a dictation starting with "scratch that" replaces the one before it
    public var learnCorrections = true // a word fixed by hand right after a paste is offered to the dictionary
    public var nudgesShown: [String: [Date]] = [:] // per `Nudge` name: when it was shown (see `Nudges`)
    public var onboardingDone = false
    /// False only on a fresh install, until the user presses Download in setup: the speech model isn't
    /// downloaded before that. True for every existing settings file (a missing key keeps this default).
    public var modelApproved = true
}

public extension Settings {
    static let defaults = Settings()

    /// The API service's name for the screen: "Ollama at 192.168.1.20" when a local-model service points off this Mac.
    var apiServiceLabel: String { apiService.label(remoteHost: APIConfig(self, key: "").remoteHost) }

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
        if codexModel.isEmpty { codexModel = ModelCatalog.recommendedModel(.codex) } // older settings: "" meant the recommended one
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
        read(.stopAfterSilenceMinutes, &stopAfterSilenceMinutes)
        stopAfterSilenceMinutes = min(max(stopAfterSilenceMinutes, 0), 1440) // a day; more overflows when multiplied by 60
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
        read(.saveHistory, &saveHistory)
        read(.showTips, &showTips)
        read(.sendBySaying, &sendBySaying)
        read(.scratchBySaying, &scratchBySaying)
        read(.learnCorrections, &learnCorrections)
        read(.nudgesShown, &nudgesShown)
        read(.onboardingDone, &onboardingDone)
        read(.modelApproved, &modelApproved)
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

    /// The settings a missing or unreadable settings.json is rebuilt from (see `SettingsStart`).
    static func starting(_ start: SettingsStart, installed: (String) -> Bool = { _ in false }) -> Settings {
        var s = Settings()
        switch start {
        case .fresh: s.appRules = suggestedRules(installed: installed); s.modelApproved = false
        case .returning: s.onboardingDone = true
        }
        return s
    }
}

/// Where settings.json starts from when it is missing or unreadable.
public enum SettingsStart: Equatable, Sendable {
    /// No sign of Dictate on this Mac: the defaults, and the setup window.
    case fresh
    /// Dictate ran here before: the defaults without the setup window. Nothing (cleanup, auto-send) turns on.
    case returning

    /// `v1Ran`: Dictate wrote settings here before (its flag, or a settings.json or settings.json.bad on disk).
    /// `historyExists`: history.json exists.
    public static func decide(v1Ran: Bool, historyExists: Bool) -> SettingsStart {
        v1Ran || historyExists ? .returning : .fresh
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

    /// What this imported file would switch on that matters, in plain words, leaving out what `current` already has:
    /// a script hook, an AI server that isn't this Mac, AI clean-up, kept recordings and auto-send. Empty: import without asking.
    func importWarnings(current: Settings) -> [String] {
        var out: [String] = []
        if let path = scriptHookPath, path != current.scriptHookPath { out.append("Runs the script \(path) on every dictation.") }
        if provider == .api, apiService.showsAddress, let host = APIConfig(self, key: "").remoteHost,
           !(current.provider == .api && APIConfig(current, key: "").remoteHost == host) {
            out.append("Sends dictations to the AI server at \(host), which isn't this Mac.")
        }
        if cleanupEnabled && !current.cleanupEnabled { out.append("Turns on AI clean-up: what you say is sent to the AI it names.") }
        if keepRecordingsForAB && !current.keepRecordingsForAB { out.append("Keeps a recording of every dictation on this Mac.") }
        let apps = appRules.filter { rule in rule.autoSend && !current.appRules.contains { $0.bundleID == rule.bundleID && $0.autoSend } }
            .map { $0.name.isEmpty ? $0.bundleID : $0.name }
        let urls = autoSendURLs.filter { !current.autoSendURLs.contains($0) }
        if !apps.isEmpty || !urls.isEmpty { out.append("Presses Enter after pasting in: \((apps + urls).joined(separator: ", ")).") }
        return out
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
