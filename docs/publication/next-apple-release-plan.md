# Next Apple release: presentation and publication plan

**English** | [Русский](next-apple-release-plan.ru.md)

**16 December 2026** · [Android 0.5.0 and Apple 1.4.0 candidates](kat-2026-12-16.md)

Android is distributed from GitHub. Apple 1.4.0 exports are available locally for review. Upload and App Store submission remain pending. The dated items below describe earlier releases.

**Resubmission, 25 October at 04:52 MSK:** iOS **1.2.0 (75)** is **Waiting for Review** again, now with Duo screenshots: 7 each in EN/ES/TR and 10 in RU, including three unfolded views. All 31 files processed; existing iPhone/iPad assets and metadata are retained. Release remains manual. macOS was not changed. [Report](ios-duo-store-2026-10-25.md).

**App Review, 25 October at 04:31 MSK:** iOS **1.2.0 (75)** is submitted and **Waiting for Review**. The version contains 28 iPad screenshots and release notes in EN/RU/ES/TR; existing iPhone assets and metadata are retained. Manual release remains selected. macOS was not changed. [Submission record](ios-1.2.0-review-2026-10-25.md).

**24 October authorization:** additional history-content comparison is explicitly skipped. Proceed with metadata/screenshots, build upload and App Review submission, plus the macOS 15–26 compatibility package. Keep this waiver distinct from a passed test.

**24–25 October:** iOS **1.1.0 (74)** uploaded, processed and submitted; App Store Connect confirms **Waiting for Review**. EN/RU/ES/TR descriptions, promotional text, release notes and seven iPhone screenshots per locale are synchronized; existing keywords, titles and subtitles retained. Mac **1.1.0 (79)** processed, selected and submitted on **25 October at 00:23 Europe/Moscow**; App Store Connect confirms **Waiting for Review**. Four localized descriptions, prepared AI keywords, promotional text and 12 screenshots are retained. Manual release remains selected. Compatible **0.7.0 (69), macOS 15–26** DMG/ZIP built and audited; not installed or tested on macOS 15. Additional history-content comparison was explicitly waived, not passed. [Report](apple-store-submission-2026-10-24.md).

**Scope, 23 October:** continue Apple only. Android implementation, screenshots and release are deferred and do not block Apple. The differences and resume criteria are recorded in [Android follow-up](../android/DEFERRED_PARITY.md).

**Historical progress, 23 October:** [local 1.1.0 preparation](2026-10-22/README.md): iOS archive/export, direct Mac packages, four-language copy, 28 iPhone screenshots and 12 full Mac window screenshots and 4 Quick setup previews, README/site gallery. No upload or review action. Mac Store 79 export now passes with a separate no-TLS Python runtime. Voice presentation scenes are ready in four languages. The target declares iPhone only; native iPad captures are outside this candidate. The website and owner-approved simulator demo with funk music are published; Android is deferred; candidate installation checks and remaining acceptance limits are recorded in [the final-candidate report](apple-final-candidates-2026-10-23.md). Keep the checklist below incomplete until its full criteria are met.

Requested on 22 October 2026. **Website published; iOS and Mac submitted, both Waiting for Review.** Public application release remains a separate step. Choose the new public versions when preparing the release; increasing only the build number is not a new public version.

**Remaining:** await Apple review for iOS74 and Mac79, then release manually when authorized. Both submissions are confirmed; no further upload is required. Android and native iPad captures are outside this release. Compatibility packaging is complete; older-OS runtime acceptance remains open.

## Following iOS update: iPad and iPhone Duo

Development support is tracked in the [25 October report](ios-device-support-2026-10-25.md); it is not in the current iOS74 review submission.

- [ ] Verify physical-device memory, recording, camera, background downloads and window/fold transitions; do not use simulator performance as device evidence.
- [x] Prepare localized iPad Store screenshots and update device-support copy for the later candidate. See the 1.2.0 report.
- [x] Increment iOS to 1.2.0 (75), archive/export the universal app and verify app/extension families.
- [ ] Verify in-place data retention on hardware; upload only when authorized.


