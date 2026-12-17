import AVFoundation
import AppKit
import DictateCore
import SwiftUI

// MARK: - Menu-bar panel (after Vorssaint): the icon opens a popover with the logo and status, a tab bar
// (Home, History, Vocabulary), the tab's cards, then Settings and Quit.

/// The popover, and what it shows live: the newest dictation's stage and whether the hotkey works.
/// Showing it brings Dictate to the front (so its fields take typing and Esc reaches it); the app that was
/// in front is `covered`, gets dictations started meanwhile (`frontApp`), and gets the front back when the
/// panel closes. Every paste closes the panel first: it is never pasted into.
@MainActor final class MenuPanel: NSObject, ObservableObject, NSPopoverDelegate {
    @Published var stage: Job.Stage?
    @Published var hotkeyOn = false
    @Published var online = true
    @Published var micSilent = false // the last recording was exact zeros
    @Published var globeConflict = false // dictating with fn while macOS gives the 🌐 key a job: checked at each open
    @Published var tab = PanelTab.home
    @Published var tipIndex = Int.random(in: 0..<Tips.all.count) // the tip on Home; the next one at every open
    /// The app in front when the panel opened, while it is open; nil if that was Dictate.
    private(set) var covered: NSRunningApplication?
    private let popover = NSPopover()
    private var closedAt = Date.distantPast
    private var escMonitor: Any?

    override init() {
        super.init()
        popover.behavior = .transient
        popover.delegate = self
        NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) {
            [weak self] _ in MainActor.assumeIsolated { self?.close() }
        }
    }

    var isShown: Bool { popover.isShown }
    /// The popover closed on this click's mouse-down (a click on the icon while it was open).
    var justClosed: Bool { Date().timeIntervalSince(closedAt) < 0.3 }

    func toggle(_ app: App, from button: NSStatusBarButton) {
        if popover.isShown { close(); return }
        // The popover closes on the mouse-down outside it: that same click on the icon must not reopen it.
        guard Date().timeIntervalSince(closedAt) > 0.3 else { return }
        if popover.contentViewController == nil {
            let host = NSHostingController(rootView: PanelView(app: app, panel: self))
            host.sizingOptions = [.preferredContentSize]
            popover.contentViewController = host
        }
        tab = .home // every open starts on Home
        tipIndex = (tipIndex + 1) % Tips.all.count
        globeConflict = GlobeKey.conflicts(usageType: UserDefaults(suiteName: "com.apple.HIToolbox")?.object(forKey: "AppleFnUsageType") as? Int,
                                           usesFn: Store.shared.settings.shortcuts.contains { $0.trigger == .fn })
        let front = NSWorkspace.shared.frontmostApplication
        covered = front?.processIdentifier == getpid() ? nil : front
        popover.appearance = NSApp.effectiveAppearance // the system's light or dark, not the menu bar's
        popover.animates = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        NSApp.activate()
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
        escMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard e.keyCode == 53 else { return e } // Esc
            MainActor.assumeIsolated { self?.close() }
            return nil
        }
    }

    /// `handBack`: false when the panel opens one of Dictate's windows (or a paste brings its own app
    /// forward), so the covered app isn't brought back.
    func close(handBack: Bool = true) {
        guard popover.isShown else { return }
        if !handBack { covered = nil }
        popover.close()
        didClose()
    }

    func popoverDidClose(_ n: Notification) { didClose() }

    /// Runs once per close (from `close` or the popover's own closing).
    private func didClose() {
        closedAt = Date()
        if let escMonitor { NSEvent.removeMonitor(escMonitor) }
        escMonitor = nil
        guard let c = covered else { return }
        covered = nil
        // Only while Dictate is still in front, and has no window of its own open.
        if NSApp.isActive, !c.isTerminated, !NSApp.windows.contains(where: { $0.isVisible && $0.canBecomeMain }) { c.activate() }
    }
}

extension App {
    /// The app in front, or while the panel is open, the app it covered: a dictation started now goes there.
    var frontApp: NSRunningApplication? { panel.covered ?? NSWorkspace.shared.frontmostApplication }

    /// Before pasting into the front app: closes the panel, brings back the app it covered and waits for
    /// it (up to 0.5 s).
    func closePanelBeforePaste() async {
        guard panel.isShown else { return }
        let back = panel.covered
        panel.close(handBack: false)
        guard let back, !back.isTerminated else { return }
        back.activate()
        for _ in 0..<10 where !back.isActive { try? await Task.sleep(for: .milliseconds(50)) }
    }

    /// Opens a Settings page from the panel; Dictate keeps the front for its window.
    func openFromPanel(_ page: SettingsPage) {
        panel.close(handBack: false)
        openSettings(page: page)
    }
}

