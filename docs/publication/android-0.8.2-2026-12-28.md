# Kat Translator Android 0.8.2 (42)

[Download APK](https://github.com/etcusr/kat-translator/releases/download/android-v0.8.2/kat-translator-0.8.2-arm64.apk) · [Release and source](https://github.com/etcusr/kat-translator/releases/tag/android-v0.8.2) · [Checksums](https://github.com/etcusr/kat-translator/releases/download/android-v0.8.2/SHA256SUMS)

You can now dictate for up to ten minutes with the Kat keyboard. The timer shows minutes and seconds. Tap Stop, then tap the original text or its translation to insert it in the chat. The experimental Fluid Speech Pro model still has a 30-second limit when selected manually.

Install over the previous official version. Only dictation requires microphone access. Password fields allow ordinary typing. The keyboard never sends a message or copies text to the clipboard. Review a translation and tap it to replace the original.

## Verification

On an Android 16 ARM64 emulator, an upgrade from 0.8.1 preserved the keyboard selection and the checksums of the VoxNexus model and its receipt. We translated and replaced a draft with microphone access disabled. 312 unit tests passed and four were skipped.

In a separate JVM test, the recorder captured all 9,600,000 samples of a synthetic ten-minute stream without changes. TinyASR recognized both phrases at 2 and 596 seconds. The test ran faster than real time. We did not record ten minutes using a phone microphone.

Android 12+ · ARM64 · 550,343,883 bytes

SHA-256 `43e33159fede193bc8b6a2f440960dc881ad3d9c5603429433348848e4a70820`
