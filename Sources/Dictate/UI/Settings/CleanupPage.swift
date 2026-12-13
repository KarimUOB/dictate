import DictateCore
import SwiftUI

struct CleanupPage: View {
    @ObservedObject var store = Store.shared
    @State private var found: [Provider: String] = [:] // each CLI's path, if found
    @State private var showCustom = false
    @State private var customDraft = ""
    @FocusState private var customFocused: Bool

    private static let customTag = "\u{1}custom" // the "Custom…" row: never a model id

    private var provider: Provider { store.settings.provider }
    private var model: Binding<String> { provider == .claude ? $store.settings.claudeModel : $store.settings.codexModel }
    private var effort: Binding<Effort> { provider == .claude ? $store.settings.claudeEffort : $store.settings.codexEffort }
    private var isCustom: Bool { showCustom || !ModelCatalog.models(provider).contains { $0.id == model.wrappedValue } }

    var body: some View {
        Form {
            Section("AI Cleanup") {
                Toggle("Clean up dictations with AI", isOn: $store.settings.cleanupEnabled)
                Note("Your dictated text is sent to Claude or ChatGPT through your own login.")
            }
            Section("Provider") {
                Picker("Provider", selection: $store.settings.provider) {
                    ForEach(Provider.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                ForEach(Provider.allCases, id: \.self) { p in
                    LabeledContent(p.rawValue) {
                        if let path = found[p] {
                            Label(path, systemImage: "checkmark.circle.fill").labelStyle(.titleAndIcon).foregroundStyle(.secondary)
                        } else {
                            Text("Not found").foregroundStyle(.secondary)
                        }
                    }
                }
            }
            Section("Model") {
                Picker("Model", selection: Binding(get: { isCustom ? Self.customTag : model.wrappedValue }, set: pickModel)) {
                    ForEach(ModelCatalog.models(provider), id: \.id) { m in
                        Text(m.recommended ? "\(m.label) (Recommended)" : m.label).tag(m.id)
                    }
                    Divider()
                    Text("Custom…").tag(Self.customTag)
                }
                if isCustom {
                    TextField("Model ID", text: $customDraft, prompt: Text("e.g. claude-sonnet-5-5"))
                        .focused($customFocused)
                        .onSubmit(applyCustom)
                }
                Picker("Effort", selection: effort) {
                    ForEach(Effort.allCases, id: \.self) { e in
                        Text(e.rawValue.capitalized + (e == ModelCatalog.recommendedEffort(provider) ? " (Recommended)" : "")).tag(e)
                    }
                }
            }
            Section("Behaviour") {
                Toggle("Skip short dictations", isOn: $store.settings.skipShortDictations)
                Note("Six words or fewer with no filler words paste straight away, without AI.")
                Toggle("Use app context", isOn: $store.settings.useContext)
                Note("Sends the app's name, the selected text and the text around the cursor with the dictation. Never from password fields.")
                TextField("Translate to", text: $store.settings.translateTo, prompt: Text("English"))
            }
            Section("Script Hook") {
                LabeledContent("Script") {
                    Text(store.settings.scriptHookPath ?? "None").lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                }
                HStack {
                    Spacer()
                    if store.settings.scriptHookPath != nil { Button("Remove") { store.settings.scriptHookPath = nil } }
                    Button("Choose…") { if let url = chooseFile() { store.settings.scriptHookPath = url.path } }
                }
                Note("Gets each text on its input before it is pasted; what it prints is pasted instead (3 s limit).")
            }
        }
        .formStyle(.grouped)
        .onAppear {
            for p in Provider.allCases { found[p] = WarmCLI.locate(p.rawValue) }
            customDraft = model.wrappedValue
        }
        .onChange(of: customFocused) { if !customFocused { applyCustom() } }
        .onChange(of: provider) { showCustom = false; customDraft = model.wrappedValue }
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
    var title: String { self == .claude ? "Claude" : "Codex (ChatGPT)" }
}
