import AppKit
import DictateCore
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Settings window: one window, a searchable sidebar of grouped pages, each page a scroll of cards

enum SettingsPage: String, CaseIterable, Identifiable {
    case general, shortcuts, permissions, transcription, cleanup, vocabulary, apps, history, about
    var id: Self { self }

    var title: String { self == .cleanup ? "AI Cleanup" : rawValue.capitalized }

    var symbol: String {
        switch self {
        case .general: return "gearshape"
        case .shortcuts: return "keyboard"
        case .permissions: return "hand.raised"
        case .transcription: return "waveform"
        case .cleanup: return "sparkles"
        case .vocabulary: return "character.book.closed"
        case .apps: return "square.grid.2x2"
        case .history: return "clock"
        case .about: return "info.circle"
        }
    }

    /// More words the sidebar search finds the page by.
    var keywords: String {
        switch self {
        case .general: return "sounds pill notch microphone mic mute boost quiet tap login startup paste typing"
        case .shortcuts: return "fn key hotkey keyboard record tap hold edit translate paste last arabic"
        case .permissions: return "microphone mic accessibility input monitoring fn key globe privacy security system settings"
        case .transcription: return "parakeet apple engine model download boosting dictionary arabic recordings testing"
        case .cleanup: return "claude codex chatgpt ai provider model effort skip short context translate script hook"
        case .vocabulary: return "dictionary words aliases spelling snippet snippets trigger"
        case .apps: return "auto-send enter style web addresses url browser safari chrome"
        case .history: return "dictations search stats words per minute re-clean copy paste again clear"
        case .about: return "version updates setup import export"
        }
    }

    /// The title or a keyword contains `query` (an empty query matches everything).
    func matches(_ query: String) -> Bool {
        let q = query.trimmingCharacters(in: .whitespaces)
        return q.isEmpty || title.localizedCaseInsensitiveContains(q) || keywords.localizedCaseInsensitiveContains(q)
    }

    /// The sidebar, top to bottom: groups with a small grey header (nil: none).
    static let sidebar: [(header: String?, pages: [SettingsPage])] = [
        ("Essentials", [.general, .shortcuts, .permissions]),
        ("Speech", [.transcription, .cleanup, .vocabulary]),
        ("Apps", [.apps]),
        ("Data", [.history]),
        (nil, [.about]),
    ]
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
    @State private var query = ""

    var body: some View {
        NavigationSplitView {
            VStack(spacing: 6) {
                searchField
                List(selection: $nav.page) {
                    ForEach(SettingsPage.sidebar, id: \.pages) { group in
                        let pages = group.pages.filter { $0.matches(query) }
                        if !pages.isEmpty {
                            Section {
                                ForEach(pages) { Label($0.title, systemImage: $0.symbol) }
                            } header: {
                                if let header = group.header { Text(header) }
                            }
                        }
                    }
                    if !SettingsPage.allCases.contains(where: { $0.matches(query) }) {
                        Text("No results").foregroundStyle(.secondary)
                    }
                }
                .listStyle(.sidebar)
            }
            .navigationSplitViewColumnWidth(min: 190, ideal: 210, max: 260)
        } detail: {
            let page = nav.page ?? .general
            detail(page).navigationTitle(page.title)
        }
        .frame(minWidth: 720, minHeight: 500)
    }

    /// "Search settings"; Return opens the first page found.
    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
            TextField("Search settings", text: $query)
                .textFieldStyle(.plain)
                .onSubmit { if let first = SettingsPage.allCases.first(where: { $0.matches(query) }) { nav.page = first } }
            if !query.isEmpty {
                Button("Clear Search", systemImage: "xmark.circle.fill") { query = "" }
                    .labelStyle(.iconOnly).buttonStyle(.borderless).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(Color.primary.opacity(0.06), in: Capsule())
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08)))
        .padding(.horizontal, 10)
    }

    @ViewBuilder private func detail(_ page: SettingsPage) -> some View {
        switch page {
        case .general: GeneralPage()
        case .shortcuts: ShortcutsPage()
        case .permissions: PermissionsPage(app: app)
        case .transcription: TranscriptionPage(app: app, setup: app.setup)
        case .cleanup: CleanupPage()
        case .vocabulary: VocabularyPage()
        case .apps: AppsPage()
        case .history: HistoryPage(app: app, history: app.history)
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
            host.sizingOptions = .minSize // the user sizes the window; a page's content never does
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

/// A settings page: its cards in one scroll, centred, at most 640 wide. The scroll view keeps them
/// clear of the title bar (the window draws under it) and scrolls them under it.
struct CardPage<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) { content }
                .frame(maxWidth: 640, alignment: .leading)
                .padding(20)
                .frame(maxWidth: .infinity)
        }
        .toggleStyle(.switch)
    }
}

/// A bold title, a card of rows with hairlines between them, and a grey note under it.
struct CardSection<Content: View>: View {
    let title: String?
    let footer: String?
    let content: Content

    init(_ title: String? = nil, footer: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.footer = footer
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title { Text(title).font(.headline).padding(.leading, 2).accessibilityAddTraits(.isHeader) }
            Card {
                Group(subviews: content) { rows in
                    ForEach(rows) { row in
                        if row.id != rows.first?.id { Divider() }
                        row
                    }
                }
            }
            if let footer { Note(footer).padding(.horizontal, 2) }
        }
    }
}

/// A row with a switch on the right.
struct ToggleRow: View {
    let symbol: String
    let title: String
    var detail: String? = nil
    @Binding var isOn: Bool

    var body: some View {
        CardRow(symbol: symbol, title: title, detail: detail) {
            Toggle(title, isOn: $isOn).labelsHidden().controlSize(.small)
        }
    }
}

/// A grey explanation line under a control.
struct Note: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
}

/// A model's setup as one row: progress, ready, or failed with Retry.
struct SetupRow: View {
    let symbol: String
    let title: String
    let phase: SetupPhase
    let retry: () -> Void

    var body: some View {
        CardRow(symbol: symbol, title: title) {
            switch phase {
            case .idle: Text("Not set up").foregroundStyle(.secondary)
            case .preparing(let p?):
                ProgressView(value: p) { EmptyView() } currentValueLabel: { Text("Downloading \(Int(p * 100))%") }
                    .frame(width: 180)
            case .preparing(nil): HStack { ProgressView().controlSize(.small); Text("Setting up…").foregroundStyle(.secondary) }
            case .ready: StatusDot(on: true, onText: "Ready")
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
