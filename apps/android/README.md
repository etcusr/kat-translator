# Kat translator for Android

**English** | [Русский](README.ru.md)

[Download 0.5.1 (25) for Android 12+ ARM64](https://github.com/etcusr/kat-translator/releases/tag/android-v0.5.1) · [Installation](../../docs/android/INSTALL.md) · [Android documentation](../../docs/android/README.md)

For offline Russian and Vietnamese, VoxNexus now gets clearer questions from speech and more consistent times, weights and prices. If Kat detects a mismatch in a number or currency, it prompts you to check the original and pauses automatic playback for that result. You can still play it manually. No additional download is required. [Russian ↔ Vietnamese on Pixel 9 Pro](../../docs/benchmarks/android-vox-after-2026-12-16/README.md).

Kotlin and Jetpack Compose provide Voice, Text and Camera. History and Settings are in the toolbar. Settings → Models holds the language setup, downloads and translation model picker. The signed release bundles VoxNexus MT 0.6B Q4_0. Speech packs and voices are separate downloads.

## Build and verify

Use the pinned Android SDK, NDK, JDK and native dependencies expected by [the build scripts](../../scripts/android/). Prepare the standard media and OPUS libraries first. The following example is for a configured build host with the licensed VoxNexus files and pinned runtime available locally.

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
