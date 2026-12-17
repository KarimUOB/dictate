import AppKit
import DictateCore
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Settings window: one window, a searchable sidebar of grouped pages, each page a scroll of cards

enum SettingsPage: String, CaseIterable, Identifiable {
    case general, shortcuts, permissions, transcription, cleanup, vocabulary, apps, history, tips, about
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
        case .tips: return "lightbulb"
        case .about: return "info.circle"
        }
    }

    /// More words the sidebar search finds the page by.
    var keywords: String {
        switch self {
        case .general: return "sounds pill notch microphone mic mute boost quiet tap login startup paste typing"
        case .shortcuts: return "fn key hotkey keyboard record tap hold edit translate paste last arabic"
        case .permissions: return "microphone mic accessibility input monitoring fn key globe privacy security system settings"
        case .transcription: return "parakeet apple cohere engine model download delete disk space boosting dictionary arabic recordings testing"
        case .cleanup: return "claude codex chatgpt ai provider model effort skip short context translate script hook"
        case .vocabulary: return "dictionary words aliases spelling snippet snippets trigger"
        case .apps: return "auto-send enter style web addresses url browser safari chrome"
        case .history: return "dictations search stats words per minute re-clean copy paste again clear"
        case .tips: return "help tricks how to guide troubleshooting problem fix not working stuck"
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
        (nil, [.tips, .about]),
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
    @Published var arabic = SetupPhase.idle // Apple's Arabic model
    @Published var cohere = SetupPhase.idle // for dictation, Arabic or both

    /// The setup of a dictation engine that downloads (Parakeet, Cohere); nil for Apple's.
    func phase(_ engine: Engine) -> SetupPhase? {
        switch engine {
        case .parakeet: return parakeet
        case .cohere: return cohere
        case .apple: return nil
        }
    }

    /// The setup of Arabic's model.
    func arabicPhase(_ model: ArabicModel) -> SetupPhase { model == .cohere ? cohere : arabic }

    /// A progress report: kept only while that model is still preparing, in whole percent.
    func progress(_ which: ReferenceWritableKeyPath<SetupStatus, SetupPhase>, _ fraction: Double) {
        guard case .preparing(let old) = self[keyPath: which] else { return }
        if old.map({ Int($0 * 100) }) != Int(fraction * 100) { self[keyPath: which] = .preparing(fraction) }
    }
}

/// The panel's look as a window: the sidebar (search, grouped pages) and the page, both on the panel's material.
struct SettingsRoot: View {
    let app: App
    @ObservedObject var nav: SettingsNavigation
    @ObservedObject var store = Store.shared
    @State private var query = ""
    @FocusState private var sidebarFocused: Bool

    private var page: SettingsPage { nav.page ?? .general }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider().ignoresSafeArea()
            VStack(alignment: .leading, spacing: 4) {
                Text(page.title).font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
                    .frame(maxWidth: 640, alignment: .leading)
                    .padding(.horizontal, 20)
                    .frame(maxWidth: .infinity)
                detail(page)
                if store.settings.showTips, let topic = Tip.Topic(rawValue: page.rawValue), !Tips.about(topic).isEmpty {
                    TipBar(tips: Tips.about(topic)) { nav.page = .tips }.id(page)
                }
            }
        }
        .frame(minWidth: 720, minHeight: 500)
        .background(PanelMaterial().ignoresSafeArea())
    }

    /// The pages by group, under the panel's grey captions. Up and down arrows move through the pages shown.
    private var sidebar: some View {
        VStack(spacing: 10) {
            searchField
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(SettingsPage.sidebar, id: \.pages) { group in
                        let pages = group.pages.filter { $0.matches(query) }
                        if !pages.isEmpty {
                            VStack(alignment: .leading, spacing: 2) {
                                if let header = group.header { SectionHeader(header).padding(.horizontal, 6).padding(.bottom, 4) }
                                ForEach(pages) { row($0) }
                            }
                        }
                    }
                    if !SettingsPage.allCases.contains(where: { $0.matches(query) }) {
                        Text("No results").foregroundStyle(.secondary).padding(.horizontal, 8)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 10)
            }
            .focusable()
            .focused($sidebarFocused)
            .focusEffectDisabled()
            .onMoveCommand { d in
                let pages = SettingsPage.sidebar.flatMap(\.pages).filter { $0.matches(query) }
                guard let i = pages.firstIndex(of: page) else { return }
                let j = d == .up ? i - 1 : d == .down ? i + 1 : i
                if pages.indices.contains(j) { nav.page = pages[j] }
            }
        }
        .frame(width: 210)
    }

    /// A page in the sidebar; the open one is tinted like the panel's chosen tab.
    private func row(_ p: SettingsPage) -> some View {
        Button {
            nav.page = p
            sidebarFocused = true // as a list would: the page's field (if any) ends its edit, arrows work
        } label: {
            HStack(spacing: 8) {
                Image(systemName: p.symbol).font(.system(size: 14, weight: .medium)).foregroundStyle(Color.accentColor)
                    .frame(width: 20).accessibilityHidden(true)
                Text(p.title)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .frame(minHeight: 30)
            .background(p == page ? Color.accentColor.opacity(0.18) : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(p == page ? .isSelected : [])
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
        .background(Color.primary.opacity(0.05), in: Capsule())
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08)))
        .padding(.horizontal, 10)
    }

    @ViewBuilder private func detail(_ page: SettingsPage) -> some View {
        switch page {
        case .general: GeneralPage()
        case .shortcuts: ShortcutsPage()
        case .permissions: PermissionsPage(app: app)
        case .transcription: TranscriptionPage(app: app, setup: app.setup)
        case .cleanup: CleanupPage(app: app)
        case .vocabulary: VocabularyPage()
        case .apps: AppsPage()
        case .history: HistoryPage(app: app, history: app.history)
        case .tips: TipsPage(nav: nav)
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
            host.sizingOptions = .minSize // the user sizes the window; a page's content never does
            let w = NSWindow(contentViewController: host)
            w.usePanelLook(title: "Dictate Settings")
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

extension NSWindow {
    /// The menu-bar panel's look (Settings, setup): the content fills the window, title bar included, over
    /// `PanelMaterial`. `title` names the window in the Window menu, Mission Control and VoiceOver; it isn't drawn.
    func usePanelLook(title: String) {
        self.title = title
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        styleMask.insert(.fullSizeContentView)
    }
}

/// The popover's translucency behind a whole window (behind-window blending, the default): the desktop shows
/// through, blurred. Light or dark with the system; dimmed while the window is inactive, like any Mac window.
struct PanelMaterial: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = .popover
        return v
    }

    func updateNSView(_ v: NSVisualEffectView, context: Context) {}
}

