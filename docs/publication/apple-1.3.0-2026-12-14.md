# Kat 1.3.0 for Apple platforms · December 14, 2026

[Build instructions](apple-1.3.0-build.md) · [Release notes in four languages](apple-1.3.0-release-notes.json) · [Screenshots](https://etcusr.github.io/kat-translator/screenshots/) · [Privacy policy](https://etcusr.github.io/kat-translator/privacy/#en)

## iOS replacement

At 09:50 PST on December 14, Apple received **iOS and iPadOS 1.3.0 (80)** for review. We withdrew build 79 after confirming that Online mode could override a manual choice of Whisper with TinyASR. Build 80 respects the selected recognizer and prefers an available TinyASR engine for online voice only when speech recognition is set to Auto. The **Mac App Store 1.3.0 (83)** submission is unchanged. Both submissions showed **Waiting for Review** with automatic release after approval.

The regression test reproduced the override with the iOS 79 source. Each of the iOS 80 and Mac 83 checks covered 216 combinations of preferences and availability. On Mac, microphone translation stays local in all modes. A separate pipeline test switched from TinyASR to Whisper and passed the final transcript to a simulated online translator. These checks used test doubles without live sign-in or microphone input.

OfflineCore recorded 456 passes, three skips and no failures in 459 tests. The 37 Python checks passed. We verified the signed export, widget, privacy resources and unchanged model packs, then checked the saved listing text and the order of all 72 iOS and iPadOS screenshots across four languages. We also rechecked the Mac application and installer signatures, the four saved Mac listings and their 20 screenshots.

## Initial submissions

| Platform | Version | Time in California | App Store Connect | Previous version |
| --- | --- | --- | --- | --- |
| iOS and iPadOS | 1.3.0 (79) | 06:44 PST | Waiting for Review | 1.2.2 (78) |
| Mac App Store | 1.3.0 (83) | 07:47 PST | Waiting for Review | 1.2.1 (82) |

Apple received one item for each platform. Both versions are set to release automatically after approval. As of the second submission, both updates were awaiting review.

## User experience and privacy

- Offline remains the default. Auto and Online can send text, complete selected images and language choices to OpenAI with permission. On iPhone and iPad, Online needs separate permission to translate the final microphone transcript. Recorded audio stays on the device. Voice translation on Mac remains local.
- The App Store privacy disclosure now includes User ID, Other User Content and Photos or Videos for app functionality. On December 14 the iPhone and Mac pages in the US, Russia, Spain and Türkiye showed all seven data types and linked to the updated privacy policy.
- English, Russian, Spanish (Spain) and Turkish have updated subtitles, promotional text, descriptions, keywords and release notes. The review instructions cover offline use and optional sign-in separately.
- The 92 screenshots comprise 20 iPhone, 32 iPhone Duo, 20 iPad and 20 Mac images. Each Duo set includes three views of the inner display. The iOS simulator and Mac UI use prepared examples. The ChatGPT screen shows the step before sign-in.
- **Powered by VoxNexus**. The original VoxNexus MT 0.6B Q4_0 and OPUS Tiny packs use on-demand resources on iOS and ship inside the Mac app. The build carries model terms, notices and attribution. See [licensing](../LICENSING.md).

## Checks for the initial submissions

- Before submission, the saved App Store Connect pages were reloaded to check the build, listing text, screenshot order, review notes and automatic release setting in all four languages.
- Both local exports passed checks of signatures, version numbers, language resources, privacy declarations, notices and model hashes. The iOS widget uses the application version. Mac verification covered 143 native files and the sandbox entitlements of the helpers.
- The first two Mac uploads failed package validation. Xcode inherited restrictive file modes when creating the signature resource manifest and the embedded provisioning profile. A private copy of the archive kept the app bytes unchanged and restored read access to the manifest. Export with a 022 mask produced a package with all 84,044 installer entries accessible. Model bytes, application code and entitlements matched the earlier export. The packaging script now checks readability before export.
- OfflineCore ran 458 tests with 455 passes and three optional skips. Separate tests verified preview text against 44 local voice alphabets and installed 23 locally available archives from the 71-entry manifest. The private recording probe remained skipped.
- The original 37 packaging and regression tests passed. An additional run of 28 tests included the updated recording interruption fixture, camera export, inference privacy and store packaging. The sets overlap.
- A synthetic upgrade from the previous release retained all nine checked files across a change of container path. Three short offline translation samples using the Mac package matched the archive.
- Six iPhone simulator scenarios cancelled 12 Auto or Online permission prompts across four languages. Each preserved Offline, including after relaunch. The test did not sign in.

## Local export checksums

Xcode signs packages again when uploading. The hashes below identify local verification artifacts.

| Artifact | Bytes | SHA-256 |
| --- | ---: | --- |
| iOS IPA (80) | 460174673 | `6091bdb2536f4a715c8da0709bb9d0a8a2e92129b547cca69fb157f0c08d382c` |
| iOS IPA (79, withdrawn) | 460175334 | `f47b2c2929d2923ddeb2361a69bfd2b475af6ea61217779671c496fa898d3465` |
| Mac App Store PKG | 857983189 | `15f38fa9b2f37f2a1feb61b6fd448cb5aaa128ae2111c50962c6a3f292b2313a` |
| VoxNexus MT Q4_0 | 362850848 | `8e5bb02399d158d5d4ddf0f9a705115b60d8c2af4f301de43d2bcea7e2b9cd97` |
| OPUS Tiny | 35352200 | `e77457e8d0a34637988b4385443de0c16e3429076678c45d801b17d32d045211` |

## Limits

The upload logs reported missing debug symbols for bundled components (71 warnings on iOS and 142 on macOS). Crash reports for these components may have incomplete symbol names. The final candidates were not tested with a live ChatGPT account, a production App Store upgrade on a physical iPhone, or a fresh download through Apple’s on-demand delivery service. Dynamic sign-in can show a browser warning on the local callback. The iPad setup hint still mentions iPhone, and the Spanish and Turkish cancellation labels need copy edits.
