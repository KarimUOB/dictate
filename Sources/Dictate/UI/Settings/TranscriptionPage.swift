import DictateCore
import SwiftUI

struct TranscriptionPage: View {
    let app: App
    @ObservedObject var setup: SetupStatus
    @ObservedObject var store = Store.shared
    @State private var onDisk: [DictationModel: Int64] = [:] // downloaded models and their size; read on appear
    @State private var kept = (count: 0, bytes: Int64(0)) // kept recordings

    /// The dictation models Settings offers: the picker's name, then the row's note. The Parakeet ids are
    /// `ParakeetEngine.models`.
    private static func size(_ m: DictationModel) -> String { m.sizeText ?? "" }

    private static let models: [(model: DictationModel, name: String, note: String)] = [
        (.apple, "Apple (built in)", "Apple's on-device transcriber, in your Mac's language. Nothing to download."),
        (.parakeet("tdt-v2"), "Parakeet v2, English (Recommended)",
         "Best for English. If you only speak English, use this one. \(size(.parakeet("tdt-v2"))), downloads once. The fastest, "
            + "shows your words while you speak, and learns the words in your dictionary."),
        (.parakeet("tdt-v3"), "Parakeet v3, European languages",
         "25 European languages, not Arabic. \(size(.parakeet("tdt-v3"))), downloads once. Shows your words while you speak."),
        (.parakeet("unified-en"), "Parakeet Unified, English",
         "English. \(size(.parakeet("unified-en"))), downloads once. Shows your words while you speak."),
        (.cohere, "Cohere Nano, 14 languages",
         "Cohere Transcribe 2.0 Nano: English, Arabic, French, German, Spanish, Italian, Portuguese, Dutch, Polish, "
            + "Greek, Chinese, Japanese, Korean and Vietnamese; it tells which you speak. \(size(.cohere)), downloads once. "
            + "Pick it if you speak more than English. For English only, Parakeet v2 is better: your words appear "
            + "when you stop, not while you speak, and it doesn't use your dictionary."),
    ]

    var body: some View {
        CardPage {
            CardSection("Dictation", footer: modelNote) { // the note is long: under the card, not squeezed beside the picker
                CardRow(symbol: "waveform", title: "Model") {
                    Picker("Model", selection: $store.settings.dictationModel) {
                        ForEach(Self.models, id: \.model) { Text($0.name).tag($0.model) }
                    }
                    .labelsHidden().fixedSize()
                }
                if let phase = setup.phase(store.settings.engine) {
                    SetupRow(symbol: "arrow.down.circle", title: "Status", phase: phase) { app.downloadDictationModel() }
                }
            }
            CardSection("Dictionary Boosting") {
                ToggleRow(symbol: "character.book.closed", title: "Boost dictionary words",
                          detail: "Helps Parakeet spell the words in your dictionary. Downloads a small extra model (about 100 MB).",
                          isOn: $store.settings.boostVocabulary)
            }
            CardSection("Arabic", footer: arabicNote) {
                CardRow(symbol: "cpu", title: "Arabic model") {
                    Picker("Arabic model", selection: $store.settings.arabicModel) {
                        Text("Apple Dictation (Saudi Arabic, built in)").tag(ArabicModel.apple)
                        Text("Cohere Nano (on this Mac, download)").tag(ArabicModel.cohere)
                    }
                    .labelsHidden().fixedSize()
                }
                if store.settings.arabicEnabled {
                    let phase = setup.arabicPhase(store.settings.arabicModel)
                    SetupRow(symbol: "arrow.down.circle", title: "Status", phase: phase) {
                        if store.settings.arabicModel == .cohere { app.prepareCohere() } else { app.prepareArabic() }
                    }
                    ToggleRow(symbol: "character.bubble", title: "Dictate in Arabic",
                              detail: "Also in the menu. A shortcut set to \u{201C}Dictate in Arabic\u{201D} uses Arabic either way.",
                              isOn: $store.settings.arabicActive)
                        .disabled(phase != .ready)
                    CardRow(symbol: "minus.circle", title: "Arabic",
                            detail: store.settings.arabicModel == .cohere
                                ? "Turns Arabic off and hides it. The Cohere model stays on this Mac until you delete it below."
                                : "Turns Arabic off and hides it. Apple's Arabic model stays on this Mac; macOS manages it.") {
                        Button("Remove Arabic") {
                            var s = store.settings
                            s.arabicEnabled = false
                            s.arabicActive = false
                            store.settings = s
                        }
                    }
                } else {
                    CardRow(symbol: "character.bubble", title: "Arabic",
                            detail: "Sets up the model above, then shows a switch for dictating in Arabic.") {
                        Button("Add Arabic") { store.settings.arabicEnabled = true }
                    }
                }
            }
            if !onDisk.isEmpty {
                CardSection("Downloaded Models", footer: "Deleting a model frees its space. Choosing it again downloads it again.") {
                    ForEach(Self.models.filter { onDisk[$0.model] != nil }, id: \.model) { m in
                        CardRow(symbol: "internaldrive", title: m.name,
                                detail: ByteCountFormatter.string(fromByteCount: onDisk[m.model] ?? 0, countStyle: .file)) {
                            if inUse(m.model) {
                                Text("In use").foregroundStyle(.secondary)
                            } else {
                                Button("Delete") { delete(m.model) }
                            }
                        }
                    }
                }
            }
            CardSection("Testing") {
                ToggleRow(symbol: "record.circle", title: "Keep recordings for testing",
                          detail: "Saves each recording in Application Support/Dictate/recordings, for comparing engines.",
                          isOn: $store.settings.keepRecordingsForAB)
                if kept.count > 0 {
                    CardRow(symbol: "waveform.circle", title: "Kept recordings",
                            detail: "\(kept.count) recording\(kept.count == 1 ? "" : "s"), "
                                + ByteCountFormatter.string(fromByteCount: kept.bytes, countStyle: .file)) {
                        Button("Delete recordings", role: .destructive, action: deleteRecordings)
                    }
                }
            }
        }
        .onAppear(perform: readDisk)
        .onChange(of: store.settings.keepRecordingsForAB) { readDisk() }
        .onChange(of: setup.parakeet) { readDisk() }
        .onChange(of: setup.cohere) { readDisk() }
    }

