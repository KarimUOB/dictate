# Dictate

Dictation for the whole Mac. Press a key, speak, and your words are pasted into the app you're using.

- **On this Mac.** Speech is turned into text on your Mac, by NVIDIA's Parakeet model on the Neural Engine, by Cohere Transcribe Nano (14 languages, Arabic among them), or by Apple's own on-device speech recognition. Your voice is never uploaded.
- **Optional AI cleanup.** If you use Claude Code or Codex, Dictate can tidy each dictation through your own login: fillers out, self-corrections applied, punctuation in. It's off until you turn it on.
- **Small and quiet.** A native Swift menu-bar app. No account, no subscription, no word limits, and no pop-ups while you work.

Requires macOS 26 or later on an Apple Silicon Mac.

## Why Dictate

Most dictation apps are cloud services with a monthly fee, and many run a whole web browser in the background to do it. Dictate is a small native app that does its work on your Mac and stays light on battery and memory while it waits for you.

<!--
TODO(before publishing): these numbers were measured on a pre-v1 build (Apple's transcriber; no Parakeet
model kept in memory). Re-run the same powerlog query on the release build and update the table, the RAM
and download rows especially, then move the table out of this comment. Add an Activity Monitor screenshot.

Measured 13 Dec 2026 on one Mac, from macOS's own power log (/private/var/db/powerlog/.../CurrentPowerlog.PLSQL,
tables PLCoalitionAgent_EventInterval_CoalitionInterval and PLCoalitionAgent_EventPoint_CoalitionMemory),
same window for both apps, 9 Dec 23:38 to 13 Dec 01:05 (~73 h), both running throughout:

| Measure (same 73 h)            | Wispr Flow           | Dictate            | Wispr ÷ Dictate   |
|--------------------------------|----------------------|--------------------|-------------------|
| Energy (powerlog energy units) | 2,995                | 107                | ~28×              |
| CPU time                       | 9,373 s (2.6 h)      | 456 s (7.6 min)    | ~21×              |
| CPU wakeups                    | 81.8 M               | 1.3 M              | ~61×              |
| GPU energy                     | 94.9 J               | 0                  | Dictate uses none |
| Disk writes                    | 4.4 GB               | 358 MB             | ~12×              |
| Memory, average (anon)         | 940 MB (max 1.37 GB) | 168 MB (max 211 MB)| ~5.6×             |
| Processes                      | ~14                  | ~3                 |                   |
| App download                   | 621 MB               | 0.6 MB             | ~1,000×           |

Caveats to keep next to the numbers:
- Dictate's figures include its warm `claude` cleanup process (same coalition); Wispr Flow's include its Electron helpers.
- How much was dictated with Wispr Flow in the window isn't known. If it was mostly idle, this compares idle Wispr Flow with active Dictate.
- The release build keeps a Parakeet model in memory (more RAM, uses the Neural Engine) and downloads its models on first launch.

Draft headline once re-measured: "~28× less energy, ~20× less CPU and ~5× less memory than Wispr Flow", with the
date, the method (macOS powerlog, same Mac, same window) and the screenshot.
-->

## Privacy: what leaves your Mac

Your voice never leaves your Mac: it's turned into text here.

**Text goes to your own AI tool, and only when you use AI.** Dictate passes text to the `claude` or `codex` command-line tool you have installed, which sends it to Anthropic or OpenAI through **your own login**. Dictate never sees or stores an API key. Text is sent only in these cases:

- **AI cleanup on** (it's off until you turn it on): each dictation's transcript, with your dictionary words and snippet names so names come out right. With **Use app context** on, also the front app's name, the text you have selected and up to 2,000 characters around the cursor, read when you start speaking, never from password fields (or from a field Dictate can't identify).

  To read that text in Electron apps (Slack, VS Code), Dictate turns on the app's accessibility tree. It doesn't while **Use app context** is off, except for **Edit selection**, which has to read the selected text.
- **An AI action you run**, whether cleanup is on or off:
  - **Edit selection**: the selected text and your spoken instruction;
  - **Translate**: your transcript;
  - **History → Re-clean**: that dictation's transcript, with your dictionary words and snippet names.

With cleanup off, no text leaves your Mac unless you run one of those actions.

**Downloads and update checks** carry nothing you said or typed:

