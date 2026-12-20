# Kat translator · 20 December 2026

**English** | [Русский](kat-1.5.0-2026-12-20.ru.md)

| Platform | Previous release | Update | Status at 05:33 UTC |
|---|---|---|---|
| Android ARM64 | 0.5.1 (25) | [0.6.0 (28)](https://github.com/etcusr/kat-translator/releases/tag/android-v0.6.0) | Latest stable on GitHub |
| iOS and iPadOS | 1.4.0 (84) | 1.5.0 (87) | Waiting for Review |
| Mac App Store | 1.4.1 (93) | 1.5.0 (96) | Waiting for Review |

The two previous Apple versions showed **Ready for Distribution** before submission. Each 1.5.0 submission contains a single version. Apple received iOS and iPadOS at 05:22 UTC and macOS at 05:32 UTC. Automatic release to all users after approval is enabled. Existing ratings are retained. Pricing and availability settings were left in place.

## Changes

- Spoken translations start sooner. Setup recommends Irina for Russian and Lessac for English. Manual voice choices are preserved.
- Auto prefers VoxNexus for supported language pairs even on high-end devices. Other supported offline pairs use Index 9B, which may need to be downloaded. OPUS selections return to Auto and the app removes old OPUS downloads.
- With ChatGPT connected, online text translation covers 150 languages and variants on Apple devices and 151 on Android. The Android recording animation now follows input volume.

## Android publication

The [release tag](https://github.com/etcusr/kat-translator/releases/tag/android-v0.6.0) points to [28c5a2cb7ad8f879e80369c90e6c32dfacfe0e14](https://github.com/etcusr/kat-translator/commit/28c5a2cb7ad8f879e80369c90e6c32dfacfe0e14). [Download links and installation instructions](https://github.com/etcusr/kat-translator/commit/d656f5e0f50f06754320b555b1be1f0b2179788e) were updated separately. [GitHub Pages](https://github.com/etcusr/kat-translator/actions/runs/50584438169) deployed that change. Both buttons on the [live site](https://etcusr.github.io/kat-translator/) point to the [new APK](https://github.com/etcusr/kat-translator/releases/download/android-v0.6.0/kat-translator-0.6.0-arm64.apk). The release link leads to the notes and [checksum file](https://github.com/etcusr/kat-translator/releases/download/android-v0.6.0/SHA256SUMS).

The 546,483,332-byte APK targets ARM64 on Android 12 or later. Package identity, version code, v3 signing and alignment passed. The signer matched the official 0.5.1 APK. Both assets were downloaded in full without signing in. The files matched the local artifacts and the GitHub digests. The release includes the VoxNexus and Gemma notices. The package includes the license, NOTICE, Gemma terms and runtime license.

- APK SHA-256 `0d1ec4ae4080f828ea81b451d5105eea623e2a8e8ad65ea69da6d0e278565bb9`
- Signing certificate SHA-256 `76feea04bf5cb2728e5bdcae87a8d3f2c9a7852de621efea14c39b016187bf77`

## Apple verification

Xcode signed, exported and uploaded the supplied archives without rebuilding or changing their version numbers. Both uploads passed App Store Connect analysis and processing. The following SHA-256 values identify the **local exports**.

| Signed export | SHA-256 |
|---|---|
| Kat-1.5.0-87.ipa | `fde91e3f90b91e0b364e81509790774039910d7a2bb7dd1e014b8ccec638443c` |
| Kat-1.5.0-96.pkg | `7d3aa3176225d47b465f1df77c7060ec7098add0ff711fd54ae74e339ec4624a` |

- Verified signatures, entitlements, bundled VoxNexus, notices, the two iOS extensions, the Mac selection service and privacy manifests (nine for iOS, seven for macOS).
- Xcode reported missing debug symbols for 70 iOS and 104 Mac dependencies. Every warning was matched to a packaged binary. The app and extension symbols matched. Crash reports may lack detail inside those dependencies.
- Verified the descriptions, promotional text, release notes, keywords and review notes in App Store Connect for English (US), Russian, Spanish (Spain) and Turkish. Each locale retained five iPhone, eight iPhone Duo, five iPad and six Mac screenshots.

## Scope of testing

The publication checks included 21 tests on the public revision for license notices, documentation, privacy manifests and inference privacy. The earlier preparation run recorded 183 Android tests, five iPhone simulator scenarios, 56 Mac checks, 478 shared Apple tests and 80 project checks. The publication pass did not repeat those full suites, install on personal devices or send requests to a live ChatGPT account.