extension WordDictionary {
    /// Adds `term`, or merges `aliases` (comma-separated) into the entry already spelled that way (any case).
    func addEntry(_ term: String, aliases: String) {
        let t = term.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return }
        let al = aliases.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if let i = entries.firstIndex(where: { $0.term.lowercased() == t.lowercased() }) {
            entries[i].aliases = Array(Set(entries[i].aliases + al))
        } else {
            entries.insert(DictEntry(term: t, aliases: al), at: 0)
        }
    }
}

// MARK: - Views

enum PanelTab: CaseIterable {
    case home, history, vocabulary

    var title: String {
        switch self {
        case .home: return "Home"
        case .history: return "History"
        case .vocabulary: return "Vocabulary"
        }
    }

    var symbol: String {
        switch self {
        case .home: return "house"
        case .history: return "clock"
        case .vocabulary: return "character.book.closed"
        }
    }
}

struct PanelView: View {
    let app: App
    @ObservedObject var panel: MenuPanel
    @ObservedObject var store = Store.shared

    var body: some View {
        VStack(spacing: 14) {
            VStack(spacing: 6) {
                Image(nsImage: MenuBarIcon.image(.outline)).resizable().frame(width: 22, height: 22).frame(width: 34, height: 34).background(Color.primary.opacity(0.25), in: Circle())
                    .accessibilityLabel("Dictate")
                Text(status).font(.callout).foregroundStyle(.secondary)
            }
            tabBar
            ScrollView {
                switch panel.tab {
                case .home: HomeTab(app: app, panel: panel, setup: app.setup, history: app.history)
                case .history: HistoryTab(app: app, history: app.history)
                case .vocabulary: VocabularyTab(app: app)
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxHeight: 440)
            .fixedSize(horizontal: false, vertical: true) // as tall as the tab, up to 440, then it scrolls
            // Under the scroll, so a warning card on Home never pushes it out of sight.
            if panel.tab == .home && store.settings.showTips { tipCard }
            HStack(spacing: 12) {
                Button { app.openSettingsWindow() } label: { Label("Settings", systemImage: "gearshape") }
                    .keyboardShortcut(",")
                Button { NSApp.terminate(nil) } label: { Label("Quit", systemImage: "power") }
            }
            .buttonStyle(WideButtonStyle())
        }
        .padding(16)
        .frame(width: 360)
    }

    /// One tip, the next at every open. A click opens them all.
    private var tipCard: some View {
        let tip = Tips.all[panel.tipIndex % Tips.all.count]
        return Button { app.openFromPanel(.tips) } label: {
            Card(padding: 10) {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "lightbulb.fill").font(.caption).foregroundStyle(.yellow).accessibilityHidden(true)
                    (Text(tip.title).fontWeight(.semibold) + Text("  " + tip.text))
                        .font(.caption).foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("All tips")
        .accessibilityLabel("Tip: \(tip.title). \(tip.text)")
        .accessibilityHint("Opens all tips")
    }

    private var status: String {
        let s = store.settings
        switch panel.stage {
        case nil:
            let keys = s.shortcuts.filter { $0.action == .dictate }.map { $0.trigger.title }
            return !panel.hotkeyOn ? "Shortcut off: allow Accessibility and Input Monitoring"
                : keys.isEmpty ? "Ready (no dictate shortcut)" : "Ready (\(keys.joined(separator: " / ")))"
        case .recording: return "Recording…"
        case .transcribing: return "Transcribing…"
        case .cleaning: return s.tapWhileProcessing == .skipCleanup ? "Cleaning up… (tap to skip)" : "Cleaning up…"
        }
    }

    private var tabBar: some View {
        HStack(spacing: 4) {
            ForEach(PanelTab.allCases, id: \.self) { t in
                Button { panel.tab = t } label: {
                    Image(systemName: t.symbol).font(.system(size: 16, weight: .medium))
                        .foregroundStyle(panel.tab == t ? Color.accentColor : Color.secondary)
                        .frame(maxWidth: .infinity, minHeight: 34)
                        .background(panel.tab == t ? Color.accentColor.opacity(0.18) : .clear,
                                    in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(t.title)
                .accessibilityLabel(t.title)
                .accessibilityAddTraits(panel.tab == t ? .isSelected : [])
            }
        }
        .padding(5)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.08)))
    }
}

/// "^⌘V": a shortcut as a small key cap.
struct KeyCap: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
    }
}

/// A section header's small trailing link ("Show all", "Manage").
private struct HeaderLink: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(title, action: action).buttonStyle(.plain).font(.caption.weight(.semibold)).foregroundStyle(Color.accentColor)
    }
}

