import SwiftUI

/// The dictionary or the snippets, picked at the top; both edit in place and save as they change.
struct VocabularyPage: View {
    @ObservedObject var nav: SettingsNavigation
    @State private var snippets = false

    var body: some View {
        CardPage {
            Card {
                Picker("Show", selection: $snippets) {
                    Text("Dictionary").tag(false)
                    Text("Snippets").tag(true)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                Divider()
                Note(snippets
                     ? "Say the trigger phrase and Dictate types the saved text. Say it on its own to paste just the text instantly, or inside a sentence (\"here's my calendly link\")."
                     : "Words Dictate should spell your way. Add aliases for what it keeps mishearing, e.g. term \"Kubernetes\" with aliases \"cooper netties\".")
            }
            if snippets { SnippetsView() } else { DictionaryView() }
        }
        .onAppear(perform: openAsAsked)
        .onChange(of: nav.vocabularySnippets) { openAsAsked() } // the page was already showing
    }

    private func openAsAsked() {
        guard nav.vocabularySnippets else { return }
        snippets = true
        nav.vocabularySnippets = false
    }
}
