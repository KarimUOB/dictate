import AppKit
import DictateCore
import SwiftUI

struct CleanupPage: View {
    let app: App
    @ObservedObject var store = Store.shared
    @State private var found: [Provider: String] = [:] // each CLI's path, if found
    @State private var signedIn: Bool? // the chosen CLI's sign-in; nil = unknown
    @State private var showCustom = false
    @State private var customDraft = ""
    @FocusState private var customFocused: Bool
    @State private var keyDraft = ""
    @State private var keySaved = false // the service's key is in the Keychain
    @State private var apiModels: [String] = [] // what the server lists
    @State private var testing = false
    @State private var testResult: String?
    @FocusState private var keyFocused: Bool
    @FocusState private var addressFocused: Bool
    @State private var addressEntered = 0 // bumped when the address field is submitted or left

    private static let customTag = "\u{1}custom" // the "Custom…" row: never a model id

    private var provider: Provider { store.settings.provider }
    private var model: Binding<String> { provider == .claude ? $store.settings.claudeModel : $store.settings.codexModel }
    private var effort: Binding<Effort> { provider == .codex ? $store.settings.codexEffort : $store.settings.claudeEffort }
    private var service: APIService { store.settings.apiService }
    private var problem: String? { store.settings.providerProblem }
    /// The API models to offer: the server's list, or Claude's own for Anthropic until it answers.
    private var apiChoices: [String] { apiModels.isEmpty && service.isAnthropic ? ModelCatalog.models(.claude).map(\.id) : apiModels }
    private var cleanupDetail: String {
        if let problem { return problem }
        switch provider {
        case .claude, .codex: return "Your dictated text is sent to Claude or ChatGPT through your own login."
        case .api:
            guard [.ollama, .lmstudio].contains(service) else { return "Your dictated text is sent to \(service.label) with your own key." }
            return APIConfig(store.settings, key: "").remoteHost.map { "Your dictated text is sent over the network to the server at \($0), not kept on this Mac." }
                ?? "Your dictated text is sent to the model on this Mac."
        }
    }
    private var isCustom: Bool { showCustom || !ModelCatalog.models(provider).contains { $0.id == model.wrappedValue } }