private struct HomeTab: View {
    let app: App
    @ObservedObject var panel: MenuPanel
    @ObservedObject var setup: SetupStatus
    @ObservedObject var history: History
    @ObservedObject var updater = Updater.shared
    @ObservedObject var store = Store.shared
    @State private var mics: [AVCaptureDevice] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !panel.hotkeyOn {
                Card {
                    HStack(spacing: 12) {
                        IconTile(symbol: "exclamationmark.triangle.fill", tint: .orange)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Hotkey off").font(.body.weight(.medium))
                            Text("Allow Accessibility and Input Monitoring for Dictate.").font(.callout).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 8)
                        Button("Retry") { app.installTap() }
                    }
                }
            }
            if panel.micSilent {
                let denied = app.micDenied // a denied microphone also gives pure silence: say which it is
                Card {
                    HStack(spacing: 12) {
                        IconTile(symbol: "mic.slash.fill", tint: .orange)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(denied ? "Microphone access is off" : "Microphone gave no sound").font(.body.weight(.medium))
                            Text(denied ? "Allow Dictate to use the microphone in System Settings."
                                 : "If your MacBook lid is closed its mic is off. Pick another microphone below.")
                                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                        if denied {
                            Spacer(minLength: 8)
                            Button("Open") { Pane.open(Pane.microphone) }
                        }
                    }
                }
            }
            if panel.globeConflict {
                Card {
                    HStack(spacing: 12) {
                        IconTile(symbol: "exclamationmark.triangle.fill", tint: .orange)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("The 🌐 key also opens something in macOS").font(.body.weight(.medium))
                            Text("Set System Settings → Keyboard → Press 🌐 key to: Do Nothing.")
                                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 8)
                        Button("Open") { Pane.open(Pane.keyboard) }
                    }
                }
            }
            if let v = updater.available {
                Button {
                    app.panel.close(handBack: false)
                    Updater.checkNow()
                } label: {
                    Card { CardRow(symbol: "arrow.down.circle", title: "Update to \(v)", detail: "See what's new and install") { chevron } }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            SectionHeader("Dictation")
            Card {
                CardRow(symbol: "keyboard", title: "Shortcut") {
                    if keys.isEmpty {
                        Text("None").foregroundStyle(.secondary)
                    } else {
                        HStack(spacing: 4) { ForEach(keys.indices, id: \.self) { KeyCap(keys[$0]) } }
                    }
                }
                Divider()
                CardRow(symbol: "waveform", title: engine.name, detail: engine.ready ? nil : engine.note) {
                    // Not downloaded: the button says it; the row is too narrow for both.
                    if setup.phase(store.settings.engine) == .idle { Button("Download") { app.downloadDictationModel() } }
                    else { StatusDot(on: engine.ready, onText: "Ready", offText: engine.state) }
                }
            }
            SectionHeader("Quick settings")
            Card {
                CardRow(symbol: "mic", title: "Microphone") {
                    Picker("Microphone", selection: $store.settings.micDeviceUID) {
                        Text("System default").tag(String?.none)
                        ForEach(mics, id: \.uniqueID) { Text($0.localizedName).tag(Optional($0.uniqueID)) }
                        if let uid = store.settings.micDeviceUID, !mics.contains(where: { $0.uniqueID == uid }) {
                            Text("Not connected").tag(Optional(uid))
                        }
                    }
                    .labelsHidden().frame(maxWidth: 160) // long mic names truncate; the title keeps its line
                }
                CardRow(symbol: "sparkles", title: "AI cleanup", detail: cleanupNote) {
                    Toggle("AI cleanup", isOn: $store.settings.cleanupEnabled).toggleStyle(.switch).labelsHidden()
                        .disabled(notSetUp && !store.settings.cleanupEnabled)
                }
                .contentShape(Rectangle())
                .onTapGesture { if notSetUp { app.openFromPanel(.cleanup) } } // the page that sets it up
                CardRow(symbol: "speaker.slash", title: "Mute while recording") {
                    Toggle("Mute while recording", isOn: $store.settings.muteWhileRecording).toggleStyle(.switch).labelsHidden()
                }
                if store.settings.arabicEnabled {
                    CardRow(symbol: "character.bubble", title: "Arabic", detail: arabicNote) {
                        Toggle("Arabic", isOn: $store.settings.arabicActive).toggleStyle(.switch).labelsHidden()
                    }
                }
            }
            if !history.items.isEmpty && store.settings.showStats {
                // Dictations only, as on the History page.
                let today = history.items.filter { $0.kind == .dictation && Calendar.current.isDateInToday($0.date) }
                let s = Stats.compute(items: today.map { ($0.text, $0.duration) })
                Text("\(s.words.formatted()) word\(s.words == 1 ? "" : "s") today"
                     + (s.minutesSaved > 0 ? " · \(s.minutesSaved) min saved" : ""))
                    .font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity)
            }
        }
        .onAppear {
            mics = AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone, .external], mediaType: .audio, position: .unspecified).devices
        }
    }

    private var notSetUp: Bool { store.settings.providerProblem != nil }

    private var cleanupNote: String {
        let s = store.settings
        if notSetUp { return "Not set up" }
        if s.cleanupEnabled && s.skipCleanupOffline && !panel.online { return "Offline: skipped until you're back online" }
        switch s.provider {
        case .claude: return "Claude"
        case .codex: return "Codex"
        case .api: return s.apiService.label
        }
    }

    private var chevron: some View {
        Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
    }

    private var keys: [String] { store.settings.shortcuts.filter { $0.action == .dictate }.map { $0.trigger.title } }

    /// The chosen engine; Parakeet's or Cohere's setup as the Transcription page shows it.
    private var engine: (name: String, ready: Bool, state: String, note: String) {
        guard let phase = setup.phase(store.settings.engine) else {
            return ("Apple", app.apple.isReady, "Setting up…", "Apple's on-device transcriber")
        }
        let name = store.settings.engine == .cohere ? "Cohere" : "Parakeet"
        let note = "Using Apple's until it's ready"
        switch phase {
        case .ready: return (name, true, "Ready", note)
        case .preparing(let p?): return (name, false, "Downloading \(Int(p * 100))%", note)
        case .preparing(nil): return (name, false, "Setting up…", note)
        case .failed: return (name, false, "Couldn't set it up", note)
        case .idle: return (name, false, "Not set up", note)
        }
    }

    private var arabicNote: String? {
        switch setup.arabicPhase(store.settings.arabicModel) {
        case .ready: return nil
        case .preparing(let p?): return "Downloading \(Int(p * 100))%"
        case .preparing(nil): return "Setting up…"
        case .failed, .idle: return "Not ready"
        }
    }
}

