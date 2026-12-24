# Android 0.7.1 (31) — VoxNexus engine optimization

**English** | [Русский](android-0.7.1-2026-12-24.ru.md)

Released 24 December 2026. [APK and SHA-256](https://github.com/etcusr/kat-translator/releases/tag/android-v0.7.1). Package `org.openoffline.translator.android`; ARM64; Android 12 and newer. Update in place over the previous official APK to retain existing app data.

- Bundled offline VoxNexus engine upgraded from v0.1.2 to v0.1.3. The same 0.6B Q4_0 weights and supported languages remain.
- The existing portable ARMv8 CPU backend benefits from the new generic repack implementation. On an isolated ARM64 emulator, matched A/B tests reduced median translation time from 364 to 252 ms and first-output time from 137 to 81 ms. All translations completed; two wording variants remained semantically equivalent on these fixtures. No physical phone performance or RAM reduction claimed.
- Streaming, cancellation and reuse, decimal scale and compound counts, source/history/clipboard and paragraph preservation passed on the actual acceptance app.

No changes to Apple releases. Public upload and checksum verified.

The signing certificate matches 0.7.0; in-place upgrade and actual offline translation passed on an isolated emulator. Absolute local build-host paths were removed from six rebuilt native libraries without changing model weights or algorithms. All 36 VoxNexus results matched the pre-scrub candidate byte-for-byte.

APK SHA-256: `41598d8be086ee4c9ad3738209eab502f15b806519fcdf0cedad76c2d00e1ff9` (547,765,541 bytes).
