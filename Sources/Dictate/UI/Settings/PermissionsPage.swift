import AVFoundation
import SwiftUI

/// What Dictate is allowed to do, read like setup does: when the page opens, then every second.
struct PermissionsPage: View {
    let app: App
    @State private var status: OnboardingView.Status
    @State private var stuckFor = 0 // seconds both permissions have been on with no shortcut working

    init(app: App) {
        self.app = app
        _status = State(initialValue: OnboardingView.read(app))
    }

    var body: some View {
        CardPage {
            CardSection(footer: "Each row updates itself when you change it in System Settings.") {
                if status.mic == .notDetermined {
                    row("mic", "Microphone", "So Dictate can hear you.", granted: false, offText: "Not asked yet",
                        button: "Allow", action: Pane.requestMicrophone)
                } else {
                    row("mic", "Microphone", "So Dictate can hear you.", granted: status.mic == .authorized) { Pane.open(Pane.microphone) }
                }
                row("accessibility", "Accessibility", "So Dictate can paste into the app you're using.",
                    granted: status.accessibility, action: Pane.openAccessibility)
                row("keyboard", "Input Monitoring", "So Dictate can hear its shortcut. macOS asks to quit and reopen Dictate after you allow it.",
                    granted: status.inputMonitoring, restart: stuckFor >= 5, action: Pane.openInputMonitoring)
                row("globe", "fn Key", "For an fn shortcut, set Keyboard → Press 🌐 key to: Do Nothing.",
                    granted: status.fnDoesNothing == true, onText: "Do Nothing",
                    offText: status.fnDoesNothing == nil ? "Can't read" : "Not set") { Pane.open(Pane.keyboard) }
            }
        }
        .task {
            while !Task.isCancelled {
                let s = OnboardingView.read(app)
                if s != status { status = s }
                stuckFor = s.needsRestart ? stuckFor + 1 : 0
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private func row(_ symbol: String, _ title: String, _ detail: String, granted: Bool, onText: String = "Granted",
                     offText: String = "Not allowed", button: String = "Open System Settings", restart: Bool = false,
                     action: @escaping () -> Void) -> some View {
        CardRow(symbol: symbol, title: title, detail: detail) {
            StatusDot(on: granted, onText: onText, offText: offText)
            if restart { Button("Restart Dictate") { app.relaunch() } }
            Button(button, action: action)
        }
    }
}
