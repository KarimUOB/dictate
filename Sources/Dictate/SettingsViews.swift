import SwiftUI
import DictateCore

// MARK: - Vocabulary views (dictionary, snippets, add word). The first two are cards on Settings' Vocabulary page.

/// The add row, then every word as an editable row.
struct DictionaryView: View {
    @ObservedObject var dict = WordDictionary.shared
    @State private var newTerm = ""
    @State private var newAliases = ""
    @ObservedObject var store = Store.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            CardSection("Learning") {
                ToggleRow(symbol: "wand.and.stars", title: "Suggest words from my corrections",
                          detail: "Fix a word right after a dictation is pasted and Dictate offers to add it. It reads the text around your cursor to see the change; nothing is stored or sent.",
                          isOn: $store.settings.learnCorrections)
            }
            CardSection("Add a Word") {
                HStack {
                    TextField("Word or name", text: $newTerm).frame(width: 170)
                    TextField("Aliases (optional, comma-separated)", text: $newAliases)
                    Button("Add") { add() }.keyboardShortcut(.defaultAction)
                        .disabled(newTerm.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            CardSection("Words", footer: "\(dict.entries.count)/100 words · Saved automatically") {
                if dict.entries.isEmpty {
                    Text("No words yet.").foregroundStyle(.secondary)
                } else {
                    HStack {
                        Text("Word").frame(width: 170, alignment: .leading)
                        Text("Aliases (heard as)")
                    }
                    .font(.caption).foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(dict.entries) { e in
                            if e.id != dict.entries.first?.id { Divider() }
                            WordRow(entry: e)
                        }
                    }
                }
            }
        }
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

/// The add row, then every snippet as an editable row.
struct SnippetsView: View {
    @ObservedObject var store = Snippets.shared
    @State private var trigger = ""
    @State private var text = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            CardSection("Add a Snippet") {
                HStack(alignment: .top) {
                    TextField("Trigger phrase, e.g. my calendly link", text: $trigger).frame(width: 220)
                    TextField("Text to insert", text: $text, axis: .vertical).lineLimit(1...4)
                    Button("Add") { add() }.keyboardShortcut(.defaultAction)
                        .disabled(trigger.trimmingCharacters(in: .whitespaces).isEmpty || text.isEmpty)
                }
                Text("Use {date}, {time} or {clipboard} in the text and Dictate fills them in.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            CardSection("Snippets", footer: "\(store.items.count) snippets · Saved automatically") {
                if store.items.isEmpty {
                    Text("No snippets yet.").foregroundStyle(.secondary)
                } else {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(store.items) { sn in
                            if sn.id != store.items.first?.id { Divider() }
                            SnippetRow(snippet: sn)
                        }
                    }
                }
            }
        }
    }

    private func add() {
        let t = trigger.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty, !text.isEmpty else { return }
        if let i = store.items.firstIndex(where: { $0.trigger.lowercased() == t.lowercased() }) { store.items[i].text = text }
        else { store.items.insert(Snippet(trigger: t, text: text), at: 0) }
        trigger = ""; text = ""
    }
}

// The rows edit a copy. The list changes when Return is pressed or the row (or its page) is left, by id, and
// only if something changed: nothing is written per keystroke (each write saves the file, and a moment later
// restarts the cleanup CLI, and for words the dictionary boosting), and a row that is gone writes nothing.

/// One word: its spelling and the aliases (comma-separated, as typed until it is committed).
private struct WordRow: View {
    let entry: DictEntry
    @State private var term: String
    @State private var aliases: String
    @FocusState private var editing: Bool

    init(entry: DictEntry) {
        self.entry = entry
        _term = State(initialValue: entry.term)
        _aliases = State(initialValue: entry.aliases.joined(separator: ", "))
    }

    var body: some View {
        HStack {
            TextField("Word", text: $term).frame(width: 170).focused($editing)
            TextField("Aliases", text: $aliases).focused($editing)
            Button("Delete \(entry.term)", systemImage: "trash", role: .destructive) {
                WordDictionary.shared.entries.removeAll { $0.id == entry.id }
            }
            .labelStyle(.iconOnly).buttonStyle(.borderless).help("Delete")
        }
        .onSubmit(commit)
        .onChange(of: editing) { if !editing { commit() } }
        .onDisappear(perform: commit)
        .onChange(of: entry) { // changed elsewhere (the panel, Add Word): show it, unless being typed over
            if !editing { term = entry.term; aliases = entry.aliases.joined(separator: ", ") }
        }
    }

    private func commit() {
        let d = WordDictionary.shared
        guard let i = d.entries.firstIndex(where: { $0.id == entry.id }) else { return }
        var e = d.entries[i]
        e.term = term
        e.aliases = aliases.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if e != d.entries[i] { d.entries[i] = e }
    }
}

/// One snippet: its trigger phrase and text.
private struct SnippetRow: View {
    let snippet: Snippet
    @State private var trigger: String
    @State private var text: String
    @FocusState private var editing: Bool

    init(snippet: Snippet) {
        self.snippet = snippet
        _trigger = State(initialValue: snippet.trigger)
        _text = State(initialValue: snippet.text)
    }

    var body: some View {
        HStack(alignment: .top) {
            TextField("Trigger", text: $trigger).frame(width: 220).focused($editing)
            TextField("Text", text: $text, axis: .vertical).lineLimit(1...6).focused($editing)
            Button("Delete \(snippet.trigger)", systemImage: "trash", role: .destructive) {
                Snippets.shared.items.removeAll { $0.id == snippet.id }
            }
            .labelStyle(.iconOnly).buttonStyle(.borderless).help("Delete")
        }
        .onSubmit(commit)
        .onChange(of: editing) { if !editing { commit() } }
        .onDisappear(perform: commit)
        .onChange(of: snippet) { if !editing { trigger = snippet.trigger; text = snippet.text } }
    }

    private func commit() {
        let s = Snippets.shared
        guard let i = s.items.firstIndex(where: { $0.id == snippet.id }) else { return }
        var sn = s.items[i]
        sn.trigger = trigger
        sn.text = text
        if sn != s.items[i] { s.items[i] = sn }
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
