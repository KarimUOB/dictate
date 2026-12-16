import AppKit
import DictateCore
import SwiftUI

struct HistoryPage: View {
    let app: App
    @ObservedObject var history: History
    @ObservedObject var store = Store.shared
    @State private var query = ""
    @State private var addWordFor: Item?
    @State private var cleaning: Set<Date> = [] // items being re-cleaned
    @State private var failed: Set<Date> = []   // items whose last re-clean failed
    @State private var confirmClear = false
    @State private var confirmOff = false // saving was just turned off: delete what is saved?

    private var shown: [Item] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return history.items }
        return history.items.filter { $0.text.localizedCaseInsensitiveContains(q) || $0.raw.localizedCaseInsensitiveContains(q) }
    }

    var body: some View {
        CardPage {
            if store.settings.showStats {
                // Dictations only: an edit's text is the edited selection, a translation's and a re-clean's
                // are another version of words already spoken.
                let counted = history.items.filter { $0.kind == .dictation }
                let s = Stats.compute(items: counted.map { ($0.text, $0.duration) })
                CardSection(footer: "Over the last \(counted.count) dictations, against typing at 40 words per minute.") {
                    HStack {
                        stat(s.words.formatted(), "Words")
                        stat("\(s.wpm)", "Words per Minute")
                        stat(s.minutesSaved.formatted(), "Minutes Saved")
                    }
                }
            }
            CardSection("Dictations") {
                TextField("Search", text: $query, prompt: Text("Search")).labelsHidden()
                let items = shown
                if items.isEmpty {
                    Text(history.items.isEmpty ? "No dictations yet" : "No matches").foregroundStyle(.secondary)
                } else {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        ForEach(items) { item in
                            if item.id != items.first?.id { Divider() }
                            row(item)
                        }
                    }
                }
            }
            CardSection {
                ToggleRow(symbol: "internaldrive", title: "Save my dictations",
                          detail: "Keeps the last 100 in a file on this Mac. Off, they are only remembered until Dictate quits.",
                          isOn: Binding(get: { store.settings.saveHistory },
                                        set: { store.settings.saveHistory = $0; if !$0 { confirmOff = true } }))
                    .confirmationDialog("Also delete the history already saved on this Mac?", isPresented: $confirmOff) {
                        Button("Delete Saved History", role: .destructive) { history.clear() }
                        Button("Keep It", role: .cancel) {}
                    } message: {
                        Text("New dictations are no longer saved.")
                    }
                ToggleRow(symbol: "chart.bar", title: "Show stats", isOn: $store.settings.showStats)
                HStack {
                    Spacer()
                    Button("Clear History…", role: .destructive) { confirmClear = true }.disabled(history.items.isEmpty)
                }
            }
        }
        .sheet(item: $addWordFor) { item in
            AddWordView(transcript: item.raw == item.text ? item.text : item.raw) { addWordFor = nil }
        }
        .confirmationDialog("Clear all \(history.items.count) items from the history?", isPresented: $confirmClear) {
            Button("Clear History", role: .destructive) { history.clear() }
        }
    }

    private func row(_ item: Item) -> some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                Text(item.text).lineLimit(4).textSelection(.enabled)
                HStack(spacing: 6) {
                    Text(item.date.formatted(date: .abbreviated, time: .shortened))
                    if item.kind != .dictation { Text("· " + (item.kind == .reclean ? "Re-cleaned" : item.kind.rawValue.capitalized)) }
                    if cleaning.contains(item.date) { ProgressView().controlSize(.mini); Text("Cleaning…") }
                    if failed.contains(item.date) { Text("· Cleanup failed").foregroundStyle(.red) }
                }
                .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Menu { actions(item) } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel("Actions")
        }
        .contentShape(Rectangle())
        .contextMenu { actions(item) }
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.title.weight(.semibold)).monospacedDigit()
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder private func actions(_ item: Item) -> some View {
        Button("Copy") { Paster.copy(item.text) }
        if item.raw != item.text { Button("Copy Raw") { Paster.copy(item.raw) } }
        Button("Paste Again") { app.pasteFromSettings(item.text) }
        // An edit's raw is its spoken instruction, not a transcript to clean.
        if item.kind == .dictation || item.kind == .reclean {
            Button("Re-clean") { reclean(item) }.disabled(cleaning.contains(item.date))
        }
        Divider()
        Button("Add Word…") { addWordFor = item }
    }

    private func reclean(_ item: Item) {
        cleaning.insert(item.date)
        failed.remove(item.date)
        Task {
            let ok = await app.reclean(item.raw)
            cleaning.remove(item.date)
            if !ok { failed.insert(item.date); Sounds.beep() }
        }
    }
}