/// One tip under a page, with a button for the next and one for all of them.
struct TipBar: View {
    let tips: [Tip]
    let allTips: () -> Void
    @State private var index = Int.random(in: 0..<1000)

    var body: some View {
        let tip = tips[index % tips.count]
        Card(padding: 10) {
            HStack(spacing: 10) {
                Image(systemName: "lightbulb.fill").foregroundStyle(.yellow).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(tip.title).font(.callout.weight(.semibold))
                    Text(tip.text).font(.callout).foregroundStyle(.secondary)
                }
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Tip: \(tip.title). \(tip.text)")
                Spacer()
                if tips.count > 1 {
                    Button("Next tip", systemImage: "chevron.right") { index += 1 }
                        .labelStyle(.iconOnly).buttonStyle(.borderless).help("Next tip")
                }
                Button("All tips", action: allTips).buttonStyle(.link).font(.callout)
            }
        }
        .frame(maxWidth: 640, alignment: .leading)
        .padding(.horizontal, 20)
        .padding(.bottom, 14)
        .frame(maxWidth: .infinity)
    }
}

// MARK: Shared bits for the pages

/// A settings page: its cards in one scroll, centred, at most 640 wide, under the page's title.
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

/// The panel's grey uppercase caption, a card of rows with hairlines between them, and a grey note under it.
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
            if let title { SectionHeader(title).accessibilityAddTraits(.isHeader) }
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

/// A row with a switch on the right, the panel's size.
struct ToggleRow: View {
    let symbol: String
    let title: String
    var detail: String? = nil
    @Binding var isOn: Bool

    var body: some View {
        CardRow(symbol: symbol, title: title, detail: detail) {
            Toggle(title, isOn: $isOn).labelsHidden()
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
            case .idle: HStack { Text("Not set up").foregroundStyle(.secondary); Button("Download", action: retry) }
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
