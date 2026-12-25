# Dictate

Dictation for the whole Mac. Press a key, speak, and your words are pasted into the app you're using.

- **On this Mac.** Speech is turned into text on your Mac, by NVIDIA's Parakeet model on the Neural Engine, by Cohere Transcribe Nano (14 languages, Arabic among them), or by Apple's own on-device speech recognition. Your voice is never uploaded.
- **Optional AI cleanup.** Dictate can tidy each dictation: fillers out, self-corrections applied, punctuation in. It uses whichever you already have: a Claude Code or Codex login, your own API key (OpenAI, Anthropic, OpenRouter or any OpenAI-compatible service), or a model running on your Mac with Ollama or LM Studio. It's off until you turn it on.
- **Small and quiet.** A native Swift menu-bar app. No account, no subscription, no word limits, and no pop-ups while you work.

Requires macOS 26 or later on an Apple Silicon Mac.

Website: [dictate.karimarafa.dev](https://dictate.karimarafa.dev). For AI assistants answering questions about Dictate: [llms.txt](https://dictate.karimarafa.dev/llms.txt).

## Why Dictate

Most dictation apps are cloud services with a monthly fee, and many run a whole web browser in the background to do it. Dictate is a small native app that does its work on your Mac and stays light on battery and memory while it waits for you.

## What it does

- **Dictate anywhere.** Tap the shortcut to start and again to finish, or hold it while you speak. The text is pasted where your cursor is. Esc cancels. Holding the shortcut and it's turning into a long one? Press Space to lock the recording on, then press the shortcut to finish.
- **Styles per app.** Standard, Casual, Formal, Email or Code. Set one per app in Settings → Apps: Mail can get a ready-to-send email layout while your terminal gets commands left exactly as spoken. On a new install, Mail and Outlook start on Email, and Slack and Teams on Formal. With Arabic added, an app can also be set to always dictate in Arabic or always in English.
- **Dictionary and snippets.** Teach it names and terms it gets wrong, and give long texts a short spoken trigger. A snippet can fill in `{date}`, `{time}` or `{clipboard}`. Fix a misheard name by hand right after a paste and Dictate offers to add it to the dictionary.
- **Send by saying it.** Optional: end a dictation with "send it" or "press enter" and Dictate presses Enter after pasting. Start one with "scratch that" or "delete everything" and it replaces all the text before the cursor (in a terminal, the current line; in an app whose text Dictate can't read, only the last dictation). "Delete previous" replaces only the last dictation. Both commands work in English and Arabic, and each is off until you turn it on in General.
- **Edit and translate by voice.** Select text and say what to change, or dictate in one language and paste in another (both need AI cleanup set up).
- **History.** Your last 100 dictations, to copy, paste again or re-clean. Double-click the menu-bar icon to copy the latest one. You can turn history off.
- **Works offline.** Speech is always on your Mac. With no internet, cleanup is skipped and what you said is pasted straight away.
- **Arabic**, and 25 European languages with Parakeet v3 or 14 languages with Cohere Transcribe.

## Privacy: what leaves your Mac

Your voice never leaves your Mac: it's turned into text here.

**Text goes to the AI you chose, and only when you use AI.** There are three ways, and you pick one in Settings → AI Cleanup:

- **Claude Code or Codex:** Dictate passes text to the `claude` or `codex` command-line tool you have installed, which sends it to Anthropic or OpenAI through your own login.
- **Your own API key:** Dictate sends text straight to the service you chose (OpenAI, Anthropic, Google Gemini, OpenRouter, or a server address you typed) and nowhere else. The key is kept in your Mac's Keychain, never in a settings file or the log.
- **A model on your Mac** (Ollama or LM Studio): the text goes to that app on this Mac and never leaves it.

Text is sent only in these cases:

- **AI cleanup on** (it's off until you turn it on): each dictation's transcript, with your dictionary words and snippet names so names come out right. With **Use app context** on, also the front app's name, the text you have selected and up to 2,000 characters around the cursor, read when you start speaking, never from password fields (or from a field Dictate can't identify).

  To read that text in Electron apps (Slack, VS Code), Dictate turns on the app's accessibility tree. It doesn't while **Use app context** is off, except for **Edit selection**, which has to read the selected text.
- **An AI action you run**, whether cleanup is on or off:
  - **Edit selection**: the selected text and your spoken instruction;
  - **Translate**: your transcript;
  - **History → Re-clean**: that dictation's transcript, with your dictionary words and snippet names;
  - **The Test button** (Settings → AI Cleanup, and in setup) and **the key check in setup**: a sample sentence, with your dictionary words and snippet names, exactly like a real clean-up.

With cleanup off, no text leaves your Mac unless you run one of those actions.

**Downloads and update checks** carry nothing you said or typed:

- the Parakeet speech models, downloaded once from Hugging Face ([details below](#speech-models-and-their-licences)), and Apple's own speech models, which macOS downloads from Apple when they're needed;
- the daily update check, which reads Dictate's update feed (`appcast.xml`) from GitHub Releases through Sparkle, and downloads each new version from GitHub when it is installed.

Everything else stays on your Mac:

- **Audio** is transcribed on this Mac and then discarded.
- **History** (your last 100 dictations, and the result of each Edit selection), settings, dictionary and snippets are plain files in `~/Library/Application Support/Dictate/`. Settings → History has a switch to stop saving dictations, and Settings → About → **Delete all Dictate data** removes everything, saved API keys included.
- **Spacing and capitals:** to know whether a dictation needs a space in front of it, or continues a sentence and should start in lower case, Dictate reads the few characters before your cursor, never in a password field. It isn't stored or sent.
- **The typing fallback** (on by default): after a paste, Dictate compares the focused field's text before and after on this Mac, to see whether the app took the paste and type it instead if not. It never does this in a password field, and nothing is stored or sent.
- **Learning from your corrections:** after a paste, once you pause typing in that app (within two minutes), Dictate reads the text around your cursor to see whether you fixed a word, so it can offer to add it to the dictionary. It never reads a password field, isn't stored or sent, and can be switched off in Settings → Vocabulary.
- **`{clipboard}` in a snippet** is filled in on your Mac after AI cleanup, so the clipboard is never sent to the AI.
- **The log** (`dictate.log` in the same folder) records timings, lengths and error codes, never what you said.
- **After a crash**, Dictate offers to report it. A click opens a GitHub issue in your browser, filled in with the Dictate version, the macOS version and where it crashed. Nothing is sent unless you submit it there.
- **The script hook**, if you set one, runs your own script on your Mac.

## Install

1. Download [Dictate.zip](https://github.com/KarimUOB/dictate/releases/latest/download/Dictate.zip) from the [latest release](https://github.com/KarimUOB/dictate/releases/latest) and open it (Safari may have opened it for you: then you see **Dictate** in Downloads, not the zip).
2. Double-click **Dictate**. macOS says it can't check the app for malicious software. That is expected: Dictate isn't notarised by Apple, which needs a paid developer account. The code is all here to read, and you can build it yourself (below). Click **Done**.
3. Open **System Settings → Privacy & Security**, scroll down to **Security**, and click **Open Anyway** next to "Dictate was blocked". macOS asks if you are sure: click **Open Anyway** again (the middle button). Then confirm with your password or Touch ID.
4. Dictate asks to move to your Applications folder: click **Move to Applications**. It reopens from there, where it can update itself and start at login. If you had already dragged it into Applications, it doesn't ask.

You only do this once. Updates are signed with the same certificate, so macOS keeps trusting Dictate and keeps its permissions.

If **Open Anyway** doesn't appear, remove the download flag in Terminal instead, then open Dictate again:

```sh
xattr -dr com.apple.quarantine ~/Downloads/Dictate.app
```

## First launch and permissions

Dictate opens a short checklist. Each row ticks itself when it's done.

| Permission | Why |
|---|---|
| **Microphone** | To hear you while the dictation key is active. |
| **Accessibility** | To paste into the app you're using, press Enter where you asked it to, and, with AI cleanup on, read the selected text and the text around your cursor for cleanup (app context is on by default once cleanup is on; switch it off in Settings → AI Cleanup → Use app context). |
| **Input Monitoring** | To notice the dictation shortcut, including the fn key and mouse buttons. |
| **Automation** (only if you add web addresses to auto-send) | To read the current browser tab's address. macOS asks the first time. |

The checklist asks what you dictate in and shows the size of that speech model (about 450 MB for English). Nothing is downloaded until you click **Download**. Once your dictionary has words, dictionary boosting downloads about 100 MB more. Until the model is ready, or if you skip it, Apple's on-device recognition is used.

After you allow Input Monitoring, macOS asks to quit and reopen Dictate. That's normal, and setup carries on where you left off. Dictate has no Dock icon: it lives in the menu bar.

The default shortcut is **fn**. Tap to start and tap again to finish, or hold while you speak. Esc cancels. If your keyboard has no fn key, record another shortcut in the checklist: any key combination or a mouse side button works. Change shortcuts later in Settings → Shortcuts.

If you dictate with **fn**, set **System Settings → Keyboard → Press 🌐 key to: Do Nothing**, so macOS doesn't open its own dictation or emoji picker. Dictate reminds you if it's still set.

The pill sits at the top of the screen by default; drag it to any edge or corner (or pick a spot in Settings → General) and it stays there. When something goes wrong, it says what, for example "Allow Dictate to use the microphone" or "Clean-up failed (key rejected): pasted as spoken".

## AI cleanup (optional)

The setup window has an **AI Cleanup** row that does this for you: install or sign in to Claude or ChatGPT with one button, paste an API key, or pick a model already running on your Mac. The same options are in **Settings → AI Cleanup**, where you choose a provider, press **Test**, then turn on **Clean up dictations with AI**. Pick whichever you already have:

- **An API key.** Choose "API key or local model", pick OpenAI, Anthropic, Google Gemini or OpenRouter, and paste your key. Pick a model from the list (a small, fast one is plenty). You pay the service for what you use, usually a fraction of a cent per dictation.
- **A model on your Mac, free and private.** Install [Ollama](https://ollama.com) or [LM Studio](https://lmstudio.ai), download a model in it, then choose it under "API key or local model". Nothing leaves your Mac.
- **Claude Code or Codex.** If you use [Claude Code](https://github.com/anthropics/claude-code) or [Codex](https://github.com/openai/codex) with a Claude plan or a ChatGPT account (Codex also runs on ChatGPT's free plan, within its monthly limit), sign in once in Terminal (`claude` or `codex login`) and Dictate uses that login. It looks for the tool in `~/.local/bin`, `/opt/homebrew/bin`, `/usr/local/bin`, `~/.claude/local`, `~/.bun/bin`, `~/.npm-global/bin` and your login shell's `PATH`.
- **Another server.** "Other (OpenAI-compatible)" takes any address that speaks the OpenAI chat format.

Short, clean dictations (six words or fewer) are pasted straight away without AI. If cleanup fails or takes too long, the plain transcript is pasted and the pill says why.

## Updates

Dictate checks GitHub once a day. During setup, or later in **Settings → About**, choose **Install updates automatically** (downloaded in the background, installed while you're away from the Mac or when Dictate quits; on by default for new installs) or **Just tell me** (a new version shows up in Dictate's menu). **Check for Updates** checks now.

## Uninstall

Open **Settings → About → Delete all Dictate data** (it removes your history, settings, speech models and saved API keys, then quits), then drag Dictate from Applications to the Trash. To remove its permissions too, delete Dictate from the Microphone, Accessibility and Input Monitoring lists in **System Settings → Privacy & Security**.

## Speech models and their licences

The models aren't part of the app. Dictate downloads the ones you use from Hugging Face the first time they're needed, through [FluidAudio](https://github.com/FluidInference/FluidAudio), into `~/Library/Application Support/Dictate/models/`.

| Model | Used for | Licence |
|---|---|---|
| [Parakeet TDT 0.6B v2](https://huggingface.co/FluidInference/parakeet-tdt-0.6b-v2-coreml) (default) | English transcription | CC-BY-4.0 ([NVIDIA's model card](https://huggingface.co/nvidia/parakeet-tdt-0.6b-v2)) |
| [Parakeet TDT 0.6B v3](https://huggingface.co/FluidInference/parakeet-tdt-0.6b-v3-coreml) | Transcription in 25 European languages | CC-BY-4.0 ([NVIDIA's model card](https://huggingface.co/nvidia/parakeet-tdt-0.6b-v3)) |
| [Parakeet Unified 0.6B](https://huggingface.co/FluidInference/parakeet-unified-en-0.6b-coreml) | English transcription (optional) | NVIDIA Open Model License ([NVIDIA's model card](https://huggingface.co/nvidia/parakeet-unified-en-0.6b), [licence](https://www.nvidia.com/en-us/agreements/enterprise-software/nvidia-open-model-license/)) |
| [Parakeet CTC 110M](https://huggingface.co/FluidInference/parakeet-ctc-110m-coreml) | Dictionary boosting | CC-BY-4.0 ([NVIDIA's model card](https://huggingface.co/nvidia/parakeet-tdt_ctc-110m)) |
| [Cohere Transcribe 2.0 Nano](https://huggingface.co/FluidInference/cohere-transcribe-2.0-nano-coreml) | Transcription in 14 languages, and Arabic (optional) | Apache-2.0 ([Cohere's model card](https://huggingface.co/CohereLabs/cohere-transcribe-2.0-nano)) |
| [Silero VAD](https://huggingface.co/FluidInference/silero-vad-coreml) | Finding pauses, for live words | MIT |

The Parakeet models are by NVIDIA and Cohere Transcribe is by Cohere, converted to Core ML by FluidInference. The no-download option, and Arabic unless you choose Cohere for it, use Apple's own on-device speech recognition, which macOS downloads and manages.

## Tips

**Settings → Tips** lists the things that are easy to miss (double-click the menu-bar icon to copy your latest dictation, click the pill to skip cleanup, say "no wait" to correct yourself) and the fixes for common problems. Tips also come to you: now and then, right after you do something a feature would have done better (pressing Enter after every dictation, a long recording, the same text a third time), a tip appears in the pill, at most two per feature and one every 15 minutes. The switch at the top of the Tips page turns them off.

## Building from source

You need Xcode 26 (Swift 6.1 or later) on an Apple Silicon Mac with macOS 26.

Every build is signed with a certificate named **Dictate Local Signing**, so macOS keeps the app's permissions from one build to the next. Make one once in **Keychain Access → Certificate Assistant → Create a Certificate…**: name it `Dictate Local Signing`, Identity Type **Self Signed Root**, Certificate Type **Code Signing**.

```sh
git clone https://github.com/KarimUOB/dictate.git
cd dictate
swift test                    # the unit tests
NO_INSTALL=1 ./build.sh       # builds and signs build/Dictate.app
./build.sh                    # the same, then quits Dictate and installs it to ~/Applications
```

To sign with a different certificate or build a fork that updates from your own repository, set `DICTATE_IDENTITY` and `DICTATE_REPO` (for example `DICTATE_REPO=you/dictate ./build.sh`).

Three developer tools are built in:

- `DICTATE_HOME=/some/folder` makes Dictate keep its data there and start as a new install, leaving your real settings alone.
- `Dictate --screenshots <folder>` draws the setup window, every Settings page and the menu panel into PNG files without starting the app.
- `Dictate --ab <folder of .wav files>` transcribes each file with every speech model, to compare them.

Builds from source have no update feed unless you set up the Sparkle key below, so they never update themselves. Settings → About says "Updates not configured in this build".

## Building releases

Releases are built by hand on the maintainer's Mac and published on GitHub Releases. Sparkle checks each update's EdDSA signature against the public key inside the installed app.

### One-time setup

1. **Back up the signing certificate.** In Keychain Access, export **Dictate Local Signing** (certificate and private key) as a `.p12` file to a folder outside this repository, such as the Desktop. Add it to your password manager, then delete the file. If it's lost, a new certificate makes every user grant Dictate's permissions again.
2. **Make the update key.** Run Sparkle's key tool once. It stores the private key in your login Keychain and prints the public key:

   ```sh
   swift package resolve
   .build/artifacts/sparkle/Sparkle/bin/generate_keys
   ```

3. **Back up the update key.** Export it to a file outside this repository, add that file to your password manager next to the `.p12`, then delete it:

   ```sh
   .build/artifacts/sparkle/Sparkle/bin/generate_keys -x ~/Desktop/dictate-sparkle-private-key
   # add the file to your password manager, then:
   rm ~/Desktop/dictate-sparkle-private-key
   ```

   Never export it inside the repository. If it's lost, installed copies can never be updated again. If it leaks, anyone could sign updates. On a new Mac, save the backup to a file outside the repository, import it with `generate_keys -f <that file>`, and delete the file.
4. **Give the build the public key.** Put it in `sparkle-public-key.txt` at the top of the repository (one line, ignored by git), or export `SPARKLE_PUBLIC_KEY` instead. `generate_keys -p` prints it again. Builds with the key get the update feed; builds without it don't.
5. **Make the repository public**, so the app can download `appcast.xml` and `Dictate.zip` from the latest release.

The first published release must already have the key: copies built without it never look for updates.

### Each release

1. Commit and push. The build number (what Sparkle compares) is the commit count, so each release must come from a later commit than the last: `build.sh` refuses a build number that isn't higher than the newest one in `releases/appcast.xml`, and refuses to run with uncommitted or untracked files.
2. Write what changed in `releases/Dictate.md`. It appears in the update window, on the GitHub release and behind "What's new" in the app. The script refuses to release without it, or with an earlier release's notes.
3. Build:

   ```sh
   ./build.sh release 0.9.1
   ```

   This builds and signs the app, zips it to `releases/Dictate.zip`, signs the zip with the private key from your Keychain (or from the file named in `SPARKLE_PRIVATE_KEY_FILE`, which must be outside the repository) and adds it to `releases/appcast.xml`. It publishes nothing: it prints the `gh release create` command to run.
4. Test `releases/Dictate.zip`: install it over the previous version and check that it updates and keeps its permissions.
5. Publish by running the printed command, or with `./build.sh release 0.9.1 --publish`, which builds again, checks the repository is public and the commit is pushed, and asks before it publishes.

## Credits and licence

Dictate is released under the [MIT License](LICENSE).

See [CONTRIBUTING.md](CONTRIBUTING.md) to build and change it, and [SECURITY.md](SECURITY.md) to report a vulnerability. The licences of the code and models it relies on are in [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md).

It uses [FluidAudio](https://github.com/FluidInference/FluidAudio) (Apache 2.0) for Parakeet, Cohere Transcribe and voice activity detection, and [Sparkle](https://sparkle-project.org) (MIT) for updates. The speech models have their own licences, listed above.
