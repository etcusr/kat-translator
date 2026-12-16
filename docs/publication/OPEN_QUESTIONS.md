# Preparing Kat for the App Store

**English** | [Русский](OPEN_QUESTIONS.ru.md)

**16 December 2026** · [Android 0.5.0 and Apple 1.4.0 candidates](kat-2026-12-16.md)

Android is distributed from GitHub. Apple 1.4.0 exports are available locally for review. Upload and App Store submission remain pending. The dated items below describe earlier releases.

**App Review resubmission (19 October):** iOS **1.0 (55)** and macOS **1.0 (76)** are both **Waiting for Review**, confirmed in their submission pages. Checked iOS Device Preview/localizations and available Mac screenshot previews; sent the owner’s saved iOS clarification about Live Activity unchanged. Manual release remains selected. Apple’s decision and TestFlight acceptance remain pending. [Verification and submission](store-resubmission-2026-10-19.md).

**Earlier metadata update (19 October, before resubmission):** Mac was withdrawn from review; iOS **1.0 (55)** and Mac **1.0 (76)** are selected and both show Prepare for Submission. Corrected Mac copy and all four localized subtitles, saved the Live Activity clarification in iOS reviewer notes, uploaded four Turkish Mac screenshots and disabled Apple Vision Pro availability. Saved fields/builds/settings were verified; neither version was resubmitted. TestFlight acceptance and the iPad review question remain open. [Changes and verification](store-metadata-update-2026-10-19.md).

**Update, 19 October:** latest uploaded iOS package is **1.0 (55)** ([release checks](ios-original-volume-2026-10-18.md)). The supplied review message concerns **52** and reports a widget missing from the iPad gallery. The extension provides only a Live Activity, not a gallery widget. [Diagnosis and clarified reviewer notes](ipad-widget-review-2026-10-19.md); fresh iPad Live Activity testing and Apple clarification remain open. No additional iPad/Duo screenshots are required now for builds 52–55, in any RU/EN/ES/TR localization. Duo requirements start in April 2027. [Evidence and scope](screenshot-requirements-2026-10-19.md).

**iOS 1.0 (54) and Mac App Store 1.0 (76)** were verified and uploaded to App Store Connect. They include recognition preparation before the microphone, recognition release on Text/Camera, and the off-by-default date/time correction setting. iPhone AudioQueue capture reduces first-buffer latency from about 1.40 to 0.28 seconds in development-device measurements. During-recording processing and prior streamed-speech fixes are preserved. Mac also reconstructs OCR paragraphs and shows recognition/translation timings when diagnostics is enabled. Signatures, entitlements, resources and all 143 project checks passed. Mac 76 processing and selection are confirmed; iOS 55 supersedes 54 for review. TestFlight installation remains unconfirmed. [Verification and upload](apple-capture-store-2026-10-18.md).

**Previous upload, 17 October:** **iOS 1.0 (53) and Mac App Store 1.0 (71)** were built from the corrected sources, verified and uploaded to App Store Connect. They include complete streamed speech, exact whitespace handling to avoid replay, contextual Russian ordinals and Mac MLX partial output. Both packages contain the current 13 loading clips. Project validation: 143 PASS. Apple processing, TestFlight installation and build selection for review are not yet confirmed. [Checks and upload result](apple-speech-store-2026-10-17.md).

**Earlier package update, 17 October:** iOS1.0(52) was verified and uploaded with microphone/memory-pressure fixes and 13 loading clips. TestFlight acceptance is pending. Mac70 is unchanged and still contains the removed clip. [Release report](ios-store-build52-2026-10-17.md).

The 14 October release was **iOS 1.0 (51), Mac 1.0 (70)**. It includes the playback fix, current privacy manifests and 46 license documents. [Build, checks and upload result](signed-sdks-release-2026-10-14.md).

## Done

- App Privacy and the RU/EN policy are published; the questionnaire is confirmed by the owner's screenshot.
- Three speech XCFrameworks are signed with Kat's certificate and the signatures are verified. 51 source files matched the official archives before and after signing. This is a distributor signature, not the upstream vendor's.
- The mapping of the embedded Sherpa/ONNX identifiers to release sources was checked. A wrong Sherpa commit was corrected and the exact archive added. 615 source inputs are verified. An independent byte-for-byte rebuild of all dependencies is not a required stage of this queue and is not claimed as done.
- The audio session fix was verified on iPhone: 6 tests and 2 repeated scenarios PASS; Mac player PASS. [Details](ios-playback-fix-2026-10-14.md).
- RU/EN/ES/TR materials are ready; listings and screenshots were filled in according to the owner's message, and the primary listing language is English (U.S.). No need to fill them in again. Saved metadata was audited and corrected on 19 October; iOS 55 and Mac 76 are now selected. Turkish Mac screenshots were added.
- The free release, the Free Apps agreement and DSA non-trader status were confirmed by the owner earlier.

## Remaining for the release

1. **iOS55 and Mac76 were uploaded successfully.** Install iOS55 through TestFlight and run the full voice cycle. Upload does not establish TestFlight acceptance.
2. **Preview checks and resubmission are complete:** iOS 55 and Mac 76 are Waiting for Review. Await Apple’s decisions, then release manually after approval.
3. Check the iPhone microphone/permissions and the Mac system features through TestFlight; local checks do not replace this.
4. **The owner handles App Review.** The supplied Apple message flags the widget on iPad in build 52. The reviewer notes and the owner’s reply sent on 19 October clarify that this is a model-download Live Activity, not a gallery widget. If the finding concerns Live Activity behavior, obtain reproduction steps and verify on iPad. Adding a gallery widget is a separate feature. Both versions have been submitted; Apple’s response is pending.

Separate radio-off, background download and network observation checks were dropped from the queue by the owner's decision; they do not count as passed.

## Kept licensing remarks

The [list](../licensing/2026-10-14/publication-and-sdk.md) keeps the questions about model terms, voices/media and GPL/App Store. Signing the SDKs does not close these questions, but they are not turned into an endless technical rebuild. Voices, models and media were not removed unilaterally. The separately rebuilt Opus remains an experimental candidate; release 51/70 uses the previously verified runtime.

## Next compatibility improvement

Discuss and verify iPhone 13 Pro as the lower bound for the light OPUS mode; this is a preliminary guideline, not a confirmed acceptance of that model. Separately, limit heavy models by available memory with a clear explanation. The exact bound and implementation are not approved yet; this remains separate from the uploaded 54/76 packages.
