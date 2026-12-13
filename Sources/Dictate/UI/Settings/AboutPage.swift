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
        CardPage {
            CardSection("Dictate") {
                CardRow(symbol: "info.circle", title: "Version") { Text(version).foregroundStyle(.secondary).textSelection(.enabled) }
                CardRow(symbol: "checklist", title: "Setup") { Button("Show setup again") { app.openOnboarding() } }
            }
            CardSection("Updates") {
                if Updater.isConfigured {
                    CardRow(symbol: "arrow.down.circle", title: "New versions",
                            detail: store.settings.autoInstallUpdates
                                ? "Dictate checks once a day, downloads new versions in the background and installs them when it quits."
                                : "Dictate checks once a day and shows new versions in its menu.") {
                        Picker("New versions", selection: $store.settings.autoInstallUpdates) {
                            Text("Install updates automatically").tag(true)
                            Text("Just tell me").tag(false)
                        }
                        .labelsHidden().fixedSize()
                    }
                    HStack { Spacer(); Button("Check for Updates") { Updater.checkNow() } }
                } else {
                    CardRow(symbol: "arrow.down.circle", title: "Updates", detail: "Updates not configured in this build") {
                        Button("Check for Updates") {}.disabled(true)
                    }
                }
            }
            CardSection("Settings") {
                CardRow(symbol: "square.and.arrow.up.on.square", title: "Settings file",
                        detail: "Saves your settings to a file, or replaces them with a saved one. The dictionary, snippets and history aren't included.") {
                    Button("Import…", action: importSettings)
                    Button("Export…", action: exportSettings)
                }
                if let message {
                    Text(message.text).font(.callout).foregroundStyle(message.isError ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
                }
            }
        }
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
