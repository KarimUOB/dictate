import AVFoundation
import AppKit
import ApplicationServices
import DictateCore
import SwiftUI

// MARK: - First launch (spec §4 rule 4)
// One window with a live checklist: every second it re-reads the permissions, the fn key setting, the model's
// setup and the cleanup CLIs, so each row ticks itself. It ends with a "Try it" box the first dictation pastes
// into (Dictate is the front app then, and never presses Enter into itself). Shown at launch until it is
// closed, with Done or the close button; Settings → About shows it again.

extension App {
    /// Opens the setup window (one window, made on first use and released when closed).
    func openOnboarding() {
        if onboardingWindow == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: OnboardingView(app: self, setup: setup)))
            w.styleMask = [.titled, .closable, .miniaturizable]
            w.usePanelLook(title: "Set Up Dictate")
            w.isReleasedWhenClosed = false
            w.delegate = self
            w.center()
            onboardingWindow = w
        }
        NSApp.activate(ignoringOtherApps: true)
        onboardingWindow?.makeKeyAndOrderFront(nil)
    }

    /// The setup window closed: it isn't shown at launch again. Not when the app is quitting (macOS quits it
    /// to apply Input Monitoring), so setup carries on at the next launch.
    func onboardingClosed() {
        if !terminating && !Store.shared.settings.onboardingDone {
            Store.shared.settings.onboardingDone = true
            log("setup done")
        }
        DispatchQueue.main.async { self.onboardingWindow = nil } // after AppKit finishes closing it
    }
}

extension App {
    /// Starts a fresh copy of the app and quits this one (Input Monitoring only takes effect in a new process).
    func relaunch() {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "sleep 0.5; /usr/bin/open -n \"$0\"", Bundle.main.bundlePath]
        do { try p.run() } catch { log("relaunch failed: \(errorKind(error))"); return }
        NSApp.terminate(nil)
    }
}

/// What the language row offers: the choice sets the model like Settings → Transcription does.
private enum Language: CaseIterable {
    case english, european, many

    var model: DictationModel {
        switch self {
        case .english: return .parakeet("tdt-v2")
        case .european: return .parakeet("tdt-v3")
        case .many: return .cohere
        }
    }

    var title: String {
        switch self {
        case .english: return "English"
        case .european: return "English and other European languages"
        case .many: return "Arabic or many languages"
        }
    }

    var label: String { title + (model.downloadMB.map { " (\($0) MB)" } ?? "") }
}

/// System Settings panes (setup and Settings → Permissions).
enum Pane {
    static let microphone = "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone"
    static let accessibility = "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
    static let inputMonitoring = "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent"
    static let keyboard = "x-apple.systempreferences:com.apple.Keyboard-Settings.extension"

    static func open(_ pane: String) { if let url = URL(string: pane) { NSWorkspace.shared.open(url) } }

    /// The microphone prompt (shown only while access is undecided).
    static func requestMicrophone() { AVCaptureDevice.requestAccess(for: .audio) { @Sendable ok in log("mic access: \(ok)") } }

    /// Asking first puts Dictate in the list, so there is a switch to turn on.
    static func openAccessibility() {
        let ask = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(ask)
        open(accessibility)
    }

    static func openInputMonitoring() {
        _ = CGRequestListenEventAccess() // puts Dictate in the list
        open(inputMonitoring)
    }
}

/// The AI Cleanup row's three ways to connect an AI.
enum AIChoice: String, CaseIterable {
    case plan, key, local

    var title: String {
        switch self {
        case .plan: return "Claude or ChatGPT"
        case .key: return "API key"
        case .local: return "Free, on this Mac"
        }
    }
}

