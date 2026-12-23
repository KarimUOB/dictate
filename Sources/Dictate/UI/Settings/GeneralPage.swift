import AVFoundation
import DictateCore
import ServiceManagement
import SwiftUI

struct GeneralPage: View {
    @ObservedObject var store = Store.shared
    @State private var mics: [AVCaptureDevice] = []
    @State private var login = SMAppService.mainApp.status
    @State private var loginError: String?

    var body: some View {
        CardPage {
            CardSection("Feedback") {
                ToggleRow(symbol: "speaker.wave.2", title: "Play sounds", isOn: $store.settings.sounds)
                CardRow(symbol: "capsule", title: "Pill position", detail: "Automatic sits just under the notch on screens that have one. You can also drag the pill to move it.") {
                    Picker("Pill position", selection: $store.settings.pillPosition) {
                        Text("Automatic").tag(PillPosition.auto)
                        Text("Top").tag(PillPosition.top)
                        Text("Top left").tag(PillPosition.topLeft)
                        Text("Top right").tag(PillPosition.topRight)
                        Text("Left").tag(PillPosition.left)
                        Text("Right").tag(PillPosition.right)
                        Text("Bottom").tag(PillPosition.bottom)
                        Text("Bottom left").tag(PillPosition.bottomLeft)
                        Text("Bottom right").tag(PillPosition.bottomRight)
                    }
                    .labelsHidden().fixedSize()
                }
            }
            CardSection("Recording") {
                CardRow(symbol: "mic", title: "Microphone", detail: "When the chosen microphone isn't connected, the system default is used.") {
                    Picker("Microphone", selection: $store.settings.micDeviceUID) {
                        Text("System default").tag(String?.none)
                        ForEach(mics, id: \.uniqueID) { Text($0.localizedName).tag(Optional($0.uniqueID)) }
                        if let uid = store.settings.micDeviceUID, !mics.contains(where: { $0.uniqueID == uid }) {
                            Text("Chosen microphone (not connected)").tag(Optional(uid))
                        }
                    }
                    .labelsHidden().fixedSize()
                }
                ToggleRow(symbol: "speaker.slash", title: "Mute audio while recording", isOn: $store.settings.muteWhileRecording)
                CardRow(symbol: "moon.zzz", title: "Stop listening after silence",
                        detail: "A recording nobody is speaking into stops by itself. What was said is kept in History.") {
                    Picker("Stop listening after silence", selection: $store.settings.stopAfterSilenceMinutes) {
                        Text("1 minute").tag(1)
                        Text("3 minutes").tag(3)
                        Text("5 minutes").tag(5)
                        Text("10 minutes").tag(10)
                        Text("Never").tag(0)
                    }
                    .labelsHidden().fixedSize()
                }
                ToggleRow(symbol: "waveform.badge.plus", title: "Boost quiet speech", isOn: $store.settings.boostQuietSpeech)
                ToggleRow(symbol: "paperplane.circle", title: "Say “send it” to send",
                          detail: "End a dictation with “send it” or “press enter”, after a pause, and Dictate presses Enter after pasting.",
                          isOn: $store.settings.sendBySaying)
                ToggleRow(symbol: "arrow.uturn.backward.circle", title: "Say “scratch that” to start over",
                          detail: "Start a dictation with “scratch that” or “delete everything” to replace all the text before the cursor, or “delete previous” to replace only the last dictation.",
                          isOn: $store.settings.scratchBySaying)
                CardRow(symbol: "hand.tap", title: "Tap while processing") {
                    Picker("Tap while processing", selection: $store.settings.tapWhileProcessing) {
                        Text("Skip cleanup and paste raw").tag(TapWhileProcessing.skipCleanup)
                        Text("Start a new recording").tag(TapWhileProcessing.newRecording)
                    }
                    .labelsHidden().fixedSize()
                }
            }
            CardSection("Pasting") {
                ToggleRow(symbol: "keyboard", title: "Type the text when an app ignores paste", isOn: $store.settings.typingFallback)
                ToggleRow(symbol: "doc.on.clipboard", title: "Keep each dictation on the clipboard",
                          detail: "If the text misses the text box, press ⌘V to paste it. Replaces what you had copied.",
                          isOn: $store.settings.keepOnClipboard)
            }
            CardSection("System") {
                CardRow(symbol: "power", title: "Open Dictate at login",
                        detail: login == .requiresApproval ? "Allow Dictate in System Settings → General → Login Items." : nil) {
                    if login == .requiresApproval { Button("Open Login Items") { SMAppService.openSystemSettingsLoginItems() } }
                    Toggle("Open Dictate at login", isOn: Binding(get: { login != .notRegistered && login != .notFound }, set: setLogin))
                        .labelsHidden()
                }
                if let loginError { Text(loginError).font(.callout).foregroundStyle(.red) }
            }
        }
        .onAppear {
            mics = AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone, .external], mediaType: .audio, position: .unspecified).devices
            syncLogin()
        }
    }

    private func setLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            loginError = nil
        } catch {
            loginError = on ? "Couldn't add Dictate to the login items." : "Couldn't remove Dictate from the login items."
            log("launch at login: \(errorKind(error))")
        }
        syncLogin()
    }

    /// Shows the real status, and keeps the setting in step with it.
    private func syncLogin() {
        login = SMAppService.mainApp.status
        let on = login == .enabled
        if store.settings.launchAtLogin != on { store.settings.launchAtLogin = on }
    }
}
