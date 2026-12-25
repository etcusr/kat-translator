# Future work

**English** | [Русский](BACKLOG.ru.md)


## Adaptive Auto · 25 December 2026

- [ ] Implement the accepted [cross-platform adaptive model policy](AUTO_MODEL_SELECTION.md): Android ASR first, then Apple and Windows; expand language/task coverage using measured evidence.
Deferred tasks, not completed changes or release promises.

## Source text preparation · 23 December 2026

- [ ] **Grammar and punctuation.** Optionally correct entered text before translation, preserving meaning, numbers, names and paragraph structure.
- [ ] **Light rephrasing.** A separate optional mode for awkward wording: make the text clearer and more natural without adding facts or changing tone unless requested.
- [ ] Preview the original and suggested revision; provide explicit apply/cancel and the option to translate the unmodified original. Both modes are off by default. Explore macOS (main window and Option+1 quick input), iOS and Android; evaluate local models, quality and latency independently. Keep text on-device in Offline mode and respect existing online consent. Planned work, not a release promise.


## Distribution and testing

[Android 0.5.0 and Apple 1.4.0 candidates](publication/kat-2026-12-16.md)

- [x] Publish the signed Android APK, update the download links and add 16 Android screenshots in four languages.
- [x] Export iOS and Mac App Store 1.4.0 packages locally.
- [ ] Complete [physical Android checks](android/DEFERRED_PARITY.md).
- [ ] Verify 1.4.0 store metadata and replace Apple screenshots when the new version ships.

## Conversation, translation and settings · 16 December 2026

Results and limitations in Russian ([local evidence summary](publication/kat-1.6.0-2026-12-23.md))

- [x] Retry a two-way turn with the other language on Apple. Check amounts, times, alphanumeric identifiers and negation in VoxNexus results. Group Android settings with expandable explanations.
- [x] Expose Conversation in Kat and exercise its handler on iPhone.
- [x] Sign and verify both Kat and Kat Acceptance with the Translation capability. Install the test build over Kat Acceptance on iPhone. The owner confirmed that Kat appears in the list of default translation apps on iPhone 17 Pro.
- [ ] Assign and test a physical Action button, including from the Lock Screen. Check system selection, first language pack, translation and replacement. Validate the App Store archive with a distribution profile.
- [x] Compare VoxNexus warnings on 24 held-out synthetic translations. The review found nine of twelve targeted errors, with two false alarms among twelve valid translations.
- [x] Preserve paragraphs in ordinary and Quick text translation ([local evidence summary](publication/kat-1.6.0-2026-12-23.md)): 14 real Vox and 2 Index outputs kept words and paragraph counts; iOS/Android UI and Android/Mac copy tested. Follow up on ambiguous boundaries with equal total sentence counts.
- [ ] Check written numbers, currencies paired with the wrong amounts and street names. Cover hours without minutes and idiomatic negatives. Validate any changes against fresh cases.

## Device checks and Android, 16 December 2026

Changes and device checks in Russian ([local evidence summary](publication/kat-1.6.0-2026-12-23.md))