struct OnboardingView: View {
    let app: App
    @ObservedObject var setup: SetupStatus
    @ObservedObject var store = Store.shared
    @State private var status: Status
    @State private var tryText = ""
    @State private var testing = false
    @State private var testResult: String?
    @State private var stuckFor = 0 // seconds both permissions have been on with no shortcut working
    @State private var spaceNeeded: Int64? // the last Download found less free space than this
    @State private var signedIn: [Provider: Bool] = [:] // each installed CLI's sign-in, once known
    @State private var signInChecked: [Provider: Date] = [:]
    @State private var choice: AIChoice
    @State private var changing = false // the chooser is open although an AI already works
    @State private var keyDraft = "" // only until it is saved to the Keychain
    @State private var askService = false
    @State private var keyBusy = false
    @State private var keyNote: String?
    @State private var modelChoices: [String] = [] // the key's models, when none could be picked
    @State private var priorProvider = Provider.claude // what was chosen before a key was tried
    @State private var local: [APIService: [String]] = [:] // what Ollama and LM Studio list right now
    @FocusState private var tryFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let height: CGFloat

    /// `height`: the window's; taller for a screenshot of the whole list. `aiChoice`: the AI row's first tab.
    init(app: App, setup: SetupStatus, height: CGFloat = 740, aiChoice: AIChoice = .plan) {
        self.app = app
        _choice = State(initialValue: aiChoice)
        self.setup = setup
        self.height = height
        _status = State(initialValue: Self.read(app)) // the real state from the first frame: no ○ → ✓ flash
    }

