import DictateCore
import Testing

@Suite struct TypingFallbackTests {
    private func field(_ value: String, _ selection: Range<Int>?) -> FieldSnapshot {
        FieldSnapshot(value: value, selection: selection)
    }

    @Test func sameTextOverSelectionCountsAsPasted() {
        // "hello" selected, "hello" pasted: the text is the same, the caret moves to the end.
        #expect(TypingFallback.pasteSeen(before: field("hello", 0..<5), after: field("hello", 5..<5)))
    }

    @Test func textChangeCountsAsPasted() {
        #expect(TypingFallback.pasteSeen(before: field("", 0..<0), after: field("hi", 2..<2)))
    }

    @Test func nothingMovedIsNotSeen() {
        #expect(!TypingFallback.pasteSeen(before: field("hello", 5..<5), after: field("hello", 5..<5)))
    }

    @Test func withoutSelectionComparesTextOnly() {
        #expect(!TypingFallback.pasteSeen(before: field("hello", nil), after: field("hello", nil)))
        #expect(TypingFallback.pasteSeen(before: field("hello", nil), after: field("hello hi", nil)))
    }

    @Test func unreadableAfterCountsAsPasted() {
        #expect(TypingFallback.pasteSeen(before: field("hello", 5..<5), after: nil))
    }

    @Test func neverWithEnter() {
        // A duplicate followed by auto-send would be a sent message.
        #expect(!TypingFallback.applies(enabled: true, enter: true, bundleID: "com.apple.Notes"))
    }

    @Test func neverInKnownTerminals() {
        for id in ["com.apple.Terminal", "com.googlecode.iterm2", "dev.warp.Warp-Stable", "com.mitchellh.ghostty"] {
            #expect(!TypingFallback.applies(enabled: true, enter: false, bundleID: id))
        }
    }

    @Test func offWhenDisabled() {
        #expect(!TypingFallback.applies(enabled: false, enter: false, bundleID: "com.apple.Notes"))
    }

    @Test func appliesOtherwise() {
        #expect(TypingFallback.applies(enabled: true, enter: false, bundleID: "com.apple.Notes"))
    }
}
