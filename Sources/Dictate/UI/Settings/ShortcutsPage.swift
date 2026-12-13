import DictateCore
import SwiftUI

struct ShortcutsPage: View {
    @ObservedObject var store = Store.shared
    @State private var newTrigger: Trigger?
    @State private var newAction = Action.dictate
    @State private var newMode = PressMode.both

    private var shortcuts: [ShortcutBinding] { store.settings.shortcuts }

    var body: some View {
        Form {
            if !shortcuts.contains(where: { $0.action == .dictate }) {
                Section {
                    Label("No shortcut starts a dictation. Add one below.", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
            }
            Section {
                if shortcuts.isEmpty { Text("No shortcuts").foregroundStyle(.secondary) }
                ForEach(shortcuts, id: \.trigger) { b in
                    HStack {
                        ShortcutRecorder(trigger: Binding(get: { b.trigger }, set: { if let t = $0 { setTrigger(t, of: b) } }))
                        Spacer()
                        Picker("Action", selection: Binding(get: { b.action }, set: { a in update(b) { $0.action = a } })) {
                            ForEach(actions(keeping: b.action), id: \.self) { Text($0.title).tag($0) }
                        }
                        .labelsHidden().frame(width: 160)
                        Picker("Press", selection: Binding(get: { b.mode }, set: { m in update(b) { $0.mode = m } })) {
                            ForEach(PressMode.allCases, id: \.self) { Text($0.title).tag($0) }
                        }
                        .labelsHidden().frame(width: 120)
                        Button { store.settings.shortcuts.removeAll { $0 == b } } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.borderless).help("Remove")
                    }
                }
            } header: {
                Text("Shortcuts")
            } footer: {
                Note("Click a shortcut to record another. Tap: press once to start, again to stop. Hold: record while held. Tap or hold: either.")
            }
            Section("New Shortcut") {
                LabeledContent("Shortcut") { ShortcutRecorder(trigger: $newTrigger) }
                Picker("Action", selection: $newAction) { ForEach(actions(keeping: newAction), id: \.self) { Text($0.title).tag($0) } }
                Picker("Press", selection: $newMode) { ForEach(PressMode.allCases, id: \.self) { Text($0.title).tag($0) } }
                HStack {
                    Spacer()
                    Button("Add Shortcut") {
                        guard let t = newTrigger else { return }
                        // One action per trigger: the new shortcut replaces the trigger's old one.
                        store.settings.shortcuts = shortcuts.filter { $0.trigger != t } + [.init(trigger: t, action: newAction, mode: newMode)]
                        newTrigger = nil
                    }
                    .disabled(newTrigger == nil)
                }
            }
        }
        .formStyle(.grouped)
    }

    /// "Dictate in Arabic" is offered once Arabic is added, and stays listed where it is already chosen.
    private func actions(keeping current: Action) -> [Action] {
        Action.allCases.filter { $0 != .dictateArabic || store.settings.arabicEnabled || $0 == current }
    }

    private func update(_ b: ShortcutBinding, _ change: (inout ShortcutBinding) -> Void) {
        guard let i = shortcuts.firstIndex(of: b) else { return }
        change(&store.settings.shortcuts[i])
    }

    /// Gives `b` the trigger `t`; another shortcut on `t` is removed (one action per trigger).
    private func setTrigger(_ t: Trigger, of b: ShortcutBinding) {
        var list = shortcuts.filter { $0.trigger != t || $0 == b }
        if let i = list.firstIndex(of: b) { list[i].trigger = t }
        store.settings.shortcuts = list
    }
}

extension Action {
    var title: String {
        switch self {
        case .dictate: return "Dictate"
        case .dictateArabic: return "Dictate in Arabic"
        case .edit: return "Edit selection"
        case .translate: return "Translate"
        case .pasteLast: return "Paste last"
        }
    }
}

extension PressMode {
    var title: String {
        switch self {
        case .tap: return "Tap"
        case .hold: return "Hold"
        case .both: return "Tap or hold"
        }
    }
}
