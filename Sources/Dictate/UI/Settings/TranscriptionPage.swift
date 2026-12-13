import DictateCore
import SwiftUI

struct TranscriptionPage: View {
    let app: App
    @ObservedObject var setup: SetupStatus
    @ObservedObject var store = Store.shared

    /// The labels for `ParakeetEngine.models`.
    private static let modelNames = ["tdt-v2": "TDT v2, English (Recommended)", "tdt-v3": "TDT v3, multilingual",
                                     "unified-en": "Unified, English"]

    var body: some View {
        Form {
            Section("Engine") {
                Picker("Engine", selection: $store.settings.engine) {
                    Text("Parakeet").tag(Engine.parakeet)
                    Text("Apple").tag(Engine.apple)
                }
                if store.settings.engine == .parakeet {
                    Picker("Model", selection: $store.settings.parakeetModel) {
                        ForEach(ParakeetEngine.models, id: \.self) { Text(Self.modelNames[$0] ?? $0).tag($0) }
                    }
                    SetupRow(title: "Status", phase: setup.parakeet) { app.prepareParakeet() }
                    Note("Runs on this Mac. Each model downloads once. Until it is ready, Apple's transcriber is used.")
                } else {
                    Note("Apple's on-device transcriber.")
                }
            }
            Section("Dictionary Boosting") {
                Toggle("Boost dictionary words", isOn: $store.settings.boostVocabulary)
                Note("Helps Parakeet spell the words in your dictionary. Downloads a small extra model (about 100 MB).")
            }
            Section("Arabic") {
                if store.settings.arabicEnabled {
                    SetupRow(title: "Arabic model", phase: setup.arabic) { app.prepareArabic() }
                    Toggle("Dictate in Arabic", isOn: $store.settings.arabicActive).disabled(setup.arabic != .ready)
                    Note("Also in the menu. A shortcut set to \u{201C}Dictate in Arabic\u{201D} uses Arabic either way.")
                    HStack {
                        Spacer()
                        Button("Remove Arabic") {
                            var s = store.settings
                            s.arabicEnabled = false
                            s.arabicActive = false
                            store.settings = s
                        }
                    }
                    Note("Turns Arabic off and hides it. Apple's Arabic model stays on this Mac; macOS manages it.")
                } else {
                    LabeledContent("Arabic") { Button("Add Arabic") { store.settings.arabicEnabled = true } }
                    Note("Downloads Apple's Arabic model, then shows a switch for dictating in Arabic.")
                }
            }
            Section("Testing") {
                Toggle("Keep recordings for testing", isOn: $store.settings.keepRecordingsForAB)
                Note("Saves each recording in Application Support/Dictate/recordings, for comparing engines.")
            }
        }
        .formStyle(.grouped)
    }
}
