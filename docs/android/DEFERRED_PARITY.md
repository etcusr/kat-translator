# Android device acceptance

**English** | [Русский](DEFERRED_PARITY.ru.md)

## Android 0.5.1 (25)

On Android 16 ARM64 the emulator upgraded the signed APK from 0.5.0 (24) to 0.5.1 (25). All 12 files larger than 1 MiB retained their SHA-256 values. Of 181 unit tests, 177 passed and four were skipped. Lint reported no errors, 50 warnings and four hints. [Russian ↔ Vietnamese on Pixel 9 Pro](../benchmarks/android-vox-after-2026-12-16/README.md).

On a Pixel 9 Pro the main Kat installation updated from 0.5.0 (24) to 0.5.1 (25) with its previous local signing identity. The installed APK passed SHA-256 verification. Kat retained its original install timestamp and launched. The separate Kat Acceptance app was unchanged. All 5,351 application files, excluding signature metadata, had the same hashes as in the public APK.

## Android 0.5.0 (24)

16 December 2026 · [Android 0.5.0 and Apple 1.4.0 candidates](../publication/kat-2026-12-16.md)

Choose a language pair on first launch. A short device check recommends speech recognition and translation separately. Tap a stage to see what Kat is testing. Use Settings → Models to change the recommendation or download more languages. The release includes VoxNexus MT 0.6B for 31 languages. OPUS covers individual directions. Index 9B is an optional download for devices with enough memory.

The release checks covered the signing certificate, APK alignment, package contents and the model and license checksums. Of 172 JVM tests, 168 passed and four were skipped. Release lint reported 50 warnings, four hints and no errors. An Android 16 ARM64 emulator upgraded from a test version with Index 2B selected to Auto with VoxNexus. All 11 previously downloaded files larger than 1 MiB retained their SHA-256 values. Translating “Where is the train station?” in Offline produced “Где находится железнодорожный вокзал?”.

A Pixel 9 Pro updated the main app in place from 0.4.6 (21) to 0.5.0 (24). The test device required its previous local signing identity. All 5,351 application files matched the public APK by SHA-256. Checks covered the installed version, retained first-install timestamp and launch to the home screen. The separate test app was unchanged.

## Still to verify

- On physical hardware, check microphone input, playback, camera, online sign-in, offline cold starts and long sessions. The emulator test used a prepared phrase and no personal account.
- Run a second pass on lower-memory ARM64 phones. Check both language directions, memory pressure and repeated downloads.
- Validate a second release signed with the same certificate before shipping the next update. Keep signing material outside the repository.

[Install](INSTALL.md)
