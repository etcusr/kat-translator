# Apple submission and compatibility packages — 24 October 2026

## Status

- iOS **1.1.0 (74)**: archive upload succeeded; Apple processed the build; selected and submitted. App Store Connect shows **Waiting for Review**, submitted 24 October at 23:33 Europe/Moscow. Manual release remains selected. Submission is not approval or public release.
- Mac Store **1.1.0 (79)**: processing completed; selected and submitted **25 October at 00:23 Europe/Moscow**. The submission detail confirms **Waiting for Review** and exactly build79. Manual release is retained. The previous 1.0 (76) review was cancelled before replacement; no older build was resubmitted.
- Direct Mac **0.7.0 (69), macOS 15–26**: DMG/ZIP built, signed and dependency-audited. Kept local; not installed, notarized or tested on macOS 15–26.
- Additional history-content comparison was explicitly waived. This does not turn the bounded [previous upgrade evidence](apple-final-candidates-2026-10-23.md) into a full history-preservation pass. No application/container or models were deleted in this task. Installed iPhone74 and modern Mac69 were not replaced.

## Store materials

The approved repository source is `docs/publication/2026-10-22/`. Prepared upload folder: `dist/store/apple-1.1.0-submit-2026-10-24/` (ignored). All 40 selected screenshot source hashes were checked against the current gallery manifest before upload.

| Platform | Locales | Final screenshots per locale | Updated fields |
|---|---|---|---|
| iOS | EN/RU/ES/TR | 7: Text, Languages, Settings, Models and voices, Voices, Quick setup, Voice | Description, What's New, promotional text, reviewer notes; existing keywords matched and were retained |
| macOS | EN/RU/ES/TR | 3: Voice, Text, Languages | Description, prepared AI keywords and promotional text, reviewer notes |

iOS Camera/Image screenshots are excluded. Mac Quick setup previews are excluded. No titles/subtitles or shared App Information were changed. For Mac this remains the first public version: the form has no What's New field, so localized release notes remain in the repository and the English change summary is included in reviewer notes. iOS review notes describe continued-processing background downloads on supported iOS, the fallback limitation, pause/resume and current-batch cancellation. Both reviewer notes describe experimental phrase-mode limitations honestly.

All four locales on each platform were read back: description, keywords, promotional text and final screenshot counts matched. iOS What's New also matched. Mac version string, reviewer notes and manual release were confirmed after saving. Removing screenshot associations retained the originals in Apple's Asset Library. An accidentally uploaded older Turkish iOS Image screenshot was removed before final verification; final count is seven.

Apple does not allow creating a parallel version while the initial Mac version is In Review; [creating a new version requires Ready for Distribution](https://developer.apple.com/help/app-store-connect/update-your-app/create-a-new-version). The cancelled initial version was instead edited to 1.1.0. Further routine fixes should accumulate for the next release rather than withdrawing this submission again.

## Package verification

The four retained artifacts in [the previous candidate manifest](apple-final-candidates-2026-10-23.json) were rehashed before upload, with exact matches. Both upload exports completed successfully. Prebuilt-library dSYM warnings were nonfatal; symbol coverage for those libraries remains limited. No new Store or iOS source build was substituted during upload.

Compatibility packaging used `scripts/build-macos15-26.sh` after the thermal gate, serialized with other heavy tasks. The isolated project produced build69 with profile `macos15`, minimum macOS15.0, pinned MLX0.32.2 and Python3.11.17. No translation weights were downloaded; the existing model package is reused. The tracked modern project was not changed. The signed bundle audit covered **83 Mach-O files** with no external non-system dependencies/RPATHs, unresolved dependencies, non-arm64 binaries or libraries requiring a newer OS than the declared minimum. This validates packaging, not execution on an older physical OS.

[Sanitized package hashes and status](apple-store-submission-2026-10-24.json). Earlier modern/Store engine acceptance is historical and is not reported as a fresh run.

## Checks and remaining work

Fresh checks: 10 documentation/runtime-pin/archive regressions passed; local metadata validation passed for 8 localizations, 72 fields and 2 platform reviewer notes; whitespace check passed. Store state was checked through App Store Connect. No push, public app release or device installation was performed.

Remaining: await Apple review for both submitted versions and release manually when authorized. Older-OS runtime acceptance remains separate. Android is deferred and does not block this release.

Raw upload/build logs, before/after locale evidence and submission screenshots are retained in ignored `.build/apple-submit-2026-10-24/`. They are not public repository artifacts.

## Follow-up — 25 October

Live TestFlight showed build79 Ready to Submit. The saved 1.1.0 version had no attached build; 79 was selected and saved, added for review, then submitted. The final submission detail shows macOS App1.1.0 /1.1.0(79), Waiting for Review, submitted00:23 MSK. iOS remained Waiting for Review and was not edited. Screenshot: ignored `.build/apple-submit-2026-10-24/mac-submitted-2026-10-25.png`. The scheduled one-time check was paused after completion to prevent redundant follow-up. Documentation parity and metadata validation were rerun; no binary rebuild, installation or Git push.
