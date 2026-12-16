# Install Kat on Android

**English** | [Русский](INSTALL.ru.md)

[Download Kat 0.5.0 (24)](https://github.com/etcusr/kat-translator/releases/download/android-v0.5.0/kat-translator-0.5.0-arm64.apk) · [Checksum and release notes](https://github.com/etcusr/kat-translator/releases/tag/android-v0.5.0)

Requires Android 12 or later and 64-bit ARM. The APK is about 548 MB. Leave extra space for language and voice downloads.

1. Open the downloaded APK. If Android asks, allow installs from the app that opened this file. You can revoke that permission after installation.
2. A development build with a different signature may block an in-place update. Save important translations before changing builds. Uninstalling can erase history and downloaded models.
3. Choose your languages. Kat checks your device and shows any required downloads. VoxNexus is included for supported pairs. Settings → Models remembers manual choices.
4. Try a text translation in Offline. For voice, download the suggested recognition and voice packs. Turn on Two-way translation for a conversation. Whisper detects the language. TinyASR gives each speaker a button.
5. To translate online, choose Auto or Online, sign in with ChatGPT and allow sharing. You can withdraw permission without signing out.

Auto can fall back to a local model for text and images. Online requests send the text or the entire selected image. Microphone translation in Online requires separate permission to share the final transcript. Audio and imported recordings stay on your device.

[Model terms and build instructions](../../apps/android/README.md) · [Privacy](https://etcusr.github.io/kat-translator/privacy/#en)

SHA-256

`f42b3c6497d13bf3bbe72eb6bd7ad1160e1a6e2569e93412ee15dc7e92625c0d`
