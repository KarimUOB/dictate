import AppKit
import SwiftUI

struct AboutPage: View {
    let app: App
    @State private var message: (text: String, isError: Bool)?

    private var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "dev"
        return (info?["CFBundleVersion"] as? String).map { "\(short) (\($0))" } ?? short
    }

    var body: some View {
        Form {
            Section("Dictate") {
                LabeledContent("Version", value: version)
                LabeledContent("Setup") { Button("Show setup again") { app.openOnboarding() } }
            }
            Section("Updates") {
                Button("Check for Updates") {}.disabled(true)
                Note("Updates arrive in a later version")
            }
            Section("Settings") {
                HStack {
                    Spacer()
                    Button("Import…", action: importSettings)
                    Button("Export…", action: exportSettings)
                }
                if let message {
                    Text(message.text).font(.callout).foregroundStyle(message.isError ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
                }
                Note("Saves your settings to a file, or replaces them with a saved one. The dictionary, snippets and history aren't included.")
            }
        }
        .formStyle(.grouped)
    }

    private func exportSettings() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Dictate Settings.json"
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try Store.shared.export(to: url)
            message = ("Exported.", false)
        } catch {
            message = ("Couldn't export the settings.", true)
            log("settings export failed: \(errorKind(error))")
        }
    }

    private func importSettings() {
        guard let url = chooseFile(types: [.json]) else { return }
        do {
            try Store.shared.import(from: url)
            message = ("Imported.", false)
        } catch {
            message = ("That file isn't a Dictate settings file.", true)
            log("settings import failed: \(errorKind(error))")
        }
    }
}