    var body: some View {
        CardPage {
            CardSection("AI Cleanup") {
                ToggleRow(symbol: "sparkles", title: "Clean up dictations with AI",
                          detail: cleanupDetail, isOn: $store.settings.cleanupEnabled)
                    .disabled(problem != nil && !store.settings.cleanupEnabled)
                ToggleRow(symbol: "wifi.slash", title: "Skip cleanup when offline",
                          detail: "With no internet, Dictate pastes what you said straight away instead of waiting on the AI.",
                          isOn: $store.settings.skipCleanupOffline)
            }
            CardSection("Provider") {
                CardRow(symbol: "person.crop.circle", title: "Provider") {
                    Picker("Provider", selection: $store.settings.provider) {
                        ForEach(Provider.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .labelsHidden().fixedSize()
                }
                ForEach(Provider.allCases.filter { $0.isCLI && $0 == provider }, id: \.self) { p in // only the tool in use
                    let installed = found[p] != nil
                    CardRow(symbol: "terminal", title: p.rawValue, detail: found[p]) {
                        StatusDot(on: installed && signedIn != false, onText: "Ready", offText: installed ? "Not signed in" : "Not installed")
                        if !installed || signedIn == false {
                            Button(installed ? "Sign In…" : "Install…") { CLISetup.run(p, install: !installed) }
                        }
                    }
                }
                if provider == .api { apiRows }
                CardRow(symbol: "checkmark.circle", title: "Test", detail: testResult) {
                    Button(testing ? "Testing…" : "Test", action: runTest).disabled(testing || problem != nil)
                }
            }
            CardSection("Model") {
                if provider == .api {
                    apiModelRow
                } else {
                    CardRow(symbol: "cpu", title: "Model") {
                        Picker("Model", selection: Binding(get: { isCustom ? Self.customTag : model.wrappedValue }, set: pickModel)) {
                            ForEach(ModelCatalog.models(provider), id: \.id) { m in
                                Text(m.recommended ? "\(m.label) (Recommended)" : m.label).tag(m.id)
                            }
                            Divider()
                            Text("Custom…").tag(Self.customTag)
                        }
                        .labelsHidden().fixedSize()
                    }
                    if isCustom {
                        CardRow(symbol: "pencil", title: "Model ID") {
                            TextField("Model ID", text: $customDraft, prompt: Text("e.g. claude-sonnet-5-5"))
                                .labelsHidden()
                                .frame(width: 220)
                                .focused($customFocused)
                                .onSubmit(applyCustom)
                        }
                    }
                }
                if provider != .api || service.isAnthropic {
                    CardRow(symbol: "gauge.with.dots.needle.50percent", title: "Effort") {
                        Picker("Effort", selection: effort) {
                            ForEach(Effort.allCases, id: \.self) { e in
                                Text(e.rawValue.capitalized + (e == ModelCatalog.recommendedEffort(provider) ? " (Recommended)" : "")).tag(e)
                            }
                        }
                        .labelsHidden().fixedSize()
                    }
                }
            }
            CardSection("Behaviour") {
                ToggleRow(symbol: "text.word.spacing", title: "Skip short dictations",
                          detail: "Six words or fewer with no filler words paste straight away, without AI.",
                          isOn: $store.settings.skipShortDictations)
                ToggleRow(symbol: "app.badge", title: "Use app context",
                          detail: "Sends the app's name, the selected text and the text around the cursor with the dictation. Never from password fields.",
                          isOn: $store.settings.useContext)
                CardRow(symbol: "globe", title: "Translate to") {
                    TextField("Translate to", text: $store.settings.translateTo, prompt: Text("English")).labelsHidden().frame(width: 180)
                }
            }
            CardSection("Script Hook", footer: "Gets each text on its input before it is pasted; what it prints is pasted instead (3 s limit).") {
                CardRow(symbol: "scroll", title: "Script") {
                    Text(store.settings.scriptHookPath ?? "None").lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                    if store.settings.scriptHookPath != nil { Button("Remove") { store.settings.scriptHookPath = nil } }
                    Button("Choose…") { if let url = chooseFile() { store.settings.scriptHookPath = url.path } }
                }
            }
        }
        .onAppear {
            refreshCLI()
            customDraft = model.wrappedValue
            keySaved = !Keychain.get(service.rawValue).isEmpty
        }
        .onChange(of: customFocused) { if !customFocused { applyCustom() } }
        .onChange(of: keyFocused) { if !keyFocused { saveKey() } }
        .onChange(of: provider) { showCustom = false; customDraft = model.wrappedValue; testResult = nil; signedIn = nil; refreshCLI() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in refreshCLI() } // back from Terminal
        .onChange(of: service) { old, _ in
            // A key typed for the old service is saved under it, never the new one. Model and address belong to a service.
            let typed = keyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
            if !typed.isEmpty { Keychain.set(typed, account: old.rawValue) }
            keyDraft = ""; store.settings.apiModel = ""; store.settings.apiBaseURL = ""
            keySaved = !Keychain.get(service.rawValue).isEmpty; apiModels = []; testResult = nil
        }
        // The server's models: when the page opens, the service changes, an address is entered or a key is saved.
        // Never per keystroke of an address: the key must not go to a half-typed host.
        .task(id: "\(provider)\(service)\(addressEntered)\(keySaved)") { await fetchModels() }
    }

    // MARK: API key or local model

    @ViewBuilder private var apiRows: some View {
        CardRow(symbol: "network", title: "Service") {
            Picker("Service", selection: $store.settings.apiService) {
                ForEach(APIService.allCases, id: \.self) { Text($0 == service ? store.settings.apiServiceLabel : $0.label).tag($0) }
            }
            .labelsHidden().fixedSize()
        }
        if service.showsKey {
            CardRow(symbol: "key", title: "API key", detail: keySaved ? "Saved in your Keychain" : service.needsKey ? nil : "Optional") {
                SecureField("API key", text: $keyDraft, prompt: Text(keySaved ? "Replace the saved key" : "Paste your key"))
                    .labelsHidden()
                    .frame(width: 220)
                    .focused($keyFocused)
                    .onSubmit(saveKey)
                if keySaved { Button("Remove") { keyDraft = ""; Keychain.set("", account: service.rawValue); keySaved = false } }
            }
        }
        if service.showsAddress {
            CardRow(symbol: "server.rack", title: "Server address") {
                TextField("Server address", text: $store.settings.apiBaseURL, prompt: Text(service.defaultBaseURL.isEmpty ? "https://…/v1" : service.defaultBaseURL))
                    .labelsHidden()
                    .frame(width: 220)
                    .focused($addressFocused)
                    .onSubmit { addressEntered += 1 }
                    .onChange(of: addressFocused) { if !addressFocused { addressEntered += 1 } }
            }
        }
    }

    private var apiModelRow: some View {
        CardRow(symbol: "cpu", title: "Model", detail: modelHelp) {
            TextField("Model", text: $store.settings.apiModel, prompt: Text("Model ID")).labelsHidden().frame(width: 180)
            if !apiChoices.isEmpty {
                Menu("Models") { ForEach(apiChoices, id: \.self) { m in Button(m) { store.settings.apiModel = m } } }
                    .fixedSize()
            }
        }
    }

    private var modelHelp: String {
        if service.isAnthropic { return "Empty: \(ModelCatalog.recommendedModel(.claude))" }
        if !apiChoices.isEmpty { return "Pick one from Models, or type its name." }
        switch service {
        case .ollama, .lmstudio: return "The name of a model you've downloaded in \(service == .ollama ? "Ollama" : "LM Studio"). They are listed here while it's running."
        case .custom: return "The model's name on your server."
        default: return "Add your key and the models are listed here."
        }
    }

    /// Where each CLI is, and whether the chosen one is signed in.
    private func refreshCLI() {
        for p in Provider.allCases.filter(\.isCLI) { found[p] = WarmCLI.locate(p.rawValue) }
        let p = provider
        guard p.isCLI, found[p] != nil else { signedIn = nil; return }
        Task {
            let s = await WarmCLI.signedIn(p)
            if provider == p { signedIn = s }
        }
    }

    /// The typed key goes to the Keychain (never settings.json); the field empties.
    private func saveKey() {
        let k = keyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !k.isEmpty else { return }
        Keychain.set(k, account: service.rawValue)
        keyDraft = ""
        keySaved = !Keychain.get(service.rawValue).isEmpty
    }

    private func fetchModels() async {
        guard provider == .api else { return }
        let c = APIRunner.config(store.settings)
        guard !Task.isCancelled, c.base != nil, c.problem != .key else { return }
        let list = await APIRunner.models(c)
        if !Task.isCancelled { apiModels = list }
    }

    private func runTest() {
        saveKey()
        testing = true
        testResult = nil
        Task {
            testResult = await app.testProvider(provider)
            testing = false
        }
    }

    private func pickModel(_ tag: String) {
        if tag == Self.customTag {
            showCustom = true
            customDraft = model.wrappedValue
        } else {
            showCustom = false
            customDraft = tag // a focus change in the field as it goes must not put the old custom id back
            model.wrappedValue = tag
        }
    }

    /// The typed id becomes the model when it is set (each change restarts the waiting CLI, so not per keystroke).
    private func applyCustom() {
        guard isCustom else { return } // a listed model was picked meanwhile
        let id = customDraft.trimmingCharacters(in: .whitespaces)
        if !id.isEmpty && id != model.wrappedValue { model.wrappedValue = id }
    }
}

extension Provider {
    var title: String {
        switch self {
        case .claude: return "Claude"
        case .codex: return "Codex (ChatGPT)"
        case .api: return "API key or local model"
        }
    }
}
