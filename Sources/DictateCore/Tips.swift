// MARK: - Tips: the short "did you know" lines shown around the app, and the fixes for common problems.

/// One tip. `title` is unique: it is the tip's identity.
public struct Tip: Equatable, Sendable, Identifiable {
    /// Where a tip belongs. Every topic but `basics` is a Settings page of the same name.
    public enum Topic: String, CaseIterable, Sendable {
        case basics, shortcuts, general, permissions, transcription, cleanup, vocabulary, apps, history
    }

    public let symbol: String // an SF Symbol
    public let title: String
    public let text: String
    public let topic: Topic
    public var id: String { title }

    init(_ topic: Topic, _ symbol: String, _ title: String, _ text: String) {
        self.topic = topic; self.symbol = symbol; self.title = title; self.text = text
    }
}

public enum Tips {
    /// Every tip, in the order the Tips page lists them. Each states only what the app does today:
    /// change a feature, change its tip.
    public static let all: [Tip] = [
        Tip(.basics, "hand.tap", "Tap or hold",
            "Tap the shortcut to start and again to finish, or hold it while you speak."),
        Tip(.basics, "doc.on.doc", "Copy it again",
            "Double-click the menu-bar icon to copy your latest dictation."),
        Tip(.basics, "xmark.circle", "Changed your mind?",
            "Press Esc, or hover over the pill and click ✕. The dictation is thrown away and nothing is pasted."),
        Tip(.basics, "clipboard", "Your clipboard is safe",
            "After pasting, Dictate puts back whatever you had copied before."),
        Tip(.basics, "space", "Spaces take care of themselves",
            "Dictate right after text that is already there and Dictate adds the space in between."),
        Tip(.basics, "textformat.abc", "Carry on mid-sentence",
            "Dictate into the middle of a sentence and the first word drops its capital letter."),
        Tip(.basics, "character.cursor.ibeam", "Missed the text box?",
            "The text is pasted where your cursor is. If it went nowhere, it is still in History."),
        Tip(.basics, "command", "Two keys in the panel",
            "With the menu-bar panel open, ⌘, opens Settings and Esc closes it."),

        Tip(.shortcuts, "computermouse", "Use a mouse button",
            "A shortcut can be any key combination or a mouse side button. Click a shortcut to record a new one."),
        Tip(.shortcuts, "pencil.and.outline", "Edit by voice",
            "Add an Edit selection shortcut, select some text and say what to do: \"make this shorter\", \"turn it into bullet points\"."),
        Tip(.shortcuts, "globe", "Speak one language, paste another",
            "Add a Translate shortcut, then pick the language in AI Cleanup → Translate to."),
        Tip(.shortcuts, "arrow.uturn.down", "Paste it again, anywhere",
            "Add a Paste last shortcut to paste your latest dictation once more."),
        Tip(.shortcuts, "arrow.uturn.backward.circle", "Take it back",
            "Add an Undo last dictation shortcut to remove what was just pasted."),
        Tip(.shortcuts, "paperplane", "Send with a mouse button",
            "Give Press Enter a mouse button: dictate with one button, send with the other."),
        Tip(.shortcuts, "timer", "One for short, one for long",
            "Set one shortcut to Hold for quick phrases and another to Tap for long dictations."),
        Tip(.shortcuts, "lock", "Lock a long one",
            "Holding the shortcut and it's turning into a long one? Press Space to keep recording hands-free, then press the shortcut to finish."),

        Tip(.general, "square.stack.3d.up", "Don't wait for the last one",
            "Set Tap while processing to Start a new recording and you can dictate again at once. Dictations paste in the order you spoke them."),
        Tip(.general, "capsule", "Put the pill where you look",
            "Drag the pill to any edge or corner of the screen; it stays there."),
        Tip(.general, "moon.zzz", "Forgot to stop?",
            "Dictate stops listening after a few minutes of silence and keeps what you said in History. Pick how long in General."),
        Tip(.general, "speaker.slash", "Music playing?",
            "Turn on Mute audio while recording so the microphone doesn't pick it up."),
        Tip(.general, "paperplane.circle", "Say it to send it",
            "Turn on Say \"send it\" to send in General, then end a dictation with \"send it\" after a pause and Dictate presses Enter."),
        Tip(.general, "arrow.uturn.backward.circle", "Scratch that",
            "Turn on Say \"scratch that\" in General, then start a dictation with \"scratch that\" and it replaces the text before the cursor."),
        Tip(.general, "doc.on.clipboard", "Never lose a dictation",
            "Turn on Keep each dictation on the clipboard, and ⌘V pastes it if it missed the text box."),

        Tip(.permissions, "globe", "Dictating with fn?",
            "Set System Settings → Keyboard → Press 🌐 key to: Do Nothing, so macOS doesn't open its own dictation or the emoji picker."),
        Tip(.permissions, "arrow.clockwise", "Allowed it, but the shortcut is still dead?",
            "macOS applies Input Monitoring only after Dictate restarts. Quit Dictate and open it again."),

        Tip(.transcription, "text.bubble", "Watch your words appear",
            "With a Parakeet model, the pill shows your words while you are still speaking."),
        Tip(.transcription, "character.bubble", "Two languages?",
            "Add Arabic here, then give Dictate in Arabic its own shortcut in Shortcuts."),
        Tip(.transcription, "character.book.closed", "Names it keeps missing",
            "Dictionary boosting makes the speech model listen for your dictionary words. It downloads about 100 MB once."),

        Tip(.cleanup, "arrow.uturn.backward", "Correct yourself out loud",
            "Say \"no wait\" or \"sorry, I mean…\" and only your final version is kept."),
        Tip(.cleanup, "return", "Say your punctuation",
            "\"New line\", \"new paragraph\", \"comma\" and \"full stop\" become the real thing."),
        Tip(.cleanup, "list.number", "Lists write themselves",
            "List things out loud (\"first… second… third…\") and cleanup writes them as a list."),
        Tip(.cleanup, "forward.end", "In a hurry?",
            "While the pill says Cleaning up, click it to paste the plain transcript straight away."),
        Tip(.cleanup, "bolt", "Short ones are instant",
            "With Skip short dictations on, six words or fewer are pasted without waiting for the AI."),
        Tip(.cleanup, "app.badge", "Names on screen, spelled right",
            "Use app context lets cleanup see the text near your cursor, so names already there come out right. Password fields are never read."),
        Tip(.cleanup, "scroll", "Run your own script",
            "Script Hook passes every dictation through a script of yours before it is pasted."),

        Tip(.vocabulary, "plus.circle", "Add a word from History",
            "Right-click a dictation in the menu-bar panel's History and choose Add Word to Dictionary."),
        Tip(.vocabulary, "curlybraces", "Snippets that fill themselves in",
            "Put {date}, {time} or {clipboard} in a snippet's text."),
        Tip(.vocabulary, "wand.and.stars", "It learns from your fixes",
            "Fix a misheard name right after it is pasted and Dictate offers to add it to the dictionary."),
        Tip(.vocabulary, "text.badge.plus", "Snippets work mid-sentence",
            "Say a trigger on its own and its text is pasted instantly. Say it inside a sentence and it is filled in there."),

        Tip(.apps, "paperplane", "Send without the keyboard",
            "In Apps, turn on Auto-send for a chat app and Dictate presses Enter after pasting."),
        Tip(.apps, "textformat", "A style for each app",
            "Email lays out a ready-to-send email. Code leaves commands exactly as spoken. Casual drops the full stop on a one-line message."),
        Tip(.apps, "character.bubble", "A language for each app",
            "With Arabic added, Settings → Apps can make an app always dictate in Arabic or always in English."),
        Tip(.apps, "safari", "Auto-send on one website",
            "Add a web address and Enter is pressed only while the browser tab is on it."),

        Tip(.history, "arrow.triangle.2.circlepath", "Cleanup got it wrong?",
            "In History, open a dictation's menu and choose Re-clean to run cleanup again."),
        Tip(.history, "text.quote", "What you actually said",
            "In History, Copy Raw gives the transcript as spoken, before cleanup changed it."),
        Tip(.history, "eye.slash", "Rather not keep a history?",
            "Turn off Save my dictations in History and it lasts only until Dictate quits."),
    ]

    /// Common problems (the title) and their fix (the text). The topic is the Settings page that fixes it.
    public static let help: [Tip] = [
        Tip(.permissions, "keyboard", "The shortcut does nothing",
            "Allow Accessibility and Input Monitoring, then quit Dictate and open it again."),
        Tip(.permissions, "globe", "macOS dictation or the emoji picker opens instead",
            "Set System Settings → Keyboard → Press 🌐 key to: Do Nothing."),
        Tip(.general, "doc.on.clipboard", "Nothing was pasted",
            "Click into a text box before you speak. Your text is in History either way. If one app keeps ignoring paste, turn on Type the text when an app ignores paste."),
        Tip(.general, "mic.slash", "The dictation comes out empty",
            "Check which microphone is chosen, and that Dictate is allowed to use it in Permissions."),
        Tip(.vocabulary, "character.book.closed", "A word keeps coming out wrong",
            "Add it to the dictionary, with the wrong versions as aliases."),
        Tip(.cleanup, "sparkles", "Cleanup is slow or fails",
            "The pill says why. Press Test, and pick a small, fast model with low effort."),
    ]

    /// The tips for one topic, in order.
    public static func about(_ topic: Tip.Topic) -> [Tip] { all.filter { $0.topic == topic } }
}
