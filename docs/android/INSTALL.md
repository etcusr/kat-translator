# Install Kat on Android

**English** | [Русский](INSTALL.ru.md)

[Download Kat 0.8.3 (43)](https://github.com/etcusr/kat-translator/releases/download/android-v0.8.3/kat-translator-0.8.3-arm64.apk) · [Checksum and release notes](https://github.com/etcusr/kat-translator/releases/tag/android-v0.8.3)

In **Settings → Kat keyboard**, enable the keyboard in Android and select it for typing. Tap the gear to choose layouts, a dictation language and a translation pair. Swipe the space bar to switch layouts or hold it to open the list. After dictating, tap Stop and select the original or translated text to insert it. For typed text, tap the translation icon and review the result before replacing your draft. You can record up to ten minutes with the keyboard. Translations appear phrase by phrase before you stop. Kat gives Fluid Speech Pro sections shorter than 30 seconds.

Install the APK over the previous official app to keep your models, voices and history. Auto uses the bundled VoxNexus for supported pairs. Other supported offline pairs require Index 9B. Upgrading from 0.5.1 removes obsolete OPUS packages and changes OPUS selections to Auto.

Wayu remains the default Thai voice. Kat tries to pronounce names like Suski as words and retains letter readings for codes. The optional MakHam female voice is a separate 82.72 MB download. On Android, open Settings → Voices and samples → Thai. [Thai voices on iPhone and Pixel](../benchmarks/thai-voices-2026-12-20/integration.md).

Requires Android 12 or later and 64-bit ARM. The APK is about 550 MB. Leave extra space for language and voice downloads.

1. Open the downloaded APK. If Android asks, allow installs from the app that opened this file. You can revoke that permission after installation.
2. A development build with a different signature may block an in-place update. Save important translations before changing builds. Uninstalling can erase history and downloaded models.
3. Choose your languages. Kat checks your device and shows any required downloads. VoxNexus is included for supported pairs. Settings → Models remembers manual choices.
4. Try a text translation in Offline. For voice, download the suggested recognition and voice packs. Turn on Two-way translation for a conversation. Whisper detects the language. TinyASR gives each speaker a button.
5. To translate online, choose Auto or Online, sign in with ChatGPT and allow sharing. You can withdraw permission without signing out.

Starting with version 0.7.2, Kat checks for updates on launch at most once a day. You can turn this off. [Details](UPDATES.md).

If you download an update and decide to install it later, Kat keeps the verified file. After a restart or a cancelled installation, open Settings → About → App updates and tap Install update. This applies to downloads made in version 0.7.9 or later.

Auto can fall back to a local model for text and images. Online requests send the text or the entire selected image. Microphone translation in Online requires separate permission to share the final transcript. Audio and imported recordings stay on your device.

[Model terms and build instructions](../../apps/android/README.md) · [Privacy](https://etcusr.github.io/kat-translator/privacy/#en)

SHA-256

`b0a6c8525ad30bd34025becad8561a99d995b9d03293170c4f6f3ede133d8b6b`

## Building on Apple Silicon

```bash
python3 scripts/android/setup-tools.py
python3 scripts/android/setup-vulkan-tools.py
rustup target add --toolchain stable aarch64-linux-android
bash scripts/android/setup-media.sh
bash scripts/android/setup-opus.sh
bash scripts/android/setup-omnivoice.sh
python3 scripts/android/setup-wayu.py
scripts/android/build.sh
source scripts/android/env.sh
export ANDROID_SERIAL=<serial-from-adb-devices>
scripts/android/test-parity.sh ui
scripts/android/test-parity.sh opus
```

Tools are stored locally in `.build/android-tools`. Versions are pinned in
`Dependencies/android-runtime.lock.json`; shaderc/headers are verified by
SHA-256 in the setup script, Maven artifacts by `gradle/verification-metadata.xml`.
Vulkan is built with the NDK and a modern local host shader compiler.
The patch is applied to a copy of the source in the build directory; the shared vendor tree is not changed.

Device tests need an authorized phone and a real model; a missing model counts
as a failure. They check the tokenizer/Unicode, directions, repeated GPU
requests, limits, cancellation followed by a new request, engine reload,
screens, rotation and history persistence. Do not run them while translating
manually: instrumentation controls the Kat process.

Profiling: `bash scripts/android/profile-index.sh <new-label> -e profile gpu`.
For plain timing, drop `profile gpu`: GPU timestamps add synchronization and
distort latency. `-e corpus true` enables five different texts. For a single
text: `-e corpus true -e corpusOnly true -e corpusCase medium-en-ru`.
`-e stockPrefill true` restores the 0.2.1 input processing; `-e stockMmvq true` restores the previous kernel for A/B comparison.

The Debug build uses a different signing key. To update the official app in place, use the signed APK linked at the top of this page.
