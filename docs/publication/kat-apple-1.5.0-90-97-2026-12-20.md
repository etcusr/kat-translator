# Kat 1.5.0 · Replacement Apple builds on 20 December 2026

**English** | [Русский](kat-apple-1.5.0-90-97-2026-12-20.ru.md)

| Platform | Initial submission | Replacement | App Review at 08:50 UTC |
|---|---|---|---|
| iPhone and iPad | 1.5.0 (87) | 1.5.0 (90) | Waiting for Review |
| Mac App Store | 1.5.0 (96) | 1.5.0 (97) | Waiting for Review |

Both submissions were opened separately in App Review to confirm build numbers and statuses. Apple recorded iOS and iPadOS at 08:42 UTC and macOS at 08:49 UTC. Both versions remain at 1.5.0. Each submission contains one build and uses automatic release to all users on approval. Existing ratings, pricing and availability were retained. See the [original submission report for builds 87 and 96](kat-1.5.0-2026-12-20.md).

## Changes

- MakHam is a second Thai voice available as a separate download of about 83 MB. Wayu remains the default. Kat reads more unfamiliar names in Latin script as words and retains letter and digit readings for codes.
- TinyASR handles short phrases with a 300 ms silent lead-in that adds no recording delay. Russian to Thai translation better preserves hotel names and check-in times.
- Supertonic reads long translations sentence by sentence at 1× and 1.25×. Thai playback can start sooner on supported mobile devices. The Kat menu bar icon on Mac is easier to see.
- Updated release notes in English, Russian, Spanish and Turkish, plus instructions for App Review. Retained descriptions, promotional text, keywords and screenshots.

## Verification

Compared 5,684 files against [GitHub commit f12a08d1068f4448879dad3b7086fd5864354731](https://github.com/etcusr/kat-translator/commit/f12a08d1068f4448879dad3b7086fd5864354731). Only the two CFBundleVersion values changed in the isolated source copy. Earlier iOS test builds used 88 and 89. These SHA-256 values identify the local Xcode exports.

| File | SHA-256 |
|---|---|
| Kat-1.5.0-90.ipa | `3f4179e88fd2d9aaf965d507cf20d65a8597df8af279fed87d349c696a4e07ba` |
| Kat-1.5.0-97.pkg | `5d02b980bea6ec6a5a22eb5fd4a6b4f253e54d24d3fff9861200a8b682723de1` |

- Checked build identifiers, distribution signatures, ARM64 architecture, entitlements, iOS extensions, the Mac selection service, VoxNexus and notices. Nine iOS and seven Mac privacy manifests matched the first submissions.
- OfflineCore passed 480 tests plus three with additional data covering 71 packages, 44 MMS phrases and a synthetic audio recording. Another 45 platform, catalog, licensing and privacy checks passed. Verified 850 localization entries.
- Downloaded and verified all 82,719,650 bytes of MakHam without authentication. Fourteen tests used the speech module from the IPA and ten used the module from the PKG. Checked 209 files of Mac bytecode against their sources. Separate checks ran Thai text preparation and a sample translation with Index 9B after verifying the eight model files.
- Xcode debug symbol warnings covered dependencies. Main app and extension symbols matched. Crash reports may lack detail inside third-party libraries.
- Diagnostic strings in both builds and Python files on Mac retain absolute build paths with the local account name. Future builds should remap paths at compile time.
- Engine checks ran on the host with resources from the signed packages. The publication pass did not install on personal devices, use a live microphone or send requests to ChatGPT. [Earlier iPhone and Pixel voice checks](../benchmarks/thai-voices-2026-12-20/integration.md) used separate test builds.
