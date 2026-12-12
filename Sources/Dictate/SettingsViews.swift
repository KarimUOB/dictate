import SwiftUI
import DictateCore

// MARK: - Settings views (dictionary, snippets, add word)

struct DictionaryView: View {
    @ObservedObject var dict = WordDictionary.shared
    @State private var newTerm = ""
    @State private var newAliases = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Dictionary").font(.title2).bold()
            Text("Words Dictate should spell your way. Add aliases for what it keeps mishearing, e.g. term \"Kubernetes\" with aliases \"cooper netties\".")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                TextField("Word or name", text: $newTerm).frame(width: 170)
                TextField("Aliases (optional, comma-separated)", text: $newAliases)
                Button("Add") { add() }.keyboardShortcut(.defaultAction)
                    .disabled(newTerm.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            Divider()
            if dict.entries.isEmpty {
                Text("No words yet.").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack {
                    Text("Word").font(.caption).foregroundStyle(.secondary).frame(width: 170, alignment: .leading)
                    Text("Aliases (heard as)").font(.caption).foregroundStyle(.secondary)
                }
                List {
                    ForEach($dict.entries) { $e in
                        HStack {
                            TextField("Word", text: $e.term).frame(width: 170)
                            TextField("Aliases", text: Binding(
                                get: { e.aliases.joined(separator: ", ") },
                                set: { e.aliases = $0.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }))
                            Button(role: .destructive) { dict.entries.removeAll { $0.id == e.id } } label: { Image(systemName: "trash") }
                                .buttonStyle(.borderless)
                        }
                    }
                }
            }
            Text("\(dict.entries.count)/100 words · Saved automatically").font(.caption).foregroundStyle(.secondary)
        }
        .padding(18)
        .frame(minWidth: 560, minHeight: 420)
    }

    private func add() {
        let t = newTerm.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return }
        let al = newAliases.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if let i = dict.entries.firstIndex(where: { $0.term.lowercased() == t.lowercased() }) {
            dict.entries[i].aliases = Array(Set(dict.entries[i].aliases + al))
        } else {
            dict.entries.insert(DictEntry(term: t, aliases: al), at: 0)
        }
        newTerm = ""; newAliases = ""
    }
}

struct SnippetsView: View {
    @ObservedObject var store = Snippets.shared
    @State private var trigger = ""
    @State private var text = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Say the trigger phrase and Dictate types the saved text. Say it on its own to paste just the text instantly, or inside a sentence (\"here's my calendly link\").")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .top) {
                TextField("Trigger phrase, e.g. my calendly link", text: $trigger).frame(width: 220)
                TextField("Text to insert", text: $text, axis: .vertical).lineLimit(1...4)
                Button("Add") { add() }.keyboardShortcut(.defaultAction)
                    .disabled(trigger.trimmingCharacters(in: .whitespaces).isEmpty || text.isEmpty)
            }
            Divider()
            if store.items.isEmpty {
                Text("No snippets yet.").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach($store.items) { $sn in
                        HStack(alignment: .top) {
                            TextField("Trigger", text: $sn.trigger).frame(width: 220)
                            TextField("Text", text: $sn.text, axis: .vertical).lineLimit(1...6)
                            Button(role: .destructive) { store.items.removeAll { $0.id == sn.id } } label: { Image(systemName: "trash") }
                                .buttonStyle(.borderless)
                        }
                    }
                }
            }
            Text("\(store.items.count) snippets · Saved automatically").font(.caption).foregroundStyle(.secondary)
        }
        .padding(18)
    }

    private func add() {
        let t = trigger.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty, !text.isEmpty else { return }
        if let i = store.items.firstIndex(where: { $0.trigger.lowercased() == t.lowercased() }) { store.items[i].text = text }
        else { store.items.insert(Snippet(trigger: t, text: text), at: 0) }
        trigger = ""; text = ""
    }
}

struct AddWordView: View {
    let transcript: String
    var onDone: () -> Void
    @State private var word = ""
    @State private var heardAs = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Add a word from this transcript").font(.headline)
            ScrollView {
                Text(transcript).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: 90)
            .padding(8).background(Color.secondary.opacity(0.1)).clipShape(RoundedRectangle(cornerRadius: 6))
            Text("Copy the misheard bit from above into \"Heard as\" and type the correct spelling.")
                .font(.caption).foregroundStyle(.secondary)
            TextField("Correct word, e.g. Kubernetes", text: $word)
            TextField("Heard as (optional, comma-separated), e.g. cooper netties", text: $heardAs)
            HStack {
                Spacer()
                Button("Cancel") { onDone() }.keyboardShortcut(.cancelAction)
                Button("Add to dictionary") { add() }.keyboardShortcut(.defaultAction)
                    .disabled(word.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(16)
        .frame(width: 460)
    }

    private func add() {
        let t = word.trimmingCharacters(in: .whitespaces)
        let al = heardAs.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let d = WordDictionary.shared
        if let i = d.entries.firstIndex(where: { $0.term.lowercased() == t.lowercased() }) {
            d.entries[i].aliases = Array(Set(d.entries[i].aliases + al))
        } else {
            d.entries.insert(DictEntry(term: t, aliases: al), at: 0)
        }
        onDone()
    }
}

struct SettingsView: View {
    var body: some View {
        TabView {
            DictionaryView().tabItem { Text("Dictionary") }
            SnippetsView().tabItem { Text("Snippets") }
        }
        .padding(8)
        .frame(minWidth: 640, minHeight: 460)
    }
}
