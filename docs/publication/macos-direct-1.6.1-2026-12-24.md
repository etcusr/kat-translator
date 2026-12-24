# Kat translator — macOS Direct 1.6.1 (136)

**English** | [Русский](macos-direct-1.6.1-2026-12-24.ru.md)

[Download ZIP](https://github.com/etcusr/kat-translator/releases/download/macos-v1.6.1/Kat-translator-1.6.1-build136-mac-arm64.zip) · Apple Silicon, macOS 27 or later. Signed with Developer ID, hardened runtime, notarized by Apple and stapled.

Quit Kat, expand the ZIP and replace only Kat translator.app in Applications. Keep models, settings and history. Do not disable Gatekeeper. This is the first modern Direct build with in-app updates; earlier releases require one manual installation.

- Kat menu → Check for Updates opens the signed Sparkle update flow. Automatic checks are on by default, approximately daily; opt-out is preserved. After a deferred offer, the same build is not offered automatically for seven days. Manual checks bypass the reminder delay. Download and installation require explicit confirmation.
- TinyASR v10: faster recognition and cancellation, preserving matched speech transcripts. [Benchmark and limitations](../benchmarks/tinyasr-v10-2026-12-24.md).
- FluidAudio 0.18.8 improves Pocket TTS end-of-utterance handling. [Benchmark and limitations](../benchmarks/fluidaudio-0188-2026-12-24.md).
- Smoother scrolling of voice results. Public native and Python packaging excludes builder-home paths.
- Apple Whisper 1.9.4 and VoxNexus 0.1.2 retained; no unsupported quality claims.

Verified signing, notarization, hardened runtime, resource privacy and signed update metadata. Synthetic isolated Sparkle update/install and reminder-policy tests passed; the real first installation from the live release has not been tested on a physical user's Mac.

ZIP size: 630698311 bytes. SHA-256: `2b74646c3d692baa42d2145cbcbebfeec678df97e1c1087f224e447c76e523a8`.

iOS 1.6.0 and Mac App Store 1.5.0 remain the public store versions; new Store builds 1.6.1 (136) have been uploaded, not published. Android 0.7.2 (32) and its update feed are unchanged.
