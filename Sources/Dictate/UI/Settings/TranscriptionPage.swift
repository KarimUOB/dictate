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
        CardPage {
            CardSection("Engine") {
                CardRow(symbol: "waveform", title: "Engine", detail: store.settings.engine == .apple ? "Apple's on-device transcriber." : nil) {
                    Picker("Engine", selection: $store.settings.engine) {
                        Text("Parakeet").tag(Engine.parakeet)
                        Text("Apple").tag(Engine.apple)
                    }
                    .labelsHidden().fixedSize()
                }
                if store.settings.engine == .parakeet {
                    CardRow(symbol: "cpu", title: "Model",
                            detail: "Runs on this Mac. Each model downloads once. Until it is ready, Apple's transcriber is used.") {
                        Picker("Model", selection: $store.settings.parakeetModel) {
                            ForEach(ParakeetEngine.models, id: \.self) { Text(Self.modelNames[$0] ?? $0).tag($0) }
                        }
                        .labelsHidden().fixedSize()
                    }
                    SetupRow(symbol: "arrow.down.circle", title: "Status", phase: setup.parakeet) { app.prepareParakeet() }
                }
            }
            CardSection("Dictionary Boosting") {
                ToggleRow(symbol: "character.book.closed", title: "Boost dictionary words",
                          detail: "Helps Parakeet spell the words in your dictionary. Downloads a small extra model (about 100 MB).",
                          isOn: $store.settings.boostVocabulary)
            }
            CardSection("Arabic") {
                if store.settings.arabicEnabled {
                    SetupRow(symbol: "arrow.down.circle", title: "Arabic model", phase: setup.arabic) { app.prepareArabic() }
                    ToggleRow(symbol: "character.bubble", title: "Dictate in Arabic",
                              detail: "Also in the menu. A shortcut set to \u{201C}Dictate in Arabic\u{201D} uses Arabic either way.",
                              isOn: $store.settings.arabicActive)
                        .disabled(setup.arabic != .ready)
                    CardRow(symbol: "minus.circle", title: "Arabic",
                            detail: "Turns Arabic off and hides it. Apple's Arabic model stays on this Mac; macOS manages it.") {
                        Button("Remove Arabic") {
                            var s = store.settings
                            s.arabicEnabled = false
                            s.arabicActive = false
                            store.settings = s
                        }
                    }
                } else {
                    CardRow(symbol: "character.bubble", title: "Arabic",
                            detail: "Downloads Apple's Arabic model, then shows a switch for dictating in Arabic.") {
                        Button("Add Arabic") { store.settings.arabicEnabled = true }
                    }
                }
            }
            CardSection("Testing") {
                ToggleRow(symbol: "record.circle", title: "Keep recordings for testing",
                          detail: "Saves each recording in Application Support/Dictate/recordings, for comparing engines.",
                          isOn: $store.settings.keepRecordingsForAB)
            }
        }
    }
}