    /// What the rows show that nothing publishes: read when the window opens, then every second.
    struct Status: Equatable {
        var mic = AVAuthorizationStatus.notDetermined
        var accessibility = false
        var inputMonitoring = false
        var fnDoesNothing: Bool? // nil: the setting can't be read
        var installed: [Provider] = [] // the cleanup CLIs found
        var appleReady = false
        var hotkey = false // the event tap is installed: shortcuts work
        /// Both permissions are on but the shortcut tap isn't: Input Monitoring only works in a new process.
        var needsRestart: Bool { accessibility && inputMonitoring && !hotkey }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                VStack(spacing: 22) {
                    CardSection("Speech") {
                        model
                        cleanup
                    }
                    CardSection("Permissions") {
                        microphone
                        accessibility
                        inputMonitoring
                    }
                    CardSection("Shortcut") {
                        shortcut
                        if usesFn { fnKey }
                    }
                    if Updater.isConfigured { CardSection("Updates") { updates } }
                    VStack(alignment: .leading, spacing: 8) {
                        SectionHeader("Your first dictation")
                        Card { tryIt }
                    }
                }
                .padding(20)
            }
            Divider()
            footer
        }
        .frame(width: 560, height: height)
        .background(PanelMaterial().ignoresSafeArea())
        .animation(reduceMotion ? nil : .snappy, value: status)
        .animation(reduceMotion ? nil : .snappy, value: setup.parakeet)
        .task {
            while !Task.isCancelled {
                poll()
                try? await Task.sleep(for: .seconds(1))
            }
        }
        .onAppear { tryFocused = true }
    }

    private func poll() {
        let s = Self.read(app)
        if s != status { status = s }
        stuckFor = s.needsRestart ? stuckFor + 1 : 0
        // Sign-in is asked when a tool first shows up, then every 5 s until it is known to be signed in.
        for p in Provider.allCases where p.isCLI {
            guard s.installed.contains(p) else { if signedIn[p] != nil { signedIn[p] = nil; signInChecked[p] = nil }; continue }
            guard signedIn[p] != true, Date().timeIntervalSince(signInChecked[p] ?? .distantPast) >= 5 else { continue }
            signInChecked[p] = Date()
            Task { signedIn[p] = await WarmCLI.signedIn(p) }
        }
    }

    /// Also what Settings → Permissions shows.
    static func read(_ app: App) -> Status {
        var s = Status()
        s.mic = AVCaptureDevice.authorizationStatus(for: .audio)
        s.accessibility = AXIsProcessTrusted()
        s.inputMonitoring = CGPreflightListenEventAccess()
        // System Settings → Keyboard → "Press 🌐 key to": 0 = Do Nothing. Missing = the default (not Do Nothing).
        s.fnDoesNothing = UserDefaults(suiteName: "com.apple.HIToolbox").map { ($0.object(forKey: "AppleFnUsageType") as? Int) == 0 }
        s.installed = Provider.allCases.filter { $0.isCLI && WarmCLI.locate($0.rawValue) != nil }
        s.appleReady = app.apple.isReady
        s.hotkey = app.tap != nil
        return s
    }

    private var usesFn: Bool { store.settings.shortcuts.contains { $0.trigger == .fn } }

    // MARK: Header and footer

    /// Every required row is done (cleanup is optional).
    private var finished: Bool {
        let speech = setup.phase(store.settings.engine).map { $0 == .ready } ?? status.appleReady
        return speech && status.mic == .authorized && status.accessibility && status.inputMonitoring && status.hotkey
            && (!usesFn || status.fnDoesNothing != false)
    }

    private var header: some View {
        HStack(spacing: 14) {
            // The app icon, drawn here: the menu-bar mark in white on the icon's coral (scripts/make-icon.swift).
            Image(nsImage: MenuBarIcon.image(.solid(levels: nil))).resizable().renderingMode(.template)
                .foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .frame(width: 48, height: 48)
                .background(LinearGradient(colors: [Color(red: 1, green: 0.48, blue: 0.30), Color(red: 0.91, green: 0.25, blue: 0.24)],
                                           startPoint: .top, endPoint: .bottom),
                            in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(finished ? "You're set" : "Welcome to Dictate").font(.title2.weight(.semibold))
                if finished {
                    Text("Press \(dictateKey) in any app and speak. Dictate lives in the menu bar, as a letter D with a small waveform inside.")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("Speak, and your words appear in the app you're using. Set these up once; each row ticks itself when it's done.")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Dictate has no Dock icon. It lives in the menu bar at the top of the screen, as a letter D with a small waveform inside.")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 24)
        .padding(.top, 18)
        .padding(.bottom, 4)
    }

    private var footer: some View {
        HStack {
            Note("Settings → About shows this again.")
            Spacer()
            Button("Tips and tricks") { app.openSettings(page: .tips) }
                .controlSize(.large)
            if finished {
                Button("Done") { app.onboardingWindow?.close() }.buttonStyle(.borderedProminent).controlSize(.large)
            } else {
                Button("Done") { app.onboardingWindow?.close() }.buttonStyle(.bordered).controlSize(.large)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    // MARK: Permissions

    private var microphone: some View {
        let off = status.mic == .denied || status.mic == .restricted
        return Step("mic", "Microphone", status.mic == .authorized ? .done : .todo) {
            Text(off ? "Turned off. Turn on Dictate in Privacy & Security → Microphone." : "So Dictate can hear you.")
        } control: {
            if status.mic == .notDetermined {
                Button("Allow") { Pane.requestMicrophone() }
            } else if off {
                Button("Open System Settings") { Pane.open(Pane.microphone) }
            }
        }
    }

    private var accessibility: some View {
        Step("accessibility", "Accessibility", status.accessibility ? .done : .todo) {
            Text("So Dictate can paste into the app you're using." + (status.accessibility ? "" : " Turn on Dictate in the list."))
        } control: {
            if !status.accessibility { Button("Open System Settings") { Pane.openAccessibility() } }
        }
    }

    private var inputMonitoring: some View {
        Step("keyboard", "Input Monitoring", status.inputMonitoring ? .done : .todo) {
            Text("So Dictate can hear its shortcut." + (status.inputMonitoring ? "" : " Turn on Dictate in the list."))
            if !status.inputMonitoring {
                Text("macOS will ask to quit and reopen Dictate. That's normal: setup continues where you left off.")
            }
        } control: {
            if !status.inputMonitoring {
                Button("Open System Settings") { Pane.openInputMonitoring() }
            } else if stuckFor >= 5 {
                Button("Restart Dictate") { app.relaunch() }
            }
        }
    }

    private var dictation: ShortcutBinding? { store.settings.shortcuts.first { $0.action == .dictate } }

    private var shortcut: some View {
        Step("command", "Dictation Shortcut", dictation == nil ? .todo : .done) {
            Text("Hold or tap it to dictate. No fn key on your keyboard? Record another shortcut, or click a mouse side button.")
        } control: {
            ShortcutRecorder(trigger: Binding(get: { dictation?.trigger }, set: { t in
                guard let t else { return }
                let list = store.settings.shortcuts
                // The same rule as Settings → Shortcuts: one action per trigger.
                store.settings.shortcuts = dictation.map { list.setting(t, of: $0) }
                    ?? list.filter { $0.trigger != t } + [.init(trigger: t, action: .dictate, mode: .both)]
            }))
        }
    }

    private var fnKey: some View {
        Step("globe", "fn Key", status.fnDoesNothing.map { $0 ? .done : .todo } ?? .optional) {
            Text("Set System Settings → Keyboard → Press 🌐 key to: Do Nothing")
        } control: {
            if status.fnDoesNothing != true { Button("Open Keyboard Settings") { Pane.open(Pane.keyboard) } }
        }
    }

    /// Offered here because few people would look for it in Settings → About.
    private var updates: some View {
        let on = store.settings.autoInstallUpdates
        return Step("arrow.down.circle", "Automatic Updates", on ? .done : .optional) {
            Text(on ? "New versions install by themselves while you're away from your Mac."
                 : "Get fixes and new features without doing anything. When off, new versions wait in Dictate's menu.")
        } control: {
            Toggle("Automatic updates", isOn: $store.settings.autoInstallUpdates).toggleStyle(.switch).labelsHidden()
        }
    }

    // MARK: Transcription and cleanup

    /// Language, then that language's speech model: nothing downloads until Download is pressed.
    private var model: some View {
        let current = store.settings.dictationModel
        let choice = Language.allCases.first { $0.model == current }
        let phase = setup.phase(store.settings.engine)
        let waiting = phase == .idle && app.awaitingApproval
        let ready = phase.map { $0 == .ready } ?? status.appleReady
        let name = store.settings.engine == .cohere ? "Cohere" : "Parakeet"
        return Step("waveform", "What do you dictate in?", ready ? .done : .todo) {
            VStack(alignment: .leading, spacing: 6) {
                Picker("Language", selection: Binding(get: { choice }, set: { c in
                    guard let c, c.model != current else { return }
                    var s = store.settings
                    s.dictationModel = c.model
                    s.modelApproved = false // each choice asks before it downloads
                    store.settings = s
                    spaceNeeded = nil
                })) {
                    ForEach(Language.allCases, id: \.self) { Text($0.label).tag(Optional($0)) }
                    if choice == nil { Text("Apple's transcriber").tag(Language?.none) }
                }
                .labelsHidden().fixedSize()
                switch phase {
                case nil: Text(ready ? "Apple's transcriber is ready. It runs on this Mac." : "Setting up Apple's transcriber.")
                case .ready: Text("\(name) is ready. It runs on this Mac.")
                case .failed: Text("\(name) couldn't be downloaded.")
                case .preparing(let p?):
                    Text("Downloading \(name), which runs on this Mac.")
                    HStack(spacing: 8) { ProgressView(value: p); Text("\(Int(p * 100))%").monospacedDigit() }
                case .preparing(nil): Text("Setting up \(name), which runs on this Mac."); ProgressView().progressViewStyle(.linear)
                case .idle:
                    if waiting {
                        Text("Not downloaded yet. \(current.sizeText ?? ""), once; it runs on this Mac.")
                    } else {
                        Text("Setting up \(name), which runs on this Mac.")
                        ProgressView().progressViewStyle(.linear)
                    }
                }
                if let spaceNeeded {
                    Text("Not enough free space: this needs about \(ByteCountFormatter.string(fromByteCount: spaceNeeded, countStyle: .file))")
                        .foregroundStyle(.red)
                }
                if phase != nil && !ready {
                    Button("Use Apple's transcriber instead") { store.settings.engine = .apple }.buttonStyle(.link).foregroundStyle(.tint)
                }
            }
        } control: {
            if phase == .failed {
                Button("Retry") { app.prepareDictationModel() }
            } else if waiting, let mb = current.downloadMB {
                Button(spaceNeeded == nil ? "Download" : "Try Again") { download(mb: mb) }.fixedSize() // the size is in the row's text
            } else if phase == nil && !ready {
                ProgressView().controlSize(.small)
            }
        }
    }

    /// Starts the download unless the disk is short of its size plus 1 GB.
    private func download(mb: Int) {
        let free = try? appSupport.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            .volumeAvailableCapacityForImportantUsage
        if let free, !DiskSpace.enough(available: free, mb: mb) {
            spaceNeeded = DiskSpace.needed(mb: mb)
            return
        }
        spaceNeeded = nil
        app.downloadDictationModel()
    }

    /// What cleanup can use: the API when it is chosen and ready, else an installed CLI that isn't known to be
    /// signed out (the chosen one, else the other).
    private var found: Provider? {
        let p = store.settings.provider
        if p == .api && store.settings.providerProblem == nil { return .api }
        let usable = status.installed.filter { signedIn[$0] != false }
        return usable.contains(p) ? p : usable.first
    }

    private func readyLine(_ p: Provider) -> String {
        switch p {
        case .claude: return "Claude, through your own login."
        case .codex: return "ChatGPT (Codex), through your own login."
        case .api:
            switch store.settings.apiService {
            case .ollama, .lmstudio:
                let name = store.settings.apiService == .ollama ? "Ollama" : "LM Studio"
                return APIConfig(store.settings, key: "").remoteHost.map { "\(name) at \($0): your text is sent to that server." } ?? "\(name), on this Mac."
            case .custom: return "Your own server."
            case let s: return "\(s.label), with your key."
            }
        }
    }

    private var cleanup: some View {
        let chooser = found == nil || changing
        return Step("sparkles", "AI Cleanup", found != nil && store.settings.cleanupEnabled ? .done : .optional) {
            VStack(alignment: .leading, spacing: 6) {
                if let found, !changing {
                    Text(readyLine(found))
                    HStack(spacing: 8) {
                        Button(testing ? "Testing…" : "Test") { test(found) }.disabled(testing)
                        Button("Change…") { changing = true }
                        if let testResult { Text(testResult).foregroundStyle(.secondary) }
                    }
                    if store.settings.cleanupEnabled {
                        Note("With clean-up on, the text you have selected and the text around your cursor go with each dictation, so names come out right. Switch: Settings → AI Cleanup → Use app context.")
                    }
                } else {
                    chooserView
                }
            }
        } control: {
            if let found {
                Toggle("AI cleanup", isOn: Binding(get: { store.settings.cleanupEnabled }, set: { on in
                    var s = store.settings
                    if on { s.provider = found } // the one that is ready
                    s.cleanupEnabled = on
                    store.settings = s
                }))
                .toggleStyle(.switch)
                .labelsHidden()
            }
        }
        .task(id: chooser && choice == .local) { if chooser && choice == .local { await watchLocalServers() } }
    }

    @ViewBuilder private var chooserView: some View {
        Text("Optional. Takes out the ums and fixes the punctuation, using an AI you already have.")
        Picker("Connect with", selection: $choice) {
            ForEach(AIChoice.allCases, id: \.self) { Text($0.title).tag($0) }
        }
        .pickerStyle(.segmented).labelsHidden()
        switch choice {
        case .plan: planChoice
        case .key: keyChoice
        case .local: localChoice
        }
        if found != nil { Button("Back") { changing = false }.buttonStyle(.link).foregroundStyle(.tint) }
    }

    // Claude or ChatGPT: install and sign in through Terminal; this row notices when it's done.

    private var planChoice: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach([Provider.claude, .codex], id: \.self) { p in
                let installed = status.installed.contains(p)
                HStack(spacing: 8) {
                    Text(p == .claude ? "Claude" : "ChatGPT (Codex)").foregroundStyle(.primary)
                    Text(!installed ? "Not installed" : signedIn[p] == false ? "Not signed in" : signedIn[p] == true ? "Signed in" : "Installed")
                    Spacer(minLength: 8)
                    if !installed {
                        Button("Install…") { CLISetup.run(p, install: true) }
                    } else if signedIn[p] == false {
                        Button("Sign In…") { CLISetup.run(p, install: false) }
                    } else {
                        Button("Use") { use(p) }
                    }
                }
            }
            Note("Opens Terminal for the official install and sign-in. Claude needs a paid Claude plan; Codex also runs on ChatGPT's free plan, within its monthly limit. This row updates by itself when you're done.")
        }
    }

    private func use(_ p: Provider) {
        var s = store.settings
        s.provider = p
        s.cleanupEnabled = true
        store.settings = s
        changing = false
    }

    // API key: detect the service, save the key, pick a cheap model, test, turn on.

    private var keyChoice: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                SecureField("API key", text: $keyDraft, prompt: Text("Paste an API key"))
                    .labelsHidden()
                    .onSubmit { useKey(nil) }
                    .onChange(of: keyDraft) { askService = false }
                Button("Use Key") { useKey(nil) }
                    .disabled(keyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || keyBusy)
            }
            if askService {
                HStack(spacing: 8) {
                    Text("Which service is this key for?")
                    Picker("Service", selection: Binding<APIService?>(get: { nil }, set: { if let s = $0 { useKey(s) } })) {
                        Text("Choose…").tag(APIService?.none)
                        ForEach([APIService.openai, .anthropic, .gemini, .openrouter], id: \.self) { Text($0.label).tag(Optional($0)) }
                    }
                    .labelsHidden().fixedSize()
                }
            }
            if keyBusy { Text("Checking the key…") } else if let keyNote { Text(keyNote) }
            if !modelChoices.isEmpty {
                Menu("Choose a Model") { ForEach(modelChoices, id: \.self) { m in Button(m) { pickKeyModel(m) } } }.fixedSize()
            }
            Note("From OpenAI, Anthropic, Google Gemini or OpenRouter. Saved in your Keychain.")
            Button("Another service or a custom server…") { app.openSettings(page: .cleanup) }.buttonStyle(.link).foregroundStyle(.tint)
        }
    }

    /// `service` nil: from the key's prefix, or ask. The key goes to the Keychain and only to that service's own address.
    private func useKey(_ service: APIService?) {
        let key = keyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, !keyBusy else { return }
        guard let service = service ?? APIService.detect(key: key) else { askService = true; return }
        askService = false
        Keychain.set(key, account: service.rawValue)
        keyDraft = ""
        keyNote = nil; modelChoices = []
        var s = store.settings
        if s.provider != .api { priorProvider = s.provider }
        s.provider = .api; s.apiService = service; s.apiBaseURL = ""; s.apiModel = ""
        store.settings = s
        keyBusy = true
        Task {
            if !service.isAnthropic { // Anthropic's empty model means its recommended one
                let ids = await APIRunner.models(APIRunner.config(store.settings))
                guard let m = service.defaultModel(from: ids) else {
                    keyBusy = false
                    if ids.isEmpty { dropKey("That key didn't work, or \(service.label) couldn't be reached. Check it and paste it again.") }
                    else { modelChoices = ids }
                    return
                }
                store.settings.apiModel = m
            }
            await finishKey()
        }
    }

    private func pickKeyModel(_ m: String) {
        store.settings.apiModel = m
        modelChoices = []
        keyBusy = true
        Task { await finishKey() }
    }

    /// Tests the saved key and model; cleanup turns on only when it works.
    private func finishKey() async {
        let result = await app.testProvider(.api)
        keyBusy = false
        if result == "Works ✓" {
            store.settings.cleanupEnabled = true
            changing = false
        } else if result == AIReason.keyRejected.testWords {
            dropKey(result)
        } else { // the key may be fine (a timeout, no credit): it stays, off, with the reason beside Test
            testResult = result
            changing = false
        }
    }

    /// A key that doesn't work isn't kept, and the row mustn't read as ready with it.
    private func dropKey(_ note: String) {
        Keychain.set("", account: store.settings.apiService.rawValue)
        store.settings.provider = priorProvider
        changing = true
        keyNote = note
    }

    // Free, on this Mac: Ollama or LM Studio, found while this tab shows.

    private var localChoice: some View {
        let hit = [APIService.ollama, .lmstudio].first { !(local[$0] ?? []).isEmpty }
        return VStack(alignment: .leading, spacing: 6) {
            if let hit, let models = local[hit] {
                HStack(spacing: 8) {
                    Text("\(hit == .ollama ? "Ollama" : "LM Studio") is running.")
                    Spacer(minLength: 8)
                    if models.count == 1 {
                        Button("Use \(models[0])") { useLocal(hit, models[0]) }.lineLimit(1)
                    } else {
                        Menu("Use a Model") { ForEach(models, id: \.self) { m in Button(m) { useLocal(hit, m) } } }.fixedSize()
                    }
                }
            } else {
                Text("Nothing is running yet. Install Ollama or LM Studio, download a model, and it appears here.")
                HStack(spacing: 12) {
                    Link("Get Ollama", destination: URL(string: "https://ollama.com/download")!).foregroundStyle(.tint)
                    Link("Get LM Studio", destination: URL(string: "https://lmstudio.ai")!).foregroundStyle(.tint)
                }
            }
            Note("Free, and your text never leaves this Mac. Slower than a cloud model.")
        }
    }

    private func useLocal(_ service: APIService, _ model: String) {
        var s = store.settings
        s.provider = .api; s.apiService = service; s.apiBaseURL = ""; s.apiModel = model
        s.cleanupEnabled = true
        store.settings = s
        changing = false
    }

    /// Asks both local servers for their models every 3 s while the tab shows (embedding models can't clean text).
    private func watchLocalServers() async {
        while !Task.isCancelled {
            async let o = APIRunner.models(APIConfig(service: .ollama, baseURL: "", model: "", key: ""))
            async let l = APIRunner.models(APIConfig(service: .lmstudio, baseURL: "", model: "", key: ""))
            let (ollama, lmstudio) = await (o, l)
            local = [.ollama: ollama.filter { !$0.contains("embed") }, .lmstudio: lmstudio.filter { !$0.contains("embed") }]
            try? await Task.sleep(for: .seconds(3))
        }
    }

    /// Cleans one sample sentence with `p`: proves it is installed AND signed in (or the key and server work).
    private func test(_ p: Provider) {
        testing = true
        testResult = nil
        Task {
            testResult = await app.testProvider(p)
            testing = false
        }
    }

    // MARK: Try it

    /// The first dictation shortcut's name ("fn" by default).
    private var dictateKey: String {
        store.settings.shortcuts.first { $0.action == .dictate }?.trigger.title ?? "your dictation shortcut"
    }

    @ViewBuilder private var tryIt: some View {
        Step("text.cursor", "Try It", tryText.isEmpty ? .todo : .done) {
            Text(!tryText.isEmpty ? "That's it. Dictate works in any app." : status.hotkey
                 ? "Your first dictation appears here." : "Works once the permissions above are on.")
        } control: {
            EmptyView()
        }
        TextField("Try it", text: $tryText, prompt: Text("Press \(dictateKey) and say something"), axis: .vertical)
            .labelsHidden()
            .lineLimit(3...6)
            .textFieldStyle(.roundedBorder)
            .focused($tryFocused)
    }
}