private struct HistoryTab: View {
    let app: App
    @ObservedObject var history: History
    @State private var copied: Date? // the item just copied, for a moment

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: "Recent") { HeaderLink(title: "Show all") { app.openFromPanel(.history) } }
            if history.items.isEmpty {
                Card { Text("No dictations yet").foregroundStyle(.secondary) }
            }
            ForEach(Array(history.items.prefix(8))) { item in
                Card(padding: 10) {
                    HStack(spacing: 8) {
                        Button { copy(item.text, item.date) } label: {
                            HStack(spacing: 10) {
                                Text(item.date.formatted(date: .omitted, time: .shortened))
                                    .font(.callout).monospacedDigit().foregroundStyle(.secondary)
                                    .frame(minWidth: 60, alignment: .leading) // "9:05 AM" and "12:42 PM" line up
                                if copied == item.date {
                                    Label("Copied", systemImage: "checkmark").foregroundStyle(Color.accentColor)
                                } else {
                                    Text(item.text.split(whereSeparator: \.isNewline).first.map(String.init) ?? "").lineLimit(1)
                                }
                                Spacer(minLength: 0)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(item.text)
                        .accessibilityHint("Copies the text")
                        Menu { actions(item) } label: { Image(systemName: "ellipsis") }
                            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                            .help("More actions").accessibilityLabel("More actions")
                    }
                }
                .contextMenu { actions(item) }
            }
        }
        .task(id: copied) {
            guard copied != nil else { return }
            try? await Task.sleep(for: .seconds(1.2))
            copied = nil
        }
    }

    private func copy(_ text: String, _ date: Date) {
        Paster.copy(text)
        copied = date
    }

    @ViewBuilder private func actions(_ item: Item) -> some View {
        Button("Copy") { copy(item.text, item.date) }
        if item.raw != item.text { Button("Copy Raw Transcript") { copy(item.raw, item.date) } }
        Divider()
        Button("Add Word to Dictionary…") {
            app.panel.close(handBack: false)
            app.addWord(from: item)
        }
    }
}

private struct VocabularyTab: View {
    let app: App
    @ObservedObject var dict = WordDictionary.shared
    @State private var term = ""
    @State private var aliases = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader("Add a word")
            Card {
                TextField("Word or name, e.g. Kubernetes", text: $term)
                TextField("Heard as (optional, comma-separated)", text: $aliases)
                HStack {
                    Text("Aliases are what Dictate keeps mishearing.").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Add") {
                        dict.addEntry(term, aliases: aliases)
                        term = ""; aliases = ""
                    }
                    .keyboardShortcut(.defaultAction)
                    .disabled(term.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            HStack {
                Text("\(dict.entries.count) word\(dict.entries.count == 1 ? "" : "s") in your dictionary")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                HeaderLink(title: "Manage") { app.openFromPanel(.vocabulary) }
            }
            .padding(.horizontal, 2)
        }
    }
}