- [x] Separate translation and speech workloads in iOS, macOS and Android setup. Show progress with tappable explanations. Cache measurements and respect manual choices.
- [x] Bring language pairs, explicit mode selection, consented transcript translation and private offline VoxNexus support to the Android development build. ChatGPT resolves direction and translates text or a captured image in one request.
- [x] Reuse an installed multilingual speech model on Android when swapping languages. Pixel 9 Pro checks ([local evidence summary](publication/kat-1.6.0-2026-12-23.md)) covered the swap button, the language lists, memory saving and both RU ↔ EN directions.
- [ ] Compare estimates with actual speed on multiple generations of iPhone and Android devices. Test the decision boundary, thermal pressure and transferred settings. Compare cold start, time to first audio and memory consumption.
- [x] On AOSP 36 emulators, check offline setup and retry ([local evidence summary](publication/kat-1.6.0-2026-12-23.md)) with no packages and offline translation with bundled VoxNexus after cancelling speech setup.
- [x] On a disconnected AOSP 36 emulator, check local HTTPS transfer recovery ([local evidence summary](publication/kat-1.6.0-2026-12-23.md)), confirmation, cancellation and retry after a simulated storage shortage.
- [x] Reuse explicit download confirmation ([local evidence summary](publication/kat-1.6.0-2026-12-23.md)) on unchanged unmetered connections. Keep metered approval separate and allow retries without notification permission.
- [x] Compare offline cold starts and memory saving ([local evidence summary](publication/kat-1.6.0-2026-12-23.md)) on an AOSP ARM64 emulator. Preserve the selected VoxNexus model and skip unnecessary preparation when memory saving is on.
- [x] Reopen Text through Android Recents after background process death ([local evidence summary](publication/kat-1.6.0-2026-12-23.md)). Retain the active Text tab and reference an available history entry without copying a draft.
- [x] Make Android switch labels actionable ([local evidence summary](publication/kat-1.6.0-2026-12-23.md)) for touch and keyboard input. Verify persisted choice and separate mobile data consent.
- [x] Android debug update 28 → 29 ([local evidence summary](publication/kat-1.6.0-2026-12-23.md)) on AOSP 36 ARM64 with a shared debug key. Two fixture packages, VoxNexus, EN → RU, history, retention settings and three permission denials survived. Translation and picker cancellation passed. Release signing and API 31–32 remain unchecked.
- [x] Clear imported audio without a transcript on Android ([local evidence summary](publication/kat-1.6.0-2026-12-23.md)). A synthetic WAV opened through the system picker with microphone access denied. Clearing it preserved the file and history. Speech recognition remains untested.
- [x] Incomplete device check on Android ([local evidence summary](publication/kat-1.6.0-2026-12-23.md)). AOSP 36 ARM64 lacked a usable GPU for the speed estimate. Check again retained language searches and selections. Later allowed offline EN → RU with VoxNexus.
- [x] Android gallery with camera access denied ([local evidence summary](publication/kat-1.6.0-2026-12-23.md)). AOSP 36 covered the system picker, two PNGs with columns, a 5° tilt, six ML Kit and VoxNexus blocks per image, cancellation and zoom. Preview label tests ([local evidence summary](publication/kat-1.6.0-2026-12-23.md)) covered single-line words, opaque source coverage and a short Arabic label.
- [x] Dense pages and PNG export ([local evidence summary](publication/kat-1.6.0-2026-12-23.md)). Two 16-word pages passed on an emulator. Checks covered source regions, translation, the final line, file edges and viewing the original.
- [x] Android photo text order ([local evidence summary](publication/kat-1.6.0-2026-12-23.md)). Each dense page showed 16 translations in the expected order. JVM cases used supplied boxes for a heading over two columns, a single column and Arabic text with numbers.
- [x] Retry photo selection on Android ([local evidence summary](publication/kat-1.6.0-2026-12-23.md)). On AOSP 36 the previous translation survived a truncated PNG and picker cancellation. Retry on the same screen produced a new result. A separate test covered an unavailable file.
- [x] Android photo history ([local evidence summary](publication/kat-1.6.0-2026-12-23.md)). On AOSP 36 a photo saved without text reopened after restart. Disabling the switch prevented new saves. Checks covered cancellation, deleting one entry and preserving the source files.
- [x] Android text and image limits ([local evidence summary](publication/kat-1.6.0-2026-12-23.md)). Verified both limit combinations, cleanup on closing Settings and restoration in fresh Activity instances. Age-based expiry was outside this check.
- [x] Manual two-column reading on Android ([local evidence summary](publication/kat-1.6.0-2026-12-23.md)). Verified 17 lines under one heading, return to standard order, retention after a failed replacement and reset for a new image.
- [ ] Validate an upgrade of the regular Android app, imports, microphone input, Bluetooth, camera, history, network loss and reconnection, accessibility and setup without staged packages.

## Apple recognition and two-way translation, 16 December 2026

Initial study ([local evidence summary](publication/kat-1.6.0-2026-12-23.md)) · Implementation and device results ([local evidence summary](publication/kat-1.6.0-2026-12-23.md)), in Russian.

