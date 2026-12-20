# Install Kat on Android

**English** | [Русский](INSTALL.ru.md)

[Download Kat 0.6.0 (28)](https://github.com/etcusr/kat-translator/releases/download/android-v0.6.0/kat-translator-0.6.0-arm64.apk) · [Checksum and release notes](https://github.com/etcusr/kat-translator/releases/tag/android-v0.6.0)

Install the APK over the official 0.5.1 app. On every device, Auto prefers the built-in VoxNexus when it supports both languages. Other supported offline pairs require Index 9B, a separate download if you do not have it. Kat removes downloaded OPUS packages and changes OPUS selections to Auto. Your history, other models and voices stay on the device.

Requires Android 12 or later and 64-bit ARM. The APK is about 546 MB. Leave extra space for language and voice downloads.

1. Open the downloaded APK. If Android asks, allow installs from the app that opened this file. You can revoke that permission after installation.
2. A development build with a different signature may block an in-place update. Save important translations before changing builds. Uninstalling can erase history and downloaded models.
3. Choose your languages. Kat checks your device and shows any required downloads. VoxNexus is included for supported pairs. Settings → Models remembers manual choices.
4. Try a text translation in Offline. For voice, download the suggested recognition and voice packs. Turn on Two-way translation for a conversation. Whisper detects the language. TinyASR gives each speaker a button.
5. To translate online, choose Auto or Online, sign in with ChatGPT and allow sharing. You can withdraw permission without signing out.

Auto can fall back to a local model for text and images. Online requests send the text or the entire selected image. Microphone translation in Online requires separate permission to share the final transcript. Audio and imported recordings stay on your device.

[Model terms and build instructions](../../apps/android/README.md) · [Privacy](https://etcusr.github.io/kat-translator/privacy/#en)

SHA-256

`0d1ec4ae4080f828ea81b451d5105eea623e2a8e8ad65ea69da6d0e278565bb9`