- the Parakeet speech models, downloaded once from Hugging Face ([details below](#speech-models-and-their-licences)), and Apple's own speech models, which macOS downloads from Apple when they're needed;
- the daily update check, which reads Dictate's update feed (`appcast.xml`) from GitHub Releases through Sparkle, and downloads each new version from GitHub when it is installed.

Everything else stays on your Mac:

- **Audio** is transcribed on this Mac and then discarded. It's only kept if you turn on Settings → Transcription → Keep recordings for testing.
- **History** (your last 100 dictations), settings, dictionary and snippets are files in `~/Library/Application Support/Dictate/`.
- **The log** (`dictate.log` in the same folder) records timings, lengths and error codes, never what you said.
- **The script hook**, if you set one, runs your own script on your Mac.

## Install

1. Download [Dictate.zip](https://github.com/KarimUOB/dictate/releases/latest/download/Dictate.zip) from the [latest release](https://github.com/KarimUOB/dictate/releases/latest), open it, and drag **Dictate** into **Applications**.
2. Open Dictate. macOS says it can't check the app for malicious software, because Dictate isn't notarised by Apple (that needs a paid developer account). Click **Done**.
3. Open **System Settings → Privacy & Security**, scroll down to **Security**, click **Open Anyway** next to "Dictate was blocked", and confirm.

<!-- TODO(before publishing): add the screenshot at docs/open-anyway.png -->
![The Open Anyway button in System Settings → Privacy & Security](docs/open-anyway.png)

You only do this once. Updates are signed with the same certificate, so macOS keeps trusting Dictate and keeps its permissions.

If **Open Anyway** doesn't appear, remove the download flag in Terminal instead, then open Dictate again:

```sh
xattr -dr com.apple.quarantine /Applications/Dictate.app
```

## First launch and permissions

Dictate opens a short checklist. Each row ticks itself when it's done.

| Permission | Why |
|---|---|
| **Microphone** | To hear you while the dictation key is active. |
| **Accessibility** | To paste into the app you're using, press Enter where you asked it to, and (if you turn it on) read the selected text for cleanup. |
| **Input Monitoring** | To notice the dictation shortcut, including the fn key and mouse buttons. |
| **Automation** (only if you add web addresses to auto-send) | To read the current browser tab's address. macOS asks the first time. |

The checklist also downloads the Parakeet speech model (about 450 MB). Once your dictionary has words, dictionary boosting downloads about 100 MB more. Until the model is ready, Apple's on-device recognition is used.

If you dictate with the **fn** key, set **System Settings → Keyboard → Press 🌐 key to: Do Nothing**, so macOS doesn't open its own dictation or emoji picker.

The default shortcuts are **fn** and the **fourth mouse button** (the back side button). Tap to start and tap again to finish, or hold while you speak. Esc cancels. Change them in Settings → Shortcuts.

## AI cleanup with Claude or Codex (optional)

1. Install [Claude Code](https://github.com/anthropics/claude-code) or [Codex](https://github.com/openai/codex) and sign in once in Terminal (`claude` or `codex login`).
2. In Dictate, open **Settings → AI Cleanup** and turn on **Clean up dictations with AI**.

Dictate looks for the tool in `~/.local/bin`, `/opt/homebrew/bin`, `/usr/local/bin`, `~/.claude/local`, `~/.bun/bin`, `~/.npm-global/bin` and your login shell's `PATH`. Short, clean dictations (six words or fewer) are pasted straight away without AI. If cleanup fails or takes too long, the plain transcript is pasted.

## Updates

Dictate checks GitHub once a day. In **Settings → About** choose **Install updates automatically** (downloaded in the background, installed when Dictate quits) or **Just tell me** (a new version shows up in Dictate's menu). **Check for Updates** checks now.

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
2. Optional: write release notes in `releases/Dictate.md`. They appear in the update window. Rewrite or delete the file before the next release.
3. Build:

   ```sh
   ./build.sh release 0.9.1
   ```

   This builds and signs the app, zips it to `releases/Dictate.zip`, signs the zip with the private key from your Keychain (or from the file named in `SPARKLE_PRIVATE_KEY_FILE`, which must be outside the repository) and adds it to `releases/appcast.xml`. It publishes nothing: it prints the `gh release create` command to run.
4. Test `releases/Dictate.zip`: install it over the previous version and check that it updates and keeps its permissions.
5. Publish by running the printed command, or with `./build.sh release 0.9.1 --publish`, which builds again, checks the repository is public and the commit is pushed, and asks before it publishes.

## Credits and licence

Dictate is released under the [MIT License](LICENSE).

It uses [FluidAudio](https://github.com/FluidInference/FluidAudio) (Apache 2.0) for Parakeet, Cohere Transcribe and voice activity detection, and [Sparkle](https://sparkle-project.org) (MIT) for updates. The speech models have their own licences, listed above.