- [x] Select recognition independently of translation. Preserve manual choices and offer two-way setup for text, images and speech.
- [x] Compare fixed and two-way latency on M1 Max and iPhone 17 Pro, including cancellation and long Whisper recognition.
- [ ] Test fresh setup on physical 4, 6 and 8 GB iPhones including low disk space and heat. Calibrate the 6 GB boundary with measurements.
- [ ] Extend coverage to short replies, noise and shared scripts. Test TinyASR buttons with separate packs and correction of a wrong detection after a completed translation.
- [ ] Exercise two-way online translation with a real account and images, history and retries after a network error.

## Kat · open work as of 14 December 2026

[Current behavior](KAT_DEVELOPMENT.md) · Changes and measurements in Russian ([local evidence summary](publication/kat-1.6.0-2026-12-23.md))

### Before public distribution

- [ ] **First sign-in without the Safari warning.** Confirm a Kat client with plan-based translation access and an exact HTTPS callback. Set up Associated Domains and the website association file. On a separate install with Lockdown Mode enabled test sign-in, cancellation, text, photo, relaunch, refresh and migration from the old registration. Preserve the active login on the primary phone. Reproduction ([local evidence summary](publication/kat-1.6.0-2026-12-23.md))
- [ ] **Model rights and delivery.** Review VoxNexus and Gemma terms for the chosen channel, attribution, NOTICE and access to corresponding TinyASR sources with exact versions and build scripts. Verify package acquisition on a clean install without a Hugging Face account or a Mac. [Licenses](LICENSING.md)
- [ ] **Network features.** Match disclosures about text, transcripts and whole images across the app, privacy policy and store materials. Test live sign-in and renewal on Mac and Android. Android stores permissions and supports explicit revocation. Test both on device across a restart.
- [ ] **Install and update.** Compare clean and upgraded installs on a physical 4–6 GB iPhone and ARM64 Android phone. Check proposed size, interruption, retry, low storage, offline startup and voice in both directions. Compare packages, settings, history and sign-in after updating. Plan to re-sign the current Kat Acceptance before 14 October 2027 Moscow time.

### Accuracy and latency

- [ ] **Lost meaning in VoxNexus.** Use held-out negations, numbers, addresses, terminals, times, units and names. Compare standard output with selective rechecking and record newly introduced errors and extra latency. Include native Vietnamese review. Keep guesses out of the source text. Examples ([local evidence summary](publication/kat-1.6.0-2026-12-23.md))
- [ ] **Speech while travelling.** Repeat RU ↔ VI with live speakers, accents and street noise. For Hội An and the 19:30 meeting compare speech, local transcript and final translation. Count recognition errors separately from meaning changes after translation.
- [ ] **First sound and heat.** Use matched phrases to measure cold and repeated launches, first audio buffer and audible onset. Check the fallback voice on room 407, Russian synthesis, battery and heat during a long conversation. Recheck Luna and Astra quality for EN → RU and weak-network latency on new data. Measurements ([local evidence summary](publication/kat-1.6.0-2026-12-23.md))
- [ ] **Long Index 9B recordings.** Before expanding the experiment, cover ordinary speech without repeats and partially repeated fields. Compare record completeness, numbers, dates, time and cancellation with splitting on and off. Current scope ([local evidence summary](publication/kat-1.6.0-2026-12-23.md))

### Usability

- [ ] **First screen.** Compare how easily people understand Faster and More accurate options with actual download sizes. Check in-place recovery without navigating Settings. Cover narrow screens, large text and recovery from memory pressure.
- [ ] **Mac images.** Test dense blocks, columns, paragraph-changing edits and export. Trace omissions through recognition, translation and overlay separately. The display switch already works.
- [ ] **Loading scenes.** Check frame pacing during a real download under load, backgrounding, cancellation and Reduce Motion on device. Interaction and story ideas ([local evidence summary](publication/kat-1.6.0-2026-12-23.md)) remain proposals.

### Choices outside the current plan

Paid OpenAI audio streaming, a required Mac for speech, switching to the ChatGPT app, a separate chat store and English/Mandarin-only VoxNexus recognition were set aside. Revisit these options if requirements or service capabilities change.

