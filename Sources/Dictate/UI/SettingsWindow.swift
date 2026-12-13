import AppKit
import DictateCore
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Settings window: one window, a sidebar of pages (like System Settings)

enum SettingsPage: String, CaseIterable, Identifiable {
    case general, shortcuts, transcription, cleanup, apps, history, vocabulary, about
    var id: Self { self }

    var title: String { self == .cleanup ? "AI Cleanup" : rawValue.capitalized }

    var symbol: String {
        switch self {
        case .general: return "gearshape"
        case .shortcuts: return "keyboard"
        case .transcription: return "waveform"
        case .cleanup: return "sparkles"
        case .apps: return "square.grid.2x2"
        case .history: return "clock"
        case .vocabulary: return "character.book.closed"
        case .about: return "info.circle"
        }
    }
}

/// The page the window shows; the menu's "History…" and "Settings…" set it.
@MainActor final class SettingsNavigation: ObservableObject {
    @Published var page: SettingsPage? = .general
}

/// A model being set up in the background, as Settings shows it.
enum SetupPhase: Equatable {
    case idle
    case preparing(Double?) // download progress 0...1, nil before the first report
    case ready
    case failed
}

/// What the Transcription page shows about the models being set up.
@MainActor final class SetupStatus: ObservableObject {
    @Published var parakeet = SetupPhase.idle
    @Published var arabic = SetupPhase.idle

    /// A progress report: kept only while that model is still preparing, in whole percent.
    func progress(_ which: ReferenceWritableKeyPath<SetupStatus, SetupPhase>, _ fraction: Double) {
        guard case .preparing(let old) = self[keyPath: which] else { return }
        if old.map({ Int($0 * 100) }) != Int(fraction * 100) { self[keyPath: which] = .preparing(fraction) }
    }
}

struct SettingsRoot: View {
    let app: App
    @ObservedObject var nav: SettingsNavigation

    var body: some View {
        NavigationSplitView {
            List(SettingsPage.allCases, selection: $nav.page) { p in
                Label(p.title, systemImage: p.symbol)
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 200, max: 240)
        } detail: {
            let page = nav.page ?? .general
            detail(page).navigationTitle(page.title)
        }
        .frame(minWidth: 720, minHeight: 500)
    }

    @ViewBuilder private func detail(_ page: SettingsPage) -> some View {
        switch page {
        case .general: GeneralPage()
        case .shortcuts: ShortcutsPage()
        case .transcription: TranscriptionPage(app: app, setup: app.setup)
        case .cleanup: CleanupPage()
        case .apps: AppsPage()
        case .history: HistoryPage(app: app, history: app.history)
        case .vocabulary: VocabularyPage()
        case .about: AboutPage(app: app)
        }
    }
}

extension App: NSWindowDelegate {
    /// Opens the Settings window at `page` (one window, made on first use and released when closed).
    func openSettings(page: SettingsPage) {
        settingsNav.page = page
        if settingsWindow == nil {
            let host = NSHostingController(rootView: SettingsRoot(app: self, nav: settingsNav))
            host.sceneBridgingOptions = [.title, .toolbars] // the page title and the sidebar toggle in the title bar
            let w = NSWindow(contentViewController: host)
            w.styleMask.insert(.fullSizeContentView)
            w.toolbarStyle = .unified
            w.setContentSize(NSSize(width: 780, height: 560))
            w.isReleasedWhenClosed = false
            w.delegate = self
            w.center()
            settingsWindow = w
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ n: Notification) {
        let w = n.object as? NSWindow
        if w === onboardingWindow { onboardingClosed() }
        guard w === settingsWindow else { return }
        DispatchQueue.main.async { self.settingsWindow = nil } // after AppKit finishes closing it
    }
}

// MARK: Shared bits for the pages

/// A grey explanation line under a control.
struct Note: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
}

/// A model's setup as one row: progress, ready, or failed with Retry.
struct SetupRow: View {
    let title: String
    let phase: SetupPhase
    let retry: () -> Void

    var body: some View {
        LabeledContent(title) {
            switch phase {
            case .idle: Text("Not set up").foregroundStyle(.secondary)
            case .preparing(let p?):
                ProgressView(value: p) { EmptyView() } currentValueLabel: { Text("Downloading \(Int(p * 100))%") }
                    .frame(width: 180)
            case .preparing(nil): HStack { ProgressView().controlSize(.small); Text("Setting up…").foregroundStyle(.secondary) }
            case .ready: Label("Ready", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            case .failed: HStack { Text("Couldn't set it up").foregroundStyle(.secondary); Button("Retry", action: retry) }
            }
        }
    }
}

/// The file the user picks, or nil if they cancel. `types` limits what can be picked.
@MainActor func chooseFile(in directory: URL? = nil, types: [UTType] = []) -> URL? {
    let panel = NSOpenPanel()
    panel.directoryURL = directory
    panel.canChooseDirectories = false
    panel.allowsMultipleSelection = false
    if !types.isEmpty { panel.allowedContentTypes = types }
    return panel.runModal() == .OK ? panel.url : nil
}
