import AppKit
import DictateCore
import ServiceManagement
import SwiftUI

struct AboutPage: View {
    let app: App
    @ObservedObject var store = Store.shared
    @State private var message: (text: String, isError: Bool)?
    @State private var confirmWipe = false

    private var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "dev"
        return (info?["CFBundleVersion"] as? String).map { "\(short) (\($0))" } ?? short
    }

    var body: some View {
        CardPage {
            CardSection("Dictate") {
                CardRow(symbol: "info.circle", title: "Version") { Text(version).foregroundStyle(.secondary).textSelection(.enabled) }
                CardRow(symbol: "sparkles", title: "What's new", detail: "What changed in this version.") {
                    Button("Show") { NSWorkspace.shared.open(Updater.notesURL) }
                }
                CardRow(symbol: "checklist", title: "Setup") { Button("Show setup again") { app.openOnboarding() } }
                CardRow(symbol: "doc.text.magnifyingglass", title: "Log",
                        detail: "Timings, errors and crashes, for reporting a problem. Never what you said or typed.") {
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([appSupport.appendingPathComponent("dictate.log")]) }
                }
            }
            CardSection("Updates") {
                if Updater.isConfigured {
                    CardRow(symbol: "arrow.down.circle", title: "New versions",
                            detail: store.settings.autoInstallUpdates
                                ? "Dictate checks once a day, downloads new versions in the background and installs them while you're away from your Mac, or when it quits."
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
            CardSection("Your Data") {
                CardRow(symbol: "trash", title: "Delete all Dictate data",
                        detail: "Removes everything Dictate keeps on this Mac, then quits.") {
                    Button("Delete…", role: .destructive) { confirmWipe = true }
                }
            }
        }
        .alert("Delete all Dictate data?", isPresented: $confirmWipe) {
            Button("Delete Everything and Quit", role: .destructive, action: deleteAllData)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This permanently deletes your history, settings, dictionary, snippets, saved recordings, the log, "
                + "downloaded speech models and saved API keys. Dictate then quits. This can't be undone.")
        }
    }

    /// The files, the keys, the app's defaults and its login item. A file that can't go (in use) is shown in Finder.
    /// Quits with `exit`, not `terminate`: nothing on the way out (window closing, a pending save) can write again.
    private func deleteAllData() {
        AudioMute.restore() // unmute first: the quit hook won't run
        let left = (try? DataFolder.clear(appSupport)) == nil
        if !left { try? FileManager.default.removeItem(at: appSupport) } // so a stray write (the log) can't recreate files
        Keychain.deleteAll()
        if let id = Bundle.main.bundleIdentifier { UserDefaults.standard.removePersistentDomain(forName: id) }
        try? SMAppService.mainApp.unregister()
        if left {
            let a = NSAlert()
            a.messageText = "Some files couldn't be deleted"
            a.informativeText = "Everything else is gone. Dictate will show the folder in Finder: move what is left to the Trash."
            a.runModal()
            NSWorkspace.shared.activateFileViewerSelecting([appSupport])
        }
        exit(0)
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

    /// A settings file can switch on things that send your words elsewhere or run a script: the person says yes first.
    private func confirmImport(_ warnings: [String]) -> Bool {
        let a = NSAlert()
        a.messageText = "This settings file turns on:"
        a.informativeText = warnings.map { "• \($0)" }.joined(separator: "\n")
        a.addButton(withTitle: "Import")
        a.addButton(withTitle: "Cancel")
        return a.runModal() == .alertFirstButtonReturn
    }

    private func importSettings() {
        guard let url = chooseFile(types: [.json]) else { return }
        do {
            message = try Store.shared.import(from: url, confirm: confirmImport) ? ("Imported.", false) : ("Nothing imported.", false)
        } catch {
            message = ("That file isn't a Dictate settings file.", true)
            log("settings import failed: \(errorKind(error))")
        }
    }
}
