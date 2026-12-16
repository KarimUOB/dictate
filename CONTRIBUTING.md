# Contributing

Thanks for helping. Dictate is small on purpose, and changes that keep it small are the easiest to accept. For anything bigger than a fix, open an issue first.

## Build and test

You need Xcode 26 on an Apple Silicon Mac with macOS 26.

```sh
swift test                 # the unit tests
NO_INSTALL=1 ./build.sh    # builds and signs build/Dictate.app, without installing it
```

`build.sh` needs a self-signed code-signing certificate named "Dictate Local Signing". README.md, "Building from source", shows how to make one. To use another name, set `DICTATE_IDENTITY`.

## Layout

- `Sources/DictateCore`: pure logic, with tests in `Tests/`.
- `Sources/Dictate`: the app itself (UI, audio, permissions, updates).

## House rules

- No new dependencies without discussing it in an issue first.
- Logic that can be pure goes in DictateCore, with a test.
- The log must never contain dictated text.
- Keep it small.

## Bug reports

Include your macOS version, your Mac model, and the relevant lines of `~/Library/Application Support/Dictate/dictate.log`. Check those lines for anything private before posting; the log holds no dictated text.
