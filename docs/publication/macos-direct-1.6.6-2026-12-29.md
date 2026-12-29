# Kat translator 1.6.6 (141) · macOS Direct

**English** · [Русский](macos-direct-1.6.6-2026-12-29.ru.md)

[Download ZIP](https://github.com/etcusr/kat-translator/releases/download/macos-v1.6.6/Kat-translator-1.6.6-build141-mac-arm64.zip) · [Website](https://etcusr.github.io/kat-translator/#download) · [Sparkle](https://etcusr.github.io/kat-translator/updates/macos-direct-modern.xml)

Apple Silicon · macOS 27+ · 2026-12-29 12:26:32 UTC

Quick Setup now keeps the language and model lists clear of the buttons while you scroll. Search History in both the original text and the translation. Restore a single keyboard shortcut without changing the others. Kat also preserves indentation when translating selected text and handles pauses more reliably during speech playback.

Apple notarized the Developer ID build. The stapled ticket, Gatekeeper, nested signatures and Keychain isolation passed on the extracted app. The ZIP downloaded from GitHub matched the original. The live signed feed matched the staged XML byte for byte.

The first permission check caught the stapled ticket at mode 0600. Only the ticket needed mode 0644. Its digest stayed the same, and the final extracted copy passed verification. When preparing a release, check the permissions on `Contents/CodeResources` after stapling, before signing the ZIP.

- [15201fe2](https://github.com/etcusr/kat-translator/commit/15201fe21e62db9b01b3ff6e69a74a5622954701) · [macos-v1.6.6](https://github.com/etcusr/kat-translator/releases/tag/macos-v1.6.6)
- [a9e56af5](https://github.com/etcusr/kat-translator/commit/a9e56af5695a51cee3a764877a6fae6363479650) · [GitHub Pages](https://github.com/etcusr/kat-translator/actions/runs/52520740698)
- ZIP · 633764142 bytes · SHA-256 `ec73ee85822c0b1d4c4fe8e1fbb8c7caaf1d7fe974fc55a86488babff55f121f`
- Sparkle XML · SHA-256 `3e36bea64bc7b0a8a1133664790158bbb349d7735da0d31071caf0efac4f3e0f`

## Verification

- OfflineCore at [eca015b5](https://github.com/etcusr/kat-translator/commit/eca015b5) matched the source tree used for this release. Of 664 tests, 663 passed. Only the optional private recording probe was skipped. The shared suite covered 71 voice packages.
- All 44 selected hosted Mac tests passed. Quick Setup kept the same viewport at the start, middle and end of five window and language combinations, including 540 × 310. All 83 project checks and 8 Direct tests passed. The localization check covered 1,004 entries across four languages.
- Two separately compiled test apps from [140](https://github.com/etcusr/kat-translator/commit/5393122c) and 141 reopened one isolated profile. History, test audio, a disabled shortcut and cloned model packages remained readable. All 350 tracked files retained the same SHA-256 digests (9,002,462,079 bytes in total). The test used a dedicated preferences suite. It did not run the Sparkle installer on a personal installation.
- [Selection and audio measurements](../benchmarks/mac-shortcuts-speech-2026-12-29/README.ru.md) · [History, imports and Quick Setup](../benchmarks/mac-history-media-2026-12-29/README.ru.md) · [Mac user guide](../macos/README.md)

See the separate [Mac App Store](macos-1.6.6-2026-12-29.md).
