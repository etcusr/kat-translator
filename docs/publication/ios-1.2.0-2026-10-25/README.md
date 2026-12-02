# iOS 1.2.0 (75) — iPad and Duo candidate

**English** | [Русский](README.ru.md)

**App Review, 25 October at 04:31 MSK:** iOS **1.2.0 (75)** is submitted and **Waiting for Review**. The version contains 28 iPad screenshots and release notes in EN/RU/ES/TR; existing iPhone assets and metadata are retained. Manual release remains selected. macOS was not changed. [Submission record](../ios-1.2.0-review-2026-10-25.md).

**Earlier upload, before submission above:** iOS **1.2.0 (75)** with the Voice caption fix was uploaded successfully at **04:05 MSK**. App Store Connect shows **Processing**; no new review was submitted and no metadata or screenshots were changed. The previous iOS 1.1.0 is now **Ready for Distribution**; macOS 1.1.0 remains **Waiting for Review**. Neither status was changed by this upload. [Upload record](../ios-1.2.0-upload-2026-10-25.md).

Initial preparation, before the separately authorized upload above, on 25 October 2026. No upload, App Store Connect edit, review replacement, website publication, push or physical-device installation is authorized by this preparation. Existing submitted iOS 1.1.0 (74) and macOS 1.1.0 (79) packages/reviews are retained.

**Later local revision, same unsubmitted build:** Voice now hides From/To captions while scrolled and restores them at the top without resizing language cards. The original screenshot-only workaround below is superseded by the [interface fix and checks](../voice-caption-scroll-2026-10-25.md). `artifact.json` identifies the corrected export; `artifact-initial.json` preserves the first export.

## Scope

The candidate includes universal iPhone/iPad app and extension targets, all interface orientations, and adaptive original/translation text columns from `156802f`. Marketing version is 1.2.0 and build number is 75, aligned between app and extension. The minimum remains iOS/iPadOS 18. Bundle identities, model/catalog hashes, model paths, settings and history logic are unchanged. Mac and Android sources are outside this release.

## Screenshots

Seven iPad Pro 13 screens in EN/RU/ES/TR: Voice, Text, Languages, Settings, Models and voices, Voices, Quick setup. Separate Russian Duo previews cover the same screens. Diagnostics and Camera screenshots are excluded. iPad PNGs are 2064×2752; Duo outer-display PNGs are 1398×2034, with no alpha and no pixel edits. These sizes follow [Apple screenshot specifications](https://developer.apple.com/help/app-store-connect/reference/app-information/screenshot-specifications).

Actual SwiftUI screens render prepared original/translation and ready-state controls in an isolated simulator source copy. No microphone, translation, speech synthesis or camera result is measured by these screenshots. This fixture is compile-time restricted to Simulator, is not the source of the Release archive and must not be distributed. The ordinary simulator app is restored afterward without uninstalling or deleting app data.

Local gallery and originals: `dist/store/ios-1.2.0-75-preview-v3/index.html` and `screenshots/`. SHA-256 evidence is in `screenshot-manifest.json`. Existing iPhone screenshots remain in the 1.1.0 presentation package; they were not recaptured or uploaded in this task.

Three additional Russian views show the manually unfolded Duo inner display: Voice, Text and Settings. XCTest exported 2006×2852 PNG rasters with orientation metadata (one pixel below the native dimensions); these are unmodified local previews, **not Store-ready inner-display assets**. The iPad and outer-display assets above keep their required dimensions.

Initial capture diagnosis (before the follow-up fix): the clipped green text reported above the language names was the “From language” / “To language” labels at a partially scrolled position. A fresh launch reproduced it; scrolling the voice viewport to the top revealed the complete labels. The gallery uses that top position. Shipping scroll behavior was not changed. Raw before/after captures are retained locally in `duo-inner/portrait-captures`; the directory name reflects the XCTest coordinate orientation, not the displayed screenshot orientation. XCTest app-frame orientation did not match the screen image, so the two width/orientation assertions were discarded as invalid harness assumptions. No repeated hinge or orientation-transition acceptance is claimed.

## Validation and remaining acceptance

Build/export and capture results are recorded in `release.json`. Raw local evidence stays under `.build/ipad-duo-presentation-2026-10-25` and `.build/ios-1.2.0-75`; signed artifacts stay under `dist/store/ios-1.2.0-75`.

The preceding [device-support checks](../ios-device-support-2026-10-25.md) exercise navigation and rotations, with limits explicitly recorded there. Screenshot tests are presentation checks. Simulator timing is not iPhone/iPad performance. Repeated Duo folding/window transitions, physical iPad memory/thermal behavior, camera/microphone and background transfers still need hardware acceptance. No new in-place device upgrade was performed, and no model/history preservation claim is inferred from archive success.

Localized short release notes are in `whats-new/`. Names, subtitles, keywords and descriptions already submitted for 1.1.0 are not changed. The separately authorized submission is recorded above; remaining hardware acceptance limitations still apply. macOS remains unchanged.

## Duo Store correction

The follow-up task adds 31 Duo Store assets: seven outer-display screenshots per EN/RU/ES/TR and three Russian unfolded views. The inner images are orientation-normalized and padded by one black pixel to the required dimensions; every original RGB pixel is preserved. See the [correction report](../ios-duo-store-2026-10-25.md) and [Store asset manifest](duo-store-manifest.json). The original preview files and their historical manifest remain unchanged.
