# Kat translator for Android

**English** | [Русский](README.ru.md)

[Download 0.6.1 (29) for Android 12+ ARM64](https://github.com/etcusr/kat-translator/releases/tag/android-v0.6.1) · [Installation](../../docs/android/INSTALL.md) · [Android documentation](../../docs/android/README.md)

Wayu remains the default Thai voice. Kat tries to pronounce names like Suski as words and retains letter readings for codes. The optional MakHam female voice is a separate 82.72 MB download. On Android, open Settings → Voices and samples → Thai. [Thai voices on iPhone and Pixel](../../docs/benchmarks/thai-voices-2026-12-20/integration.md).

TinyASR receives 300 ms of silence before speech without delaying recording. Supertonic can speak long translations sentence by sentence at 1× and 1.25×.

Spoken translations start sooner. Kat suggests Irina for Russian and Lessac for English and remembers your manual choices. The bars around the microphone follow your voice. ChatGPT text translation now covers 151 languages and variants, including Balinese.

Install the APK over the official 0.6.0 app to keep your models, voices and history. Auto uses the bundled VoxNexus for supported pairs. Other supported offline pairs require Index 9B. Upgrading from 0.5.1 removes obsolete OPUS packages and changes OPUS selections to Auto.

[Version 0.5.1 on Pixel 9 Pro](../../docs/benchmarks/android-vox-after-2026-12-16/README.md)

Kotlin and Jetpack Compose provide Voice, Text and Camera. History and Settings are in the toolbar. Settings → Models holds the language setup, downloads and translation model picker. The signed release bundles VoxNexus MT 0.6B Q4_0. Speech packs and voices are separate downloads.

## Build and verify

Use the pinned Android SDK, NDK, JDK and native dependencies expected by [the build scripts](../../scripts/android/). Prepare the standard media libraries first. The following example is for a configured build host with the licensed VoxNexus files and pinned runtime available locally.

```sh
source scripts/android/env.sh
python3 scripts/generate-model-catalog.py --check
python3 scripts/generate-android-ui-strings.py --check
python3 scripts/build-tinyasr.py --android
bash scripts/android/setup-vox.sh
cd apps/android
./gradlew -PkatVox=true testDebugUnitTest :app:lintRelease :app:assembleRelease :app:assembleDebugAndroidTest
```

For a build without VoxNexus, omit its setup command and Gradle property. The release task produces an unsigned APK. Sign it outside the repository. Keep the same signing identity for updates. Check the signed file using `python3 scripts/validation/android_readiness.py --apk PATH`.

The [catalog](../../assets/catalogs) defines downloadable packages. Unsupported saved model choices return to Auto. Keep independent tests for upgrades, switching directions and using the app without network access. [Remaining device checks](../../docs/android/DEFERRED_PARITY.md).

**Powered by VoxNexus.** Settings → About → Model terms of use includes the license, NOTICE, Gemma terms and runtime license. Gemma section 3.2 use restrictions apply to use and distribution of the model. [Gemma terms](https://gemma.ai/resources/terms/).