## 1. Freeze the release scope

- [x] Review changes since the last published iOS and macOS versions separately. Include only features and fixes actually shipped on each platform; label experimental features honestly.
- [x] Update the repository documentation and product descriptions wherever behavior, supported features or limitations have changed. Keep English/Russian living documentation consistent and review store copy in EN/RU/ES/TR.
- [x] Select new marketing versions for iOS/macOS and unique build numbers; record the exact source commit and validated artifacts.

## 2. Refresh screenshots for every platform and language

- [ ] Capture the final interface on iOS/iPadOS, macOS and Android in all supported interface languages: English, Russian, Spanish and Turkish. Cover translation modes, Settings/Quick setup and Models and voices where available on that platform; do not imply unreleased parity.
- [x] Use consistent, representative examples and clean UI states. Exclude personal data, device identifiers, debug overlays and private recordings. Verify long labels, actual language, translation content and platform-specific layout.
- [x] Retain selected source screenshots and optimized presentation assets in a clearly indexed repository directory by platform/language. Record capture version and generation/editing steps. Avoid redundant large binaries.
- [x] Present a compact, attractive screenshot gallery on the GitHub repository front page (both README languages), with links to the full platform/language sets. Add the same approved assets to the GitHub-based project website.

## 3. Prepare App Store Connect

- [x] Replace iOS/macOS screenshots for each store localization and required device size, using the validated release UI.
- [x] Review descriptions and other metadata; update only where necessary and preserve deliberate keyword/title decisions unless separately revised.
- [x] Write concise general release notes for the new update, localized in EN/RU/ES/TR, with platform-specific differences where needed. Match the final shipped changes; do not describe planned work as released.
- [x] Create/select the new iOS/macOS public versions and upload their tested builds. Wait for processing, verify the selected build numbers, screenshots, metadata and release notes in each version.
- [ ] Check an in-place upgrade preserves existing models, voices, settings and history. Keep upload, review submission and public release as separate recorded steps; submit/release when authorized.

## 4. Record a short iOS demonstration

- [x] At the owner’s revised request, record navigation and actual translation in the simulator. The 33.5 s montage with funk music and poster are published; subtitles were removed at the owner’s request. [Checks](ios-demo-2026-10-23.md).
- [x] Use non-private sample text/audio. Keep actual app behavior and timing clear; label any cuts or accelerated sequences rather than implying instantaneous processing.
- [x] Export a compact web-compatible video with a poster image (subtitles removed at the owner’s request). Publish on the GitHub-based website and link/embed an appropriate preview from the repository README; keep the source/hosting location documented.

## 5. Redesign the project landing page

- [x] Redesign the GitHub Pages home page with a more distinctive composition, the Kat logo, and the app’s dark/charcoal and lime palette.
- [x] Show current screenshots of real translation workflows and a short playable video demonstrating navigation and core functions; connect this with the demonstration in section 4.
- [x] Keep download links, source code, support and privacy easy to find. Check mobile and desktop layout, contrast, loading size and all supported page languages.
- [x] Acceptance: approved visual preview with logo, screenshots and playable video, no private content, no misleading speed claims, and explicit authorization before publishing. Local preview implemented on 23 October: logo, dark/lime palette, EN/RU/ES/TR, switchable screenshots and responsive layouts. The owner approved the design and funk soundtrack; site and video are published and live checks passed. [Evidence](website-published-2026-10-23.md). [Checks](landing-preview-2026-10-23.md).

## Completion evidence

The release record should link the screenshot matrix/gallery, updated descriptions and release notes, source commit, uploaded build identifiers and processing/selection status. Video publication is a separate follow-up and must not be marked complete merely because screenshots or builds are ready.
