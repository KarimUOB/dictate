/// After a paste, the clipboard the user had goes back, unless something wrote to it after us
/// (the user copied something new): that newer copy wins.
public enum ClipboardPolicy {
    /// `changeCountAfterOurWrite`: the pasteboard's change count right after we wrote the dictation.
    public static func shouldRestore(changeCountAfterOurWrite: Int, current: Int) -> Bool {
        current == changeCountAfterOurWrite
    }
}
