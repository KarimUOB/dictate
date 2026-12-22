import AppKit
import SwiftUI

// MARK: - Screenshots (hidden): `Dictate --screenshots <folder> [--history] [--ready] [--light] [--ai plan|key|local]`
// Draws the setup window, each Settings page and the menu panel into PNG files, without showing a window or
// starting the app (no shortcut, no models). For checking layouts and for the README and website.
// The History page is only drawn with `--history`: it shows real dictations.

/// Draws as the front window does: switches and selections in the accent colour, not a background window's grey.
private final class FrontWindow: NSWindow {
    override var isKeyWindow: Bool { true }
    override var isMainWindow: Bool { true }
    // What AppKit's controls ask (not in the headers; only this hidden mode relies on it).
    @objc(hasKeyAppearance) func keyLook() -> Bool { true }
    @objc(_hasKeyAppearance) func keyLook2() -> Bool { true }
    @objc(hasMainAppearance) func mainLook() -> Bool { true }
    @objc(_hasMainAppearance) func mainLook2() -> Bool { true }
}

@MainActor enum Screenshots {
    static func main(_ args: [String]) -> Never {
        guard let i = args.firstIndex(of: "--screenshots"), i + 1 < args.count else {
            print("usage: Dictate --screenshots <folder> [--history]")
            exit(2)
        }
        let dir = URL(fileURLWithPath: (args[i + 1] as NSString).expandingTildeInPath, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        _ = NSApplication.shared
        if args.contains("--light") { NSApp.appearance = NSAppearance(named: .aqua) } // otherwise the Mac's own setting
        let app = App()

        func shoot(_ name: String, _ view: some View, _ size: NSSize?) {
            let host = NSHostingController(rootView: view)
            let w = FrontWindow(contentViewController: host)
            w.setContentSize(size ?? host.view.fittingSize)
            w.layoutIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(1.2)) // onAppear, and the views' one-second timers
            // Two pixels a point, as on a Retina screen (an offscreen window would give one).
            guard let v = w.contentView,
                  let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(v.bounds.width) * 2, pixelsHigh: Int(v.bounds.height) * 2,
                                             bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                             colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return }
            rep.size = v.bounds.size
            v.cacheDisplay(in: v.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent(name + ".png"))
            print(name)
        }

        let ai = args.firstIndex(of: "--ai").flatMap { $0 + 1 < args.count ? AIChoice(rawValue: args[$0 + 1]) : nil } ?? .plan
        shoot("setup", OnboardingView(app: app, setup: app.setup, height: 1500, aiChoice: ai), nil)
        for page in SettingsPage.allCases where page != .history || args.contains("--history") {
            app.settingsNav.page = page
            shoot("settings-\(page)", SettingsRoot(app: app, nav: app.settingsNav), NSSize(width: 780, height: page == .tips ? 3300 : 1100)) // Tips is long
        }
        if args.contains("--ready") { app.panel.hotkeyOn = true; app.setup.parakeet = .ready } // as it looks once set up
        for tab in PanelTab.allCases { // panel.png is the Home tab
            app.panel.tab = tab
            shoot(tab == .home ? "panel" : "panel-\(tab)", PanelView(app: app, panel: app.panel).background(Color(nsColor: .windowBackgroundColor)), nil) // a popover has no backdrop of its own
        }
        // The pill's shapes, on a mid grey (its glass has nothing behind it here).
        func pill(_ name: String, _ set: (PillModel) -> Void) {
            let m = PillModel()
            m.presented = true
            set(m)
            shoot("pill-\(name)", IslandView(model: m).background(Color.gray), Pill.canvas)
        }
        pill("message") { $0.state = .message; $0.label = "Didn't catch that" }
        pill("message-long") { $0.state = .message; $0.label = "Stopped listening after 3 minutes of silence · what you said is in History" }
        pill("offer") { $0.state = .message; $0.label = "Add “Karim” to your dictionary?"; $0.button = "Add" }
        pill("offer-long") { $0.state = .message; $0.label = "Write “Kubernetes” when Dictate hears “Cooper Netties”?"; $0.button = "Add" }
        pill("nudge") { $0.state = .message; $0.label = "You press Enter after dictating in Slack. Dictate can press it for you."; $0.icon = "lightbulb.fill"; $0.button = "Turn on" }
        pill("locked") { $0.state = .listening; $0.locked = true }
        pill("bottom-right") { $0.state = .listening; $0.placement = .bottomRight }
        pill("nudge-plain") { $0.state = .message; $0.label = "Long one? While holding the shortcut, press Space to keep recording hands-free."; $0.icon = "lightbulb.fill" }
        exit(0)
    }
}