## Kat on Apple platforms · ideas for later review (15 December 2026)

These proposals have no target release. Evaluate them in this order. The first three should work independently of Siri AI.

1. **Translate selected text on iPhone and iPad.** Let people choose Kat as the [default translation app](https://developer.apple.com/documentation/translationuiprovider/preparing-your-app-to-be-the-default-translation-app) on iOS and iPadOS 18.4 or later. The two development builds include a signed `TranslationUIProvider`. Kat is visible in the iPhone system list. Verify invocation from a second app after choosing Kat. Show the translation in place. Offer replacement only when the host field allows it and the person confirms. Measure cold start, repeat latency and peak extension memory on an 8 GB device. If the model does not fit, test opening Kat with the selection intact.
2. **Shortcuts and the Action button.** Expose reusable actions through App Intents and [App Shortcuts](https://developer.apple.com/documentation/appintents/app-shortcuts). Try translating supplied text, swapping languages and reading the last translation aloud. Check cancellation, missing language packs and a locked device.
3. **Conversation controls on the Lock Screen.** Explore a separate [Live Activity](https://developer.apple.com/documentation/activitykit/displaying-live-data-with-live-activities) for the active language pair, pause, resume and stop. Keep the existing download indicator separate. Hide conversation text by default and verify that ending a session clears the controls.
4. **Siri AI on iPhone and Mac.** Expose selected actions with [`@AppIntent(.tool)`](https://developer.apple.com/documentation/appintents/bringing-custom-actions-and-content-to-siri). Try “Use Kat to translate this message into Vietnamese and read it aloud” with text supplied by a compatible app. Also test switching languages mid-conversation, requesting a quality profile and translating a shared document while preserving layout. In the background, mention Kat by name. When Kat is open or its Live Activity is active, test follow-up requests without the name. Use [`SKILL.md` in `Skills.skillsbundle`](https://developer.apple.com/documentation/appintents/orchestrating-complex-actions-with-app-skills) to guide clarifications and multi-step requests. Enforce permissions and action order in Kat.

### What to verify before a prototype

- **Models and privacy.** Reuse [Kat 1.3.1 model selection](publication/apple-1.3.1-2026-12-14.md) with VoxNexus, installed OPUS directions and Index 9B where supported. Index 2B was retired on Apple platforms. Keep translation local in Offline mode. [Siri may process the request in Private Cloud Compute](https://www.apple.com/legal/privacy/data/en/ask-siri-dictation/). Keep a direct path for text that must stay on the device.
- **Availability.** The [Siri AI Developer Preview](https://developer.apple.com/documentation/appintents/siri-ai-developer-preview) for custom actions requires a compatible Apple Intelligence device running 27.3 or later and a supported language and region. Test a development-signed build from Xcode or internal TestFlight. External TestFlight and App Store builds ignore the preview features. Recheck [languages](https://www.apple.com/ios/feature-availability/) and [regions](https://support.apple.com/en-us/127893) before scheduling work. Russian voice commands with Siri AI are currently unsupported. In the EU, Siri AI is available on eligible Macs and unavailable on iPhone.
- **Tests without a microphone.** Use [Siri Evaluations](https://developer.apple.com/documentation/sirievaluations) with scripted turns. Check action selection, exact text, target language, loaded skill and result. Repeat with paraphrases and missing parameters. Adding a `ToolIntent` makes the app’s App Shortcuts unavailable to Siri in the preview. Verify equivalent Siri actions and test the Action button separately.

Earlier project tasks follow. Their dates and status refer to the checks described there.

## Next release: screenshots, GitHub and App Store Connect


## iOS history: collapsible long text

Implemented in the iOS source on 22 December 2026. Simulator checks ([local evidence summary](publication/kat-1.6.0-2026-12-23.md)).

- [x] Show a shortened preview of long originals and translations in iPhone/iPad history. Add a clearly labelled tap action to expand the entry in place and collapse it again. Short entries should not have an unnecessary expand control.
- [x] Match the existing macOS history behaviour (`HistoryView.desktopEntry` and `HistoryPreview`) where appropriate. Keep full text in storage and in copy actions. Truncation is presentation only.
- [ ] Verify spoken VoiceOver navigation, focus after toggling an entry and scrolling on a physical device.

## Microphone activity during voice recording

Apple and Android display lime bars using the existing recording signal. Android reads the same recorder in `TranslatorState`, `MicrophoneActivity` and `RecordingButtonFace`. Physical device checks remain open.

- [x] Add a Voice Activity Indicator to the Voice recording interface on iOS, macOS and Android. Show input level and detected speech, with a clear quiet state; do not imply that recognition or translation has finished.
- [x] Animate the indicator in Kat’s visual style: lime accents on a dark surface and smooth responses to voice level, with a reduced-motion alternative.
- [x] Use the existing audio capture/VAD signal without starting a second microphone session. Keep Pause, Stop and Cancel accessible and support compact windows, VoiceOver and reduced motion.
- [x] Android checks without a microphone ([local evidence summary](publication/kat-1.6.0-2026-12-23.md)). AOSP 36 ARM64 covered silence, noise, quiet and normal synthetic speech, pause and resume, 320 dp at 200% text and animations off. Physical capture remains open.
- [ ] Check silence, normal/quiet speech, background noise, pause/resume and background/foreground transitions on devices. The indicator must not affect the recording, saved audio, phrase boundaries or battery/thermal behavior.

## Unified settings and model management

Apple navigation implemented on 22 October 2026: Quick setup and Models and voices share the first Settings group; models, recognition, OCR, voices and downloads have separate destinations. The original wizard stays directly accessible. [Design](design/apple-settings-2026-10-22.md).

- [x] Open Quick setup from the first Settings group on Android ([local evidence summary](publication/kat-1.6.0-2026-12-23.md)). Keep the Models shortcut and return to the caller.
- [x] Check Android setup labels and language search ([local evidence summary](publication/kat-1.6.0-2026-12-23.md)) on AOSP at 320 dp with 150% text. Other screens and physical devices still need coverage.
- [ ] Complete the other Android categories and terminology, including OCR and downloads. Keep Android controls and layout.
- [ ] The iOS Dynamic Type checks ([local evidence summary](publication/kat-1.6.0-2026-12-23.md)) cover Settings, Models and voices, and the screenshot picker label in four interface languages. English language and voice search, cancellation and return from Downloads ([local evidence summary](publication/kat-1.6.0-2026-12-23.md)) passed on iPhone and iPad. Check long localized labels in the remaining categories, package actions and compact desktop windows.
- [x] On iOS Simulator at accessibility text sizes, check cancellation before transfer ([local evidence summary](publication/kat-1.6.0-2026-12-23.md)), retry and verify that Vox stays absent or installed as expected.
- [x] On iOS Simulator, navigate while a download is active or paused ([local evidence summary](publication/kat-1.6.0-2026-12-23.md)). Retry after cancellation and after a dropped connection followed by HTTP 503. Resume a paused download at the right byte offset. The synthetic package was served on the same computer.
- [x] Compare OCR warnings with actual screen positions ([local evidence summary](publication/kat-1.6.0-2026-12-23.md)) on both iOS simulators in all four languages. Check the explanation after scrolling and button visibility inside the sheet.
- [x] Check Text recognition settings ([local evidence summary](publication/kat-1.6.0-2026-12-23.md)) at the largest text size in all four iOS interface languages, including access to the two download buttons and navigation back to the original language pair.
- [ ] Investigate why the audit flags visible text and the nine initial findings with no target. Check reading order, labels and activation with VoiceOver on hardware.
- [x] On iOS Simulator ([local evidence summary](publication/kat-1.6.0-2026-12-23.md)), check progress for a multi-file speech recognition package with a gzip part, cancel while active and paused, resume at the saved offset and verify installation. Check the installed card with large text in all four interface languages.
- [x] Pause one of two concurrent speech recognition packages on iOS Simulator ([local evidence summary](publication/kat-1.6.0-2026-12-23.md)). Check setup and direct submissions, sibling completion and an explicit resume after relaunch.
- [x] On iOS Simulator ([local evidence summary](publication/kat-1.6.0-2026-12-23.md)), compare a slow transfer, repeated disconnections without a response, returning from the background and manual pause. Confirm that the message clears when the transfer advances.
- [ ] Check switching networks, system suspension and download recovery on a physical device.

## Mac App Store AI copy after publication

- [ ] After the current macOS 1.0 review and publication, apply the prepared EN/RU/ES/TR AI descriptions, promotional text and keywords from `publication/2026-10-14/macos/` in App Store Connect. Description/keywords may require a new editable version; promotional text can be changed separately where allowed. Do not withdraw or edit the current Mac submission for this metadata task. iOS 1.0.1 and the public project page are updated separately.

## Mac system translation experiment

20 October 2026: [separate test application and measurements](benchmarks/mac-system-translation-2026-10-20/README.md), no production integration.

- [x] Accelerate automatic glossary in Mac lab with morphology and compact context: 6.78→1.97 s preparation, 24.37→20.14 s total; key term fixes retained on one input, remaining nuance differences documented. [Comparison](benchmarks/mac-fast-terms-2026-10-20/README.md).
- [x] Test source-only automatic glossary against current/manual modes on the same Mac image: 3 measured repeats each, 15 tests and real app bridge. Consistency improved, total 24.35 s vs 17.38/18.49 s; preparation included. [Evidence](benchmarks/mac-auto-terms-2026-10-20/README.md).
- [x] Evaluate unchanged fast expanded glossary on eight new synthetic texts/dialogues, seven unquoted: 48 successful requests, reproducible outputs, mixed quality and +3.19 s median paired full latency. [New corpus](benchmarks/mac-glossary-corpus-2026-10-20/README.md).
- [x] Keep the lab glossary optional; then add the tested fast expanded glossary to main Mac Settings as an off-by-default experimental RU→EN Index 9B option. Text/voice requests and complete OCR images have separate document dictionaries. [Local validation](benchmarks/mac-production-glossary-2026-10-20/README.md).
- [ ] Deferred, before broader rollout or enabling by default: reject ambiguous/incorrect glossary targets, reduce low-value preparation and test longer external documents, other directions and live dialogue turns without future context. The synthetic corpus exposed a terminology regression; it is not independent broad quality acceptance.
- [x] Compare Mac neighboring context and a shared document glossary on the same image: 4 modes ×3 measured repeats, separate lab. Hand-prepared glossary is best on this example; automatic extraction was deferred at that checkpoint; see the newer experiment above. Independent-corpus validation remains open. [Results](benchmarks/mac-context-terms-2026-10-20/README.md).
- [x] Fix Mac image progress resetting per OCR block: one scene-wide total, cache-aware monotonic progress, unchanged translation. Core and real OCR/Index regression checks pass. [Evidence](benchmarks/mac-production-residency-2026-10-20/image-progress.md).
- [x] Main Mac: resident translation model, configurable 5-minute default / 1–60-minute idle timer and Index 9B plain chunks, now enabled by default. Local validation only; no upload. [Evidence](benchmarks/mac-production-residency-2026-10-20/README.md).
- [x] Enable Mac Index 9B chunks by default across Text/Voice/Image; keep an ordinary off switch. Remove waiting video players/resources from all app targets. All platform builds and Mac runtime/UI checks pass; installed Mac updated with data preserved. [Evidence](benchmarks/mac-production-residency-2026-10-20/default-chunks.md).
- [x] Mac partial-translation UX: progress and cancellation above the workspace; intermediate text remains visible, without a processing overlay or GIF. Chunking remains optional; translation algorithm unchanged.
- [x] Build a separate Mac app with Apple lowLatency/highFidelity and Kat Index 2B/9B; verify both Kat worker bridges.
- [x] Compare 256 synthetic RU↔EN translations, retain startup/outlier data and manually inspect context, times and pronouns.
- [x] Profile 192 fresh 9B control requests and compare unchanged outputs; maximum 2.41 s. [Investigation](benchmarks/mac-mlx-latency-2026-10-20/README.md).
- [x] Remove repeated model loading in the separate Mac Lab using one resident worker, with a saved idle timer (default 5 minutes, Settings 1–60) and 32 matching regression translations.
- [x] Test 16 new long/context RU↔EN cases ×3: 48 successes, identical outputs, same-case spread ≤4.7%; manual review retains meaning losses. [Report](benchmarks/mac-long-context-2026-10-20/README.md).
- [x] Evaluate experimental whole/plain/context chunk modes in Mac Lab: 108 paired + 12 targeted requests. Experiment withdrawn; active app restored to whole-text translation with resident models and the existing timer. [Historical comparison](benchmarks/mac-chunk-context-2026-10-20/README.md).
- [ ] Further improve document entities and terminology in chunking: local context fixed cross-boundary gender/bank, but Marina became a hotel name. Total speedup is unproven; investigate context reuse without translating overlap repeatedly.
- [ ] Handle long-input/output budgets with context-preserving segmentation; the current 1536-input/2048-total-token limits caused explicit failures in two boundary probes. Preserve separate beds, overnight stays and other constraints in regression checks.
- [ ] Capture the historical 12.49 s inference outlier with contemporaneous system traces. It did not recur in the fresh controls; root cause remains unconfirmed.
- [ ] Evaluate held-out examples and phone performance before selecting/routing engines. Apple was much faster but made meaning errors; highFidelity did not establish use of a different model.


## Context-aware translation: latency and quality

Research started 20 October 2026; **no production change**. A standalone Mac probe completed 320 synthetic EN→RU translations and 64 memory-generation calls. Short source dialogue improved disambiguation; generating a separate summary before each short translation increased latency and sometimes invented facts. Small-model grammar and fidelity remain limiting. [Method, results and next experiments](benchmarks/context-translation-2026-10-20/README.md).

- [x] Compare current prompts, an instruction-only control, source dialogue, supplied memory and generated memory on the same native backend.
- [x] Include memory-generation cost and manually inspect failure cases rather than equating pattern checks with translation quality.
- [ ] Expand to independent dialogues, RU→EN and other languages; measure first complete sentence, full result, memory and thermal behavior on supported devices.
- [ ] Prototype bounded source-context selection with explicit speaker/session boundaries and corrections; evaluate state reuse without changing the translation.
- [ ] Compare any draft/verification approach against existing MTP2, including both models' memory and all inference costs.
- [ ] If compact-model quality remains insufficient, evaluate dialogue-focused distillation/fine-tuning with separate held-out examples.

Context routing, persistent memory, new decoding mechanisms and model training are proposals, not shipped features. Research does not change the builds submitted to App Review.

## Image translation: completeness, layout and speed

Omissions in complex images were reported on 18 October 2026. On 14 December Mac gained text and overlay selection ([local evidence summary](publication/kat-1.6.0-2026-12-23.md)). Completeness of the original example and export quality remain open.

The supplied Mac screenshots show two separate posts translated from Russian to English with Index-Translate 9B / MLX + MTP2. Some source lines are absent from the translated text; sentences become disconnected fragments. The right pane has excessive gaps and includes repeated channel headings and service metadata. In the exported image, some original lines remain untranslated, source text shows through overlays, and text sizes and coverage are inconsistent. The exact stage causing each omission is not yet established.

The displayed timings are OCR **33.17 s**, translation **12.14 s**, total **45.31 s**. These are observations from the owner's screenshot, not a new controlled benchmark.

Future investigation and acceptance:

- Trace OCR coverage, reading order, paragraph grouping, translation and export separately; establish where lines disappear.
- Preserve complete sentences and context inside each post while keeping independent posts separate. Handle quoted snippets, headings and service metadata deliberately.
- Make the text pane readable with consistent paragraph spacing; fit translated overlays without clipping, overlap or visible source text beneath them.
- Compare recognition and translation latency on the same inputs and settings without sacrificing text coverage or translation quality.
- Recheck the supplied source, exported image and interface together, plus additional multi-post and multi-column examples. Check all platforms' relevant image paths before claiming a cross-platform fix.

Earlier paragraph-layout checks remain evidence for their tested inputs; they do not establish quality on this new example. Private screenshots are retained locally outside Git; implementation is not part of the current iOS volume release.
