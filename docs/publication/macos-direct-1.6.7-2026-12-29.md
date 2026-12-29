# Kat translator 1.6.7 (142) · macOS Direct

**English** · [Русский](macos-direct-1.6.7-2026-12-29.ru.md)

[Download ZIP](https://github.com/etcusr/kat-translator/releases/download/macos-v1.6.7/Kat-translator-1.6.7-build142-mac-arm64.zip) · [Website](https://etcusr.github.io/kat-translator/#download) · [Sparkle](https://etcusr.github.io/kat-translator/updates/macos-direct-modern.xml)

Apple Silicon · macOS 27+ · 2026-12-29 14:46:13 UTC

Press ⌥2 and select an area to see the translation on the image. Compare shows the original on the left. The Copy button and ⇧⌘C copy only the translated image. In Text view they copy the translated text.

If the Telegram composer retains focus, ⌥1 now checks the selection under the pointer in the same window. When macOS supplies no text, Kat can use Telegram’s own Copy command and temporarily save the clipboard. A window change or a second copy invalidates the result.

Quick setup saves the main language independently of the working pair. Ukrainian is available again with Index 9B and online. Reselect any pair cleared by an older version. Index receives both language names when translating Ukrainian into Russian. Language detection handles uppercase captions in screenshots more reliably.

On builds 137 and 138, close Kat Settings before clicking Install and Relaunch.

## Signatures and files

- Developer ID · Apple notarization · Gatekeeper · Sparkle 2
- [e132e38a](https://github.com/etcusr/kat-translator/commit/e132e38a708696790ee9f904a0f9e361d2780f20) · [macos-v1.6.7](https://github.com/etcusr/kat-translator/releases/tag/macos-v1.6.7)
- [67bb259a](https://github.com/etcusr/kat-translator/commit/67bb259a8569c0445f6cb5f012b382ceed65c472) · [GitHub Pages](https://github.com/etcusr/kat-translator/actions/runs/52545352155)
- ZIP · 633805992 bytes · SHA-256 `8c50f6b984c45b91203ce2967472b21b87242677a1595bc5db051ccb2d5c8186`
- Sparkle XML · SHA-256 `05342704a288089e18ae7f38a13011079044cfbad4b8a92d799a570ccbafb611`

## Checks

- OfflineCore passed 672 tests. One optional test requiring a personal recording was skipped. All 53 selected Mac app tests passed. Checks covered 15 Quick Setup scroll states, 85 project tests and eight Direct tests.
- Test apps built from 141 and 142 opened the same isolated profile. Settings, history and a test recording survived. Hashes matched for all 350 model package files totalling 9,002,462,079 bytes.
- In a separate Mac run, Index 9B translated five Ukrainian phrases into Russian and one Russian phrase into Ukrainian. An image in Spanish passed both automatic and explicit language tests. The clipboard received a full-resolution PNG and text in separate checks.
- The Copy command was exercised on an AppKit test menu. Tests covered multiple clipboard formats, cancellation, focus changes and concurrent copies. Telegram itself was not run on the test Mac.
- The public ZIP and XML were downloaded again. Both Sparkle signatures verified against the existing update key. The bundle ID stayed the same. This release covers Direct only. App Store submissions were unchanged.

[Mac guide](../macos/README.md) · [Windows 0.1.4 (51)](windows-preview-0.1.4-2026-12-29.md)