/// A checklist row: done, still to do, or optional.
private enum StepState { case done, todo, optional }

/// A card row (icon, title, grey detail, control on the right) with its ✓/○ state after the title.
/// Not a CardRow: the detail here can hold progress bars, links and buttons.
private struct Step<Detail: View, Control: View>: View {
    let symbol: String
    let title: String
    let state: StepState
    let detail: Detail
    let control: Control

    init(_ symbol: String, _ title: String, _ state: StepState, @ViewBuilder detail: () -> Detail, @ViewBuilder control: () -> Control) {
        self.symbol = symbol
        self.title = title
        self.state = state
        self.detail = detail()
        self.control = control()
    }

    var body: some View {
        HStack(spacing: 12) {
            IconTile(symbol: symbol)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(title).font(.body.weight(.medium))
                    icon.font(.callout)
                }
                VStack(alignment: .leading, spacing: 3) { detail }
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            control
        }
        .accessibilityElement(children: .contain)
    }

    private var icon: some View {
        Group {
            switch state {
            case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            case .todo: Image(systemName: "circle").foregroundStyle(.secondary)
            case .optional: Image(systemName: "circle.dashed").foregroundStyle(.secondary)
            }
        }
        .accessibilityLabel(state == .done ? "Done" : state == .todo ? "Not done yet" : "Optional")
    }
}
