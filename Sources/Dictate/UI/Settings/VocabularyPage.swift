import SwiftUI

/// The dictionary and the snippets, stacked. Their own views, not a Form: each is an editable list.
struct VocabularyPage: View {
    var body: some View {
        VStack(spacing: 0) {
            DictionaryView()
            Divider()
            SnippetsView()
        }
    }
}
