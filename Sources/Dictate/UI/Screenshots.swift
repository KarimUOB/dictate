import AppKit
import SwiftUI

// MARK: - Screenshots (hidden): `Dictate --screenshots <folder> [--history]`
// Draws the setup window, each Settings page and the menu panel into PNG files, without showing a window or
// starting the app (no shortcut, no models). For checking layouts and for the README and website.
// The History page is only drawn with `--history`: it shows real dictations.

@MainActor enum Screenshots {
    static func main(_ args: [String]) -> Never {
        guard let i = args.firstIndex(of: "--screenshots"), i + 1 < args.count else {
            print("usage: Dictate --screenshots <folder> [--history]")
            exit(2)
        }
        let dir = URL(fileURLWithPath: (args[i + 1] as NSString).expandingTildeInPath, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        _ = NSApplication.shared
        let app = App()

        func shoot(_ name: String, _ view: some View, _ size: NSSize?) {
            let host = NSHostingController(rootView: view)
            let w = NSWindow(contentViewController: host)
            w.setContentSize(size ?? host.view.fittingSize)
            w.layoutIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(1.2)) // onAppear, and the views' one-second timers
            guard let v = w.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
            v.cacheDisplay(in: v.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent(name + ".png"))
            print(name)
        }

        shoot("setup", OnboardingView(app: app, setup: app.setup, height: 1500), nil)
        for page in SettingsPage.allCases where page != .history || args.contains("--history") {
            app.settingsNav.page = page
            shoot("settings-\(page)", SettingsRoot(app: app, nav: app.settingsNav), NSSize(width: 780, height: page == .tips ? 3300 : 1100)) // Tips is long
        }
        shoot("panel", PanelView(app: app, panel: app.panel).background(Color(nsColor: .windowBackgroundColor)), nil) // a popover has no backdrop of its own
        exit(0)
    }
}
