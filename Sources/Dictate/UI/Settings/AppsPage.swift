import AppKit
import DictateCore
import SwiftUI

struct AppsPage: View {
    @ObservedObject var store = Store.shared
    @State private var newURL = ""

    var body: some View {
        Form {
            Section {
                if store.settings.appRules.isEmpty {
                    Text("No apps yet").foregroundStyle(.secondary)
                } else {
                    HStack {
                        Text("App")
                        Spacer()
                        Text("Auto-send").frame(width: 80)
                        Text("Style").frame(width: 120)
                        Color.clear.frame(width: 20)
                    }
                    .font(.caption).foregroundStyle(.secondary)
                }
                ForEach(store.settings.appRules, id: \.bundleID) { rule in
                    HStack {
                        Text(rule.name)
                        Spacer()
                        Toggle("Auto-send", isOn: Binding(get: { rule.autoSend }, set: { v in update(rule) { $0.autoSend = v } }))
                            .labelsHidden().frame(width: 80)
                        Picker("Style", selection: Binding(get: { rule.style }, set: { v in update(rule) { $0.style = v } })) {
                            ForEach(Style.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                        }
                        .labelsHidden().frame(width: 120)
                        Button { store.settings.appRules.removeAll { $0.bundleID == rule.bundleID } } label: {
                            Image(systemName: "minus.circle")
                        }
                        .buttonStyle(.borderless).help("Remove").frame(width: 20)
                    }
                }
                HStack {
                    Spacer()
                    Menu("Add App") {
                        ForEach(runningApps(), id: \.bundleID) { a in Button(a.name) { add(a.bundleID, a.name) } }
                        Divider()
                        Button("Choose from Applications…") { chooseApp() }
                    }
                    .fixedSize()
                }
            } header: {
                Text("Apps")
            } footer: {
                Note("Auto-send presses Enter after pasting in that app. Style sets how cleanup writes there.")
            }
            Section {
                ForEach(store.settings.autoSendURLs, id: \.self) { url in
                    HStack {
                        Text(url)
                        Spacer()
                        Button { store.settings.autoSendURLs.removeAll { $0 == url } } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.borderless).help("Remove")
                    }
                }
                HStack {
                    TextField("Web address", text: $newURL, prompt: Text("localhost:3773")).labelsHidden().onSubmit(addURL)
                    Button("Add", action: addURL).disabled(newURL.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            } header: {
                Text("Auto-Send Web Addresses")
            } footer: {
                Note("In Safari, Chrome, Brave and Arc, Enter is pressed after pasting when the tab is on one of these addresses (host, or host:port).")
            }
        }
        .formStyle(.grouped)
    }

    private func update(_ rule: AppRule, _ change: (inout AppRule) -> Void) {
        guard let i = store.settings.appRules.firstIndex(of: rule) else { return }
        change(&store.settings.appRules[i])
    }

    private func add(_ bundleID: String, _ name: String) {
        guard !store.settings.appRules.contains(where: { $0.bundleID == bundleID }) else { return }
        store.settings.appRules.append(AppRule(bundleID: bundleID, name: name, autoSend: false, style: .standard))
    }

    /// Apps with a window open now, without a rule yet, by name.
    private func runningApps() -> [(bundleID: String, name: String)] {
        let taken = Set(store.settings.appRules.map(\.bundleID) + [Bundle.main.bundleIdentifier ?? ""])
        let apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
            .compactMap { a in a.bundleIdentifier.map { (bundleID: $0, name: a.localizedName ?? $0) } }
            .filter { !taken.contains($0.bundleID) }
        return Dictionary(apps.map { ($0.bundleID, $0) }, uniquingKeysWith: { a, _ in a }).values
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private func chooseApp() {
        guard let url = chooseFile(in: URL(fileURLWithPath: "/Applications"), types: [.application]),
              let id = Bundle(url: url)?.bundleIdentifier else { return }
        let name = FileManager.default.displayName(atPath: url.path)
        add(id, name.hasSuffix(".app") ? String(name.dropLast(4)) : name)
    }

    private func addURL() {
        let url = newURL.trimmingCharacters(in: .whitespaces)
        guard !url.isEmpty else { return }
        if !store.settings.autoSendURLs.contains(url) { store.settings.autoSendURLs.append(url) }
        newURL = ""
    }
}
