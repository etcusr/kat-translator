# Kat translator 1.6.5 (140) · Mac App Store

**English** · [Русский](macos-1.6.5-2026-12-29.ru.md)

Submitted for review at 00:58 Moscow time on 29 December 2026. Apple will release the update automatically after approval.

## How to use it

In Kat settings, enable “Translate during recording” and disable “Memory-saving mode”. Choose offline translation and click the microphone in the main window or Quick Input. Kat listens for pauses and breaks longer stretches of speech into sections. Stop recording to see the last phrase. Quick Input copies only the final translation.

Online translation waits until recording stops. Sending the transcript requires permission. Audio stays on the Mac.

## Checks

- Verified the installer and app signatures, App Sandbox and the absence of debugging entitlements. The App Store build excludes Sparkle.
- Checked 105 executables and libraries for Apple Silicon. The packaged VoxNexus model and third-party notices match the source files.
- Verified the [release notes](macos-1.6.5-release-notes.json) in four languages and four screenshots per language in App Store Connect.

[Dictation tests](../benchmarks/desktop-live-dictation-2026-12-28/README.md) · [Source](https://github.com/etcusr/kat-translator/commit/1aae90a371f1ac35fc007b4ffdcd01e03c6f4cb8)
