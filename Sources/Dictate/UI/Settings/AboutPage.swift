import AppKit
import DictateCore
import SwiftUI

struct AboutPage: View {
    let app: App
    @ObservedObject var store = Store.shared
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
                if Updater.isConfigured {
                    Picker("New versions", selection: $store.settings.autoInstallUpdates) {
                        Text("Install updates automatically").tag(true)
                        Text("Just tell me").tag(false)
                    }
                    Note(store.settings.autoInstallUpdates
                         ? "Dictate checks once a day, downloads new versions in the background and installs them when it quits."
                         : "Dictate checks once a day and shows new versions in its menu.")
                    HStack { Spacer(); Button("Check for Updates") { Updater.checkNow() } }
                } else {
                    Button("Check for Updates") {}.disabled(true)
                    Note("Updates not configured in this build")
                }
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