    private var modelNote: String? {
        guard let note = Self.models.first(where: { $0.model == store.settings.dictationModel })?.note else { return nil }
        return store.settings.engine == .apple ? note : note + " Until it is ready, Apple's transcriber is used."
    }

    private var arabicNote: String {
        guard store.settings.arabicModel == .cohere else {
            return "Apple's dictation model for Saudi Arabic. macOS downloads and manages it."
        }
        return store.settings.engine == .cohere
            ? "Cohere Transcribe 2.0 Nano, your dictation model too: one download for both."
            : "Cohere Transcribe 2.0 Nano runs on this Mac. \(Self.size(.cohere)), downloads once."
    }

    /// The model dictation or Arabic uses: never deleted.
    private func inUse(_ m: DictationModel) -> Bool {
        let s = store.settings
        return m == s.dictationModel || (m == .cohere && s.arabicEnabled && s.arabicModel == .cohere)
    }

    private static func folder(_ m: DictationModel) -> URL? {
        switch m {
        case .apple: return nil
        case .parakeet(let id): return ParakeetEngine.folder(id)
        case .cohere: return CohereEngine.folder
        }
    }

    /// Each downloadable model's folder in models/ that exists, with its size on disk.
    private func readDisk() {
        var sizes: [DictationModel: Int64] = [:]
        for m in Self.models {
            guard let dir = Self.folder(m.model), FileManager.default.fileExists(atPath: dir.path) else { continue }
            let files = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: [.totalFileAllocatedSizeKey])
            sizes[m.model] = (files?.allObjects as? [URL] ?? []).reduce(0) {
                $0 + Int64((try? $1.resourceValues(forKeys: [.totalFileAllocatedSizeKey]).totalFileAllocatedSize) ?? 0)
            }
        }
        onDisk = sizes
        kept = DataFolder.recordings(in: Self.recordings)
    }

    private static let recordings = appSupport.appendingPathComponent("recordings", isDirectory: true)

    private func deleteRecordings() {
        do { try FileManager.default.removeItem(at: Self.recordings); log("deleted kept recordings") } catch {
            log("delete recordings failed: \(errorKind(error))")
        }
        readDisk()
    }

    private func delete(_ m: DictationModel) {
        guard !inUse(m), let dir = Self.folder(m) else { return }
        do {
            try FileManager.default.removeItem(at: dir)
            log("deleted model \(dir.lastPathComponent)")
        } catch {
            log("delete model failed: \(errorKind(error))")
        }
        readDisk()
    }
}
