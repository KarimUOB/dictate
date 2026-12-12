import DictateCore
import Testing

@Suite struct ClipboardTests {
    @Test func noRestoreWhenSomeoneElseWrote() {
        #expect(ClipboardPolicy.shouldRestore(changeCountAfterOurWrite: 5, current: 6) == false)
    }

    @Test func restoreWhenUntouched() {
        #expect(ClipboardPolicy.shouldRestore(changeCountAfterOurWrite: 5, current: 5) == true)
    }
}
