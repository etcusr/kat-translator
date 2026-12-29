# Kat translator architecture

**English** | [Русский](ARCHITECTURE.ru.md)

**iOS dictation and chat replies.** The signed Kat-chat template checks `ChatKeyboardVisible`. Without a keyboard it passes the original screenshot to `QuickScreenTranslation`. On iOS 26+ `ChatRecordReply` uses `AudioRecordingIntent` and a timer-only Live Activity during recording. `AudioQueueCapture` feeds a `RecordingSink`. Kat-chat and Kat-RU audio import share a ten-minute limit. `ChatDraftSnippet` displays provisional Russian text from the latest eight seconds. After Stop, Kat recognizes the complete clip and calls `ChatTranslateReply`. `ChatReplyView` shows the original and translation in separate rows. `requestChoice` returns the complete selected text. Only a failure to start falls back to Record Audio → `ChatRecordedReply`. Cancellation ends the workflow. The app’s audio background mode is enabled only in the chat build. The separate Kat-RU still runs Record Audio → `RussianDictation`. The shared selector respects an explicit model. Automatic tries TinyASR East then Whisper on CPU. Shortcuts copies the result locally for two minutes. No keyboard extension or automatic send.

**Android keyboard · 0.8.2 (42).** `KatInputMethodService` owns the input session. `KatLayouts` stores the enabled layout order and current choice. `KatKeyboardView` handles space bar swipes and opens the picker on long press. The gear opens keyboard settings. System haptics are enabled by default and can be turned off in Kat.

`KatImeDictation` limits keyboard recording to ten minutes using elapsed time and sample count. The regular app recorder keeps its 30-minute maximum.

`KatImeEngine` uses the selected recognizer and installed translation models. The dictation language and offline translation pair are independent of the layout. The keyboard uses Kat’s language pair by default. The Android on-device recognizer returns only the final transcript. For typed text, the preview shows the original and translation. Tapping **Replace** or the translation confirms the edit. [0.8.0 checks](android/benchmarks/2026-12-28-keyboard.md) · [0.8.1 checks](android/benchmarks/2026-12-28-keyboard-081.md) (Russian).

**iOS selection translation.** The system presents `KatTranslationProvider` in a separate process. The SwiftUI view reads the observable `TranslationUIProviderContext.inputText` each time the selection changes. The selected string identifies the view that owns language detection and the translation task. A new string discards the old result and its actions. Copy and Replace recheck the selection, and Replace also checks the host’s permission. The extension uses Apple Translation locally, without access to the main app’s account or model store.

**iOS system settings and shortcuts.** On iOS 18.4 or later with the provider embedded, the empty Text tab and the Settings list share a button that opens `UIApplication.openDefaultApplicationsSettingsURLString`. The app stores `systemTranslationOfferHandled` only after a decline or a successful handoff to Settings. Opening Settings does not confirm the current default. A failed handoff displays the manual path. The Settings row stays available. `ShortcutsLink` opens Kat actions. A signed template opens a system import card, while `shortcuts://open-shortcut` opens an existing shortcut without running it. On iOS 27.2 its card has an Edit button. iOS controls import confirmation and Action Button assignment.

**Accepted 25 December 2026:** [Adaptive Auto model selection](AUTO_MODEL_SELECTION.md) is the common hardware + real quality/speed policy for Android, iOS/iPadOS, macOS and Windows. Acceptance is platform-specific.
**Current quick translation and streaming.** MacIntegration owns the independent quick panel, explicit selection/service/region routes, voice state, cancellation and saved preferences. Translation draft events are separate from validated results; only completed validated text updates clipboard/history/speech. Offline structural whitespace survives preflight. Mobile quality switch uses an estimated device profile and ready model checks; the user can retain their manual model choice.

**Android photo labels.** `photoSpaces` divides free space between rows and limits width at the next column. `ZoomablePicture` fits the text to those limits. Original hides labels while preserving recognition results and zoom. For PNGs and newly archived photos, `renderPhoto` fits the font with `StaticLayout`. The live viewfinder still uses `TranslatorState.renderImage`. In the text sheet and its Copy action, `photoSheetText` reorders whole cells only for aligned pairs of short labels with a consistent source direction. OCR blocks, raw output and history keep their original order. When a picker URI cannot be accessed or decoded, `loadImage` shows localized guidance. Decoding completes before replacing the previous photo. With a heading above two separated columns of prose, `photoColumnText` offers a manual order for the text sheet and copy action only. The choice is scoped to the current photo.

**Android setup.** `TranslatorState.probeSamples` holds the last memory, translation and speech measurements for `DeviceCheck`. A partial retry leaves the previous model profile in place. Only a complete foreground run below the thermal threshold updates the cache. Both language filters live with the wizard draft while the lists are hidden.

**Android photos.** In `CameraWorkspace`, the existing `ZoomablePicture` fits between the controls in portrait and beside the actions in landscape. The live viewfinder still fills the workspace.

**Android audio without a transcript.** The Voice source panel in `TextPanel` enables Clear original for an empty transcript when there is a clip and both recording and processing have stopped. `TranslatorState.clear()` releases the in-memory clip and clears its error. The file and saved history stay intact.

**Android switches.** `ToggleRow` combines the label and state into one `Role.Switch` element at least 48 dp tall. The row owns the only handler and honors the enabled state supplied by the caller.

**Android Text task return.** MainActivity saves the Text tab flag, a matching translation ID and the amount review flag. TranslatorState checks the history preference and looks up that ID after retention cleanup. It restores the result direction without changing the selected pair. The reader uses live workspace content. A recreated process does not refill the editor from the launch intent.

**Android model loading.** Installed and verified assets are actionable regardless of native residency. With automatic preparation enabled, the active offline translation/voice route warms once per foreground or route generation when idle and memory/thermal headroom permits. Background or severe pressure releases native caches without removing packages. Disabled preparation or memory saving keeps first-request loading automatic; OCR/TTS load on use. A package that is genuinely missing opens the language setup for the selected pair, not a manual Prepare action. New downloads require consent. An interrupted, exact previously approved unmetered partial may resume in the foreground for up to 24 hours, after checking package identity, remaining bytes, storage and current network; manual pause/cancel/errors revoke the approval. Memory saving releases runtime/package leases after requests.

**Android history.** `RetentionEditor` clears focus on `ImeAction.Done`. Retention settings and cleanup keep their existing save points.

**Android download confirmation.** When a requested package needs network data, `rememberPackageDownload` checks the transport. `DownloadConfirmation` shows network settings while disconnected and cellular consent only for metered or uncertain-cost connections. The dialog follows connectivity changes, rechecks on tap and preserves pending IDs across activity recreation. Returning from the system panel never starts a transfer. The existing foreground service owns downloads.

`PackageDownloadRequest.reviewed` binds the press to the visible package list, upper bound and Android network identity. Stable unmetered Wi-Fi or Ethernet can start directly. A changed estimate, changed network or unspecified list shows the dialog. `PackageDownloads.startAll` rechecks the approved network after runtime release. A batch approved on unmetered access cannot use saved cellular consent. The UI, batch and worker check storage with a 128 MiB reserve, subtracting partial bytes and available space and rounding the shortfall up to decimal MB.

`DownloadNotificationOption` requests POST_NOTIFICATIONS only on a dedicated tap from API 33. Denying it leaves downloads available. The dataSync service still calls startForeground with its required notification.

**Android text and setup navigation.** `MainActivity` accepts plain text via SEND and PROCESS_TEXT and waits for an explicit translation request. `KatApp` decides once after package restoration whether an offline pair needs setup. Both Settings → Quick setup and Models reuse `LanguageSetupSheet`. `SheetNavigation` returns to the caller. Dismissing a nested wizard leaves pending first-run setup intact. The wizard measures localized stage names. While searching, it makes room for matches by hiding the idle download panel and uses `BringIntoViewRequester` for the first result.

MacIntegration.ScreenAccess separates the preflight, first request and Settings action. Only an explicit region command starts capture. A cancelled task ignores a late response. Importing a new image clears an outstanding screen notice.

Mac CameraModel uses ImageTextLayout.applyingEdits for overlay mapping. Save and Share use exportPNG to confirm an unmappable edit before handing off the original translation. Automatic history uses renderedPNG directly. An explicit bitmap context keeps PNG dimensions independent of the display scale.

The direct Mac guide calls MacIntegration.clipboardText() on explicit action. This cancels the pending selection before reading clipboard text. Disabled and conflicting shortcuts are omitted. Store builds retain Services. The selection guide and empty clipboard notice share the source editor’s accessibility label. An empty or whitespace-only clipboard produces a manual entry hint without starting a text request.

The Mac generator filters the apps/ios directory out of the source build phase. Shared Apple code belongs in shared/apple.

iOS Shortcuts and pronunciation ([local evidence summary](publication/kat-1.6.0-2026-12-23.md)) · The background action uses an authenticated IntentFile, Vision on CPU, the verified local VoxNexus pack without Metal and an isolated image session. Its PNG goes to the next action. No camera, photo export, history or network is needed for this path. The foreground actions and compatible file URLs use a single pending item, waiting for setup, an active scene and idle input. Shared screenshots open frozen and require separate approval before sending an image in Auto or Online. Shared audio follows the local file pipeline. A temporary copy survives decoding and is released on completion. Regular audio history preferences still apply.

The iOS style preference affects only requests captured in Online. Changing the preference never submits text or a screenshot. Pronunciation guides use local transforms and the bundled Thai frontend. Tapping a word or playing a passage slowly uses an available iOS voice separately from the normal speech and export pipeline.

Thai speech uses a shared dictionary in `shared/native/Wayu/wayu_frontend.py`. For an unfamiliar name matching `[A-Z][a-z]{3,24}`, Kat tries a conservative pronunciation. When the rule cannot handle a spelling or the model lacks a sound, Kat reads the Latin letters using Thai letter names. The original text stays intact. Names in arbitrary scripts may still be unsupported.

Wayu remains the Thai default. MakHam downloads independently as `makham-female.bin`. Before MakHam inference, `WayuSpeechRuntime.c` remaps three tone IDs in one pass (7 → 169, 172 → 170, 169 → 172). Wayu keeps its original IDs. Both engines return mono audio at 24 kHz. [Thai voices on iPhone and Pixel](benchmarks/thai-voices-2026-12-20/integration.md).

Apple setup and playback use `PackageDownloadCoordinator.selectedVoice`. Android uses `PackageVoiceDefaults.preferred` after the UI or download plan checks for an explicit choice. Without one, installed packages take priority, with Lessac preferred for English and Irina for Russian. Shared packages are counted once. Supertonic can start with one complete sentence in short replies. Android preloads Supertonic in the existing single-voice cache and shortens excess leading silence. Verification ([local evidence summary](publication/kat-1.6.0-2026-12-23.md)).

**[Mac selection translation](macos/README.md) · 17 December 2026.** The direct build registers ⌥1 through Carbon. On macOS 27.3, the initial request targets the source app. If no system sheet appears, Kat opens Settings once and waits up to 90 seconds. On return it checks the process, focus and permission before reading the current selection. For delayed browser selections Kat retries after 60 ms and again 120 ms later. The Mac App Store variant of build 92 receives selections through a macOS Service. Clipboard translation is a separate command.

[Android 0.5.0 and Apple 1.4.0 candidates](publication/kat-2026-12-16.md)

**Android 0.5.0.** Offline is the default. In Auto, voice stays local. Text and selected images can use ChatGPT and fall back to an installed model. With separate permission, Online can share the final microphone transcript. An online image request includes the entire image. Imported recordings and speech output remain local. Switching to Offline preserves consent. You can revoke it separately from signing out.

**Index conditional quality (Apple):** OfflineCore IndexQualityPreparation selects a whole-input RU/EN candidate before the existing splitter; actual prepared prefix/text/suffix and response reserve must fit. Apple retries clear the candidate before splitting. Active Mac glossary retains baseline. Internal preference indexConditionalQuality defaults true; false restores baseline without changing weights. No additional mandatory inference call; no changes to source/history storage. MLX4 2B and MTPLX are not selected. [Validation](benchmarks/index-quality-integration-2026-12-07/README.md).

**Mac package format (25 October):** direct builds now produce only a DMG and SHA-256 checksum file; ZIP packages are no longer generated. Four existing ZIPs were removed; their DMGs are retained and verified. Keep up to three latest releases per line; direct-download packages currently remain modern 68/69 and compatible macOS 15–26 builds 61/69. Mac App Store archives: 77/78/79; iOS: 73/74/75. Older binaries were removed; build logs were retained separately. The Mac App Store package and review are unchanged. ZIP mentions below describe historical checks.

**Voice scroll captions (25 October):** the iOS Voice viewport supplies a normalized-offset Boolean to the language picker; caption opacity/accessibility changes without modifying layout height or auto-reveal. Text and Mac retain their defaults. [Checks](publication/voice-caption-scroll-2026-10-25.md).

**iOS candidate packaging (25 October):** 1.2.0 (75) carries universal iPhone/iPad targets. Simulator presentation sources are isolated under ignored `.build`; they have a compile-time physical-device guard and are never the source of the signed archive. [Candidate evidence](publication/ios-1.2.0-2026-10-25/README.md).

## Universal iOS layout

The iOS app, download extension and test targets declare iPhone/iPad families (`1,2`), with all four orientations and no full-screen-only restriction. The same app bundle and model store serve iPhone, iPhone Duo and iPad. Text fields use their actual available width: at 840 points or more, original and translation sit side by side; narrower windows and accessibility text sizes retain a vertical layout. `AnyLayout` retains editor identity during these changes. No screen-model name is hard-coded into the shipping UI. Simulator profiles and acceptance limits are documented in the [runner guide](../scripts/simulator/README.md).

**Simulator validation:** dedicated iPhone 17 Pro UI runner uses CPU ASR/translation, APFS model clones and no physical-device container. Native Kat must be closed before simulator startup; shut down the simulator before Mac tests. Publication captures are separate from device performance acceptance. [Workflow](../scripts/simulator/README.md).

## Microphone activity

Apple microphone metering and background bars share the existing recording pipeline.

`RecordingSink` measures a read-only RMS display level from already converted PCM and uses `SpeechActivityDetector.isSpeechDetected` from the existing Silero VAD. A lock protects the latest snapshot; the recorder’s existing 100 ms timer polls it. Pause/stop/cancel reset it, and readings older than 350 ms expire. `MicrophoneActivityState` is observed only by the small indicator/status views; 25 recent level samples drive rounded background bars behind the opaque record button. These are loudness history, not frequency bands. Their fixed layout does not move controls; Reduce Motion fixes their height and disables interpolation. No new capture session, VAD model, inference, persistent key or audio mutation is introduced.

Android reads the RMS and timestamp from `PcmRecorder` every 100 ms. `MicrophoneActivity` stores the last 25 levels on the same −60 to −12 dBFS scale. Silence, a 350 ms gap, pause, stop or cancellation clears the history. `RecordingButtonFace` draws the history behind the active button and interpolates for 140 ms. Disabling animations fixes the bar height. The indicator never alters the recorded samples or speech detection.

On Android, `RecordingActions` uses a `FlowRow` and reserves the wider of the Pause and Resume labels. The `recordingButtonSemantics` modifier describes the active button to accessibility services. Speech detection requires the VAD flag. A loud input alone produces the sound state.

## Apple Settings navigation

`SettingsView` owns one navigation stack for iOS and macOS. `SettingsPage` maps package shortcuts and download URLs into a path through the Models and voices hub. `ModelsView` embeds translation, recognition or download categories; `OCRSettingsView` uses the existing camera/coordinator; `VoiceSettingsView` provides a language search and per-language detail. Views retain the same persisted keys and download objects. History pruning happens when Settings closes, not when a category is pushed. Camera settings dismissal rebinds the camera after model changes. No model migration or automatic download is introduced.

The iOS OCR audit ([local evidence summary](publication/kat-1.6.0-2026-12-23.md)) measures the part of the list below the navigation bar. It logs the explanation and button frames in points, keeps warnings without a target separate and runs the unfiltered clipping audit even when a row is only partly visible.

OCRSettingsView ([local evidence summary](publication/kat-1.6.0-2026-12-23.md)) passes its localized navigation title to `katSettingsList(title:)`. On iOS this uses the same two-line toolbar title as Models and voices at accessibility text sizes.

On iOS, RecognitionPackageRow ([local evidence summary](publication/kat-1.6.0-2026-12-23.md)) counts transferred files. RecognitionPackage builds the manifest and downloader descriptors from the same part sizes. The tinyasr gzip stays compressed in PackageStore. RecognitionPackages can stop a standalone transfer without discarding verified parts. Setup batches retain their own cancellation. Final integrity checks use an indeterminate indicator.

On iOS, pausing a recognition package ([local evidence summary](publication/kat-1.6.0-2026-12-23.md)) removes its ID from the running and saved recognition queue. The row reads each transfer’s actual phase because several packages can download while the monitor waits for one. The setup coordinator records the held files in `detachedSetupIDs` and omits the entire package on recovery. Batch ownership stays intact.

On iOS, `ModelsView` shows download status ([local evidence summary](publication/kat-1.6.0-2026-12-23.md)) for individual files, speech recognition packages and the model batch. While visible and active, `DownloadProgressNote` remembers the highest received byte count. After 30 seconds without an increase, the message appears. Replaying a prefix does not dismiss it. Monitoring stops on navigation away, while inactive or paused, and on receipt of all bytes. It does not change session settings, persisted state or permissions.

**Apple recording and image fixes (22 October; development iOS 1.0.1 (70), macOS 0.6.9 (65)):** stopping capture now survives backgrounding and retries deferred processing on stop completion, recognition idle and foreground recovery. Camera export uses completed translation blocks rather than a potentially stale preview, and cancelled photo imports release their temporary files. Mac Image progress keeps a stable height between preparation and translation blocks. Builds and focused regressions pass; the short microphone → background → return check produced original and translation. The longer experimental phrase test did **not** show text before Stop; further investigation was deferred by the owner. [Checks, device evidence and limits](publication/apple-recording-image-fixes-2026-10-22.md). No Store upload or push.

**Experimental Apple update (22 October):** phrase translation during recording remains in Settings → Experimental on iOS and macOS. The shared RU/EN/ES/TR description now explicitly describes partial text and possible recognition errors; the algorithm and saved preferences are unchanged. WhisperKit is not integrated. Mac **0.6.9 (62)** / `mac-2e41108d45ec2d69` is installed and launches normally, preserving its signing identity, all 1,647 model/package entries, 22 history entries and 105 preferences. iPhone **1.0.1 (67)** is retained without reinstalling. The iOS background-progress/scoped-cancellation fix is included in the source history; its system task is iOS 26+ only, with a limited URLSession/ActivityKit fallback. Mac project generation now excludes that iOS-only task. Store and compatibility builds remain unchanged; no Store upload/review. [Checks and remaining limits](publication/apple-experimental-2026-10-22.md).

**Voice preview quality (22 October, development iOS 1.0.1 (67)):** phrase recognition retains the preceding audio context and confirms every new word against consecutive hypotheses (LocalAgreement), rather than accepting only a repeated sentence ending. Old context can be aligned separately when Whisper revises it; published text is not replaced. The last unpublished tail is recognized with context after stop, with full-record verification still off in the device checks. On the same 71.57 s recording, the omitted introductory word and a false ending were corrected; inaccurate opening words and a broken clause near the end remain. This is experimental, not an error-free or whole-recording-equivalent result. Short VAD pauses trigger recognition; there are no fixed eight-second cuts. The existing original/translation panels and stop/pause controls remain visible during capture; fresh checks here use real-time file input, not a microphone UI test. [Algorithm, sources and measurements](publication/voice-streaming-quality-2026-10-22.md).

**iOS downloads (22 October, development 1.0.1 (59)):** user-started downloads use a system continued-processing task on iOS 26+, with one system progress indicator; URLSession/ActivityKit remains the fallback when unavailable. Physical iPhone tests confirmed continuous background updates and a system Stop that preserves resume data. **Cancel all** in Kat removes only completed and incomplete files belonging to the current bulk download, after confirmation; previously installed models/voices remain. The device cancellation check retained all 732 prior files (727 byte-identical; five verification receipts changed only file change-time fingerprints) and removed both the new voice and the system partial-download file. A 36.25 MB two-file Parakeet component download completed and verified in the background, including pause/resume and system-task completion. A separate 79.83 MB Denis voice + Parakeet component batch also completed in the background with exact file sizes. The long full-Index completion run was stopped at the owner’s request; subsequent tests use small files. [Implementation and checks](publication/ios-continued-download-2026-10-22.md). Store 1.0.1 (58) remains separate; no upload or submission.

**Mac signing (21 October):** direct Xcode builds and DMG/ZIP packaging now share certificate selection. They reuse the installed app’s certificate when its key is available and fail on a missing key or ambiguous selection; ad-hoc signing requires an explicit disposable-build override. The machine-specific identity lives in ignored `.build/macos-signing.xcconfig`, outside Git. Store signing is unchanged. [Repair and validation](macos/signing-repair-2026-10-21.md).

**Android recognition routing (21 October):** Auto uses GigaAM v3 for Russian, Parakeet v2 for English and Whisper large-v3-turbo Q8 for other supported languages. Preparation, live phrases, file import and full-record verification share this selection; missing weights require a download rather than switching to Parakeet v3 or Android system ASR. Explicit manual selections remain consistent across these paths. The Pixel uses Auto recognition and the existing Index 2B translation selection. [Validation](android/asr-routing-2026-10-21.md).

**iOS recording defaults:** Whisper date/time repair is enabled and automatic stop uses 3 seconds of silence when no saved preference exists. Explicit saved choices are preserved. macOS/Android defaults are unchanged.

**iOS native Whisper Q8 (20 October):** `models.json` keeps the F16 base descriptor for Mac/Android and adds an iOS `platformOverrides` entry for Q8. The generated Apple adapter selects Q8 with `#if os(iOS)` and retains `turboDefault` for legacy F16 callbacks. `ModelDescriptor.transferStorageKey` binds the old unscoped transfer directory/session specifically to F16; Q8 uses its own ID, receipt, transfer directory and session. No automatic F16 deletion/conversion or preference reset occurs. A first-run `LanguageSetup` derives the recommended ASR identity/size from the active platform descriptor. `VoiceStageControls` exposes the existing security-scoped `AudioFileImport` pipeline on iOS only while technical information is enabled; auto-speech follows the saved setting and input telemetry is `audio-file`. The Whisper build remains `WHISPER_COREML=OFF`, Metal enabled.

**Optional Mac terminology:** `MacTranslationOptions` reads `macExperimentalTranslationGlossary` (missing = false). The Mac UI and engine limit it to Index 9B RU→EN. `TranslationDocument` carries a fresh identity and complete source through routed/retained backends; image cache keys include that identity only when context is enabled. The embedded Python engine prepares the same morphology/short-context shortlist as the frozen lab, adds only matching terms to both token preflight and generation, and keeps at most one document glossary. Preparation uses the native request cancellation capsule and emits no partial JSON. Other backends use the default context overload. Three checksum-pinned pure-Python dependencies are bundled at build time; no runtime package installation or new model download. [Validation](benchmarks/mac-production-glossary-2026-10-20/README.md).

**iOS Store update, 20 October:** **1.0.1 (57)** was verified and uploaded, with progressive Index 9B Text/Voice output and improved download Live Activity updates. 144 repository checks and distribution-package validation passed; prior device retention/partial-text acceptance is documented separately. Build 57 is processed and selected for version 1.0.1 in App Store Connect, with saved AI descriptions and release notes in EN/RU/ES/TR. Review cancelled on 20 October for metadata revisions: Developer Rejected; build 57 retained, manual release unchanged. No new macOS Store upload; Mac metadata changes are deferred in BACKLOG. [Release evidence](publication/ios-store-update-2026-10-20.md).

**iOS partial presentation:** `AppModel` enables `ConversationPipeline.showsTranslationPartials` on iOS; the pipeline still gates it to Index 9B. `ConversationView` uses the same request-lifetime inline presentation as Mac for Text/Voice, suppresses the duplicate bottom Text action/progress, and reveals the result once on the first partial. Final/history fields remain separate. Camera and OPUS are unchanged. [Validation](publication/ios-partial-text-2026-10-20.md).

**Installed iPhone acceptance, 20 October:** development 1.0.1 (56) replaced Store 1.0 (55) in place using the same bundle identity and persistent storage. Existing Index/Whisper readiness and retained model/voice files were verified; Store-container access prevents a full pre/post hash comparison. A 492.7 MB OPUS download finished while Kat remained backgrounded, including the completion notification; percentage pauses remain. At this earlier build-56 checkpoint, waiting clips were removed while partial text remained Mac-only; build 57 above supersedes that UI state. [Evidence and limits](publication/ios-update-acceptance-2026-10-20.md).

**Download lifecycle and update retention:** `DownloadContinuedTask` owns a single iOS 26+ continued-processing request per active group, reports aggregate bytes, and reserves completion until verification/assembly finishes. A rejected request falls back to the custom Live Activity; system Stop/expiration pauses queues and transfers without deleting data. `DownloadLiveActivity.flush()` still drains through the caller's revision before the background URLSession completion handler returns. The short scene-phase allowance only publishes state; it does not replace continued execution. `DownloadBatch` persists the initially missing file IDs; confirmed Cancel all drains work, cancels system resume data and removes only these files and their newly assembled packages. Previously installed components stay protected, including shared parts. Model data remains under Application Support/OfflineTranslator; updates retain bundle identity, IDs, hashes, settings and history. [Validation](publication/ios-continued-download-2026-10-22.md).

ImageTranslationSession progress is scene-wide: the denominator is all source characters, part counts are OCR blocks, and backend chunk fractions are weighted within the active block. Cache hits count immediately; progress persists between requests and never rewinds within a scene. New scenes reset it; late callbacks remain guarded. OCR grouping and engine requests are unchanged.

**Mac translation residency and optional chunks:** `RoutedTranslationBackend` wraps Mac engines in `RetainedTranslationBackend`, whose serialized lease coordinates inference, selection changes and idle unload. The next request reloads the remembered selection. Default idle time is 300 seconds; `macTranslationIdleMinutes` persists 1–60 minutes. Explicit unload forgets selection; memory-saving mode remains authoritative. `macExperimentalTranslationChunks` defaults to true (explicit saved choices are retained) and selects the 128-source-token `TranslationChunks` planner only in Mac MLX/Index 9B. Conversation fields keep optional partial display separate from final/history text; callbacks are guarded by request identity. iOS does not instantiate the residency wrapper or expose these settings. [Validation](benchmarks/mac-production-residency-2026-10-20/README.md). On Mac, the active partial-display request uses a fixed progress/cancel row above the workspace, without the processing overlay or GIF. The request keeps this presentation through completion/cancellation; initial speech recognition and ordinary translation retain their existing presentation. Mac image sessions also project in-flight block text separately from completed/cache/history data; request and scene guards reject late callbacks. All app targets exclude archived waiting videos/posters/playlists; video player implementations are removed.

The iOS `DownloadActivityExtension` implements only an ActivityKit Live Activity for model downloads. `DownloadActivityBundle` registers `ModelDownloadActivity` using `ActivityConfiguration`; there is no timeline-based Home Screen/Lock Screen widget and no Widget Gallery entry is intended. `ModelDownloader.start` triggers the activity while the app is active, subject to system authorization. [Review diagnosis and verification limits](publication/ipad-widget-review-2026-10-19.md).

**iOS 1.0 (55) was verified and uploaded to App Store Connect** with the original-recording volume fix. The owner checked development 54 and reported that it appears correct; that was the installed build at the time (superseded by the update above). Signatures, IPA contents and 143 project checks passed. Apple processing and Store 55 installation through TestFlight are unconfirmed; the owner selects the App Review build. Local Store 53/54/55 distributions are retained. [Checks and upload](publication/ios-original-volume-2026-10-18.md).

**Development fix installed on iPhone 1.0 (54), `ios-ff3ccf9891771b76`:** quiet original microphone recordings on iOS/Mac now use separate bounded amplification when saved for playback/export/history. A supplied M4A improved from −44.75 to −16.13 dBFS RMS without duration loss or decoded clipping. Recognition input and TTS are unchanged. Core tests, signed iOS build, signature verification, installation and normal launch passed. The owner checked the installed development fix and reported that it appears correct; no independent fresh acoustic test is claimed. [Checks and limits](benchmarks/apple-original-level-2026-10-18/README.md).

Local DMG/ZIP packages are updated to **0.6.8 (61)** for macOS 27+ and separately macOS 15–26. Both include the current recognition/speech and Image fixes, including paragraphs and diagnostic timings. Extracted contents, signatures, checksums and library deployment limits passed verification. Keep at most three releases per line: modern 59/60/61, compatible 53/61 (only two exist). The corrected installed copy remains 0.6.7 (60). [Package checks](publication/mac-direct-2026-10-18.md).

**iOS 1.0 (54) and Mac App Store 1.0 (76)** were verified and uploaded to App Store Connect. They include recognition preparation before the microphone, recognition release on Text/Camera, and the off-by-default date/time correction setting. iPhone AudioQueue capture reduces first-buffer latency from about 1.40 to 0.28 seconds in development-device measurements. During-recording processing and prior streamed-speech fixes are preserved. Mac also reconstructs OCR paragraphs and shows recognition/translation timings when diagnostics is enabled. Signatures, entitlements, resources and all 143 project checks passed. Apple processing and TestFlight installation are not yet confirmed; the owner selects builds for App Review. [Verification and upload](publication/apple-capture-store-2026-10-18.md).

On Mac, Image mode reconstructs nearby OCR lines into paragraphs before translation and removes soft wraps/extra whitespace inside the translated text while retaining separate headings, paragraphs and list entries. With diagnostics enabled, the right pane shows recognition and translation times; explicit model loading is excluded and cached text has zero new translation time. iPhone live-camera grouping is unchanged. [Checks and limits](benchmarks/mac-image-paragraphs-2026-10-18/README.md).

iPhone `AudioRecorder` uses input-only `AudioQueueCapture` with native-rate interleaved Float32 PCM, three 2048-frame buffers, and the existing `RecordingSink`/`AudioNormalizer`/VAD path. Startup runs off the main thread and completes only after the first buffer is copied into the sink. The startup operation owns the queue until its continuation returns; generation cancellation pauses the sink immediately and disposes the queue afterwards. Stop disposes capture and deactivates only its own activated session. Pause/resume reuses the queue within that recording; idle capture is not retained. macOS keeps AVAudioEngine. [Measurements and checks](benchmarks/ios-microphone-start-2026-10-18/README.md).

Recognition residency follows the current input tab, independently of the mode attached to the last result. Voice preparation waits for the selected ASR before exposing the microphone; Text/Camera invalidate readiness immediately and release ASR after active native work drains. Selection generations prevent stale loads from publishing readiness. A late uncancellable load is released if the latest tab no longer needs it. Memory-saving Voice preparation loads ASR only and defers MT; memory pressure clears readiness and requires preparation again. Android caches Whisper, NeMo and Omnilingual through owned handles. System recognition prepares/checks its service, but OS-owned model residency cannot be controlled. Apple Camera retains its existing separate-translator/full-unload policy. Mac external text requests can wait through ASR preparation, then release it before translating.

Whisper date/time correction is controlled by the persisted `whisperDateTimeRepair` setting on iOS, macOS and Android. It defaults to false and is captured at the start of each recognition invocation. Disabled means one ordinary pass and unchanged raw output. Enabled allows a retry only for Russian clips up to 30 seconds with one plausible dotted/hyphenated time/day triple before a month. The retry suppresses digit tokens, disables timestamps and caps output at 256 tokens. Exact agreement on surrounding words, numbers and the ordinal day is required before replacing that sequence with `H:MM, D month`; failures retain the original, cancellation propagates. Android retries on the same cached context and its owning baseline/arm82/i8mm library. [Checks and limitations](benchmarks/date-setting-capture-2026-10-18/README.md).

Android Whisper adds `kat_whisper_i8mm` with distinct JNI names and a baseline HWCAP/HWCAP2 gate (FP16, dotprod, i8mm). Only the verified Q8 filename selects it; F16 and other models preserve ARMv8.2/baseline routing. `WhisperModelCache` binds every native handle to its owning backend and frees that owner before a replacement. Native setup prepares all three libraries; optional-load failures retain the existing fallbacks. No weight conversion, thread-count, context-window or decoder change. [Measured result and alternatives](android/benchmarks/2026-10-17-whisper-i8mm/README.md).

Android Piper now forwards native PCM callbacks to a single `SpeechStream`/`AudioTrack` session. The native final aggregate is checked against all callbacks and is never replayed automatically. The same normalized fragments form replay/export audio. Stop invalidates pending UI posts; finish drains all frames. Initial fragments are accumulated to at least 0.8 s (or the complete shorter utterance) to choose one bounded loudness gain for the whole stream. Playback starts with at least four seconds of ready PCM, or all of a completed shorter utterance, to cover short opening sentences.

`OfflineMedia` retains one selected Whisper context and one voice (Piper or Supertonic). Changes to the file path, size or modification time replace the handle. The voice may preload while translation runs. Opportunistic retention after processing requires at least 11.5 GB total RAM and available memory at least max(2 GB, twice Android's low-memory threshold), outside memory-saving mode. Explicit Voice preparation retains its selected ASR until capture, a tab change or memory pressure, even when opportunistic retention is disabled. It checks headroom between stages and every 15 seconds while idle/foreground, and releases models on backgrounding, explicit unload, package changes and close. Switching voice reloads the single voice slot. Speech starts after translation finishes. For short replies at speeds up to 1.25×, Supertonic can synthesize one complete sentence first. Each Supertonic segment still produces a full audio buffer. Recording preprocessing now defaults on while preserving saved choices, but still requires Index + Whisper; imported audio does not use it. Russian ordinal expansion now applies before Android Piper/MMS/Supertonic. [Implementation checks and measured limits](android/benchmarks/2026-10-17-streaming-cache/README.md).

**Previous upload, 17 October:** **iOS 1.0 (53) and Mac App Store 1.0 (71)** were built from the corrected sources, verified and uploaded to App Store Connect. They include complete streamed speech, exact whitespace handling to avoid replay, contextual Russian ordinals and Mac MLX partial output. Both packages contain the current 13 loading clips. Project validation: 143 PASS. Apple processing, TestFlight installation and build selection for review are not yet confirmed. [Checks and upload result](publication/apple-speech-store-2026-10-17.md).

The iPhone Index 9B runtime retains MTP with two draft tokens after the completed settings comparison; experimental MTP/draft-count/Q8-KV environment switches are absent. Mac Index 9B continues to use MLX with partial output. [Comparison](benchmarks/ios-mt-options-2026-10-17/README.md).

On iPhone, `RecordingPreviewProbe` has an opt-in `OT_SPEECH_CORRECTNESS_PROBE` mode that checks fixed long-sentence/ordinal fixtures and real routed Index 9B through the production voice and `SpeechPlayer`. It records actual playback completions and synthetic PCM without history writes or settings overrides; cleanup removes only its dedicated output directory. [Device procedure and evidence](benchmarks/iphone-speech-correctness-2026-10-17/README.md).

Apple `StreamedSpeechStart` tracks the exact consumed translation prefix and drains every `SpeechPreparation` fragment before scheduling a sentence. It invalidates pending speech after a prefix rewrite and rechecks cancellation after waiting for playback. Mac MLX streams cumulative accepted-token text through `kat_mlx_run_stream`; callback state is invalidated before the synchronous request returns. `RussianSpeechText` resolves ambiguous ordinal endings only with supported adjacent context (bare day-of-month forms retain their convention). Already-played speech cannot be retracted after a backend rewrites it. [Implementation checks and limits](benchmarks/apple-speech-correctness-2026-10-17/README.md).

Android also offers `whisper-large-v3-turbo-q8_0` as an explicit recognition package in `android-asr.json`. It shares F16’s Whisper backend, language aliases and unchanged greedy decoding/CPU selection. The package has pinned upstream size/hash verification. F16 remains available manually; current Auto routing uses Q8 outside Russian and English. [Variant comparison](android/benchmarks/2026-10-17-whisper-options/README.md).

Android Whisper ships two isolated JNI libraries: baseline `armv8-a` and optional `armv8.2-a+dotprod+fp16`. A baseline `kat_media` HWCAP check precedes loading the optimized library; unsupported CPUs or a library load failure retain baseline Whisper. Both accept the selected F16 or Q8 model with the same four threads, decoding parameters and cancellation patch. `setup-media.sh` builds both; Gradle packages the optimized library without adding a native link dependency. Apple runtimes and ASR Auto routing are unchanged.

VITS uses up to four online CPU threads on Android and Apple; Supertonic retains two. Android JNI returns text-free phase timings through `OfflineMedia.lastSpeechTiming`. Piper and Supertonic share a single cached voice slot on Android.

Android voice cards are always present with the original expanded. `TranslatorState.isTextPlaying` identifies the active card through observable playback ownership; its action stops playback before the processing-busy guard. `TextPanel` shows a stop cross during playback and a speaker otherwise.

Android `kat_media` links the shared `Privacy/InferencePrivacy.c` helper used by the speech runtime before voice creation.

The microphone defaults to tap to start / tap to stop on iOS, macOS and Android. A saved recording-mode choice is preserved; hold to record remains available in Settings. This source change requires a new build to reach installed apps.

Overall component map. Current versions and limitations: [CURRENT_STATE](CURRENT_STATE.md).

## Architecture and key entry points

| Area | Files/directories from the root | Purpose |
|---|---|---|
| iPhone entry point | `apps/ios/OfflineTranslatorApp.swift` | Launch, platform shell |
| Mac entry point | `apps/macos/KatMacApp.swift`, `MacPlatform.swift` | Lifecycle, menus/windows/hotkeys |
| Shared Apple orchestration | `shared/apple/Conversation/AppModel.swift` | App state, preparation, downloads and interaction with the pipeline |
| Pipeline | `shared/packages/OfflineCore/Sources/OfflineCore/ConversationPipeline.swift` | Voice/text, fields, stages, cancellation, results, playback/history |
| Core policies | same directory: `SessionController.swift`, `TranslationModel.swift`, `TranslationPrompt.swift`, `TranslationPreflight.swift` | Sessions, available models, prompt, budget/splitting |
| Apple MT router | `shared/apple/Translation/RoutedTranslationBackend.swift` | Chooses the real backend for the model/platform |
| Apple MT | `LlamaTranslationBackend.swift`, `VoxNexus.swift` | GGUF, Metal |
| Mac MLX | `apps/macos/MLXTranslationBackend.swift` | Index 9B |
| Native Index | `shared/native/TranslationRuntime/TranslationRuntime.cpp`, `IndexMTP.cpp` | C ABI, GGUF/llama.cpp, MTP |
| Mac Python | `shared/native/IndexMLX/index_mlx.py` | Index MLX |
| Apple ASR | `shared/apple/ASR`, `shared/packages/OfflineCore/Sources/OfflineCore/RecognitionCatalog.swift` | Whisper/Meta/Ultra and selection policy |
| Apple TTS/OCR | `shared/apple/Speech`, `shared/apple/Camera`, `shared/native/app` | Local voices, platform/OCR adapters |
| Apple history/settings | `shared/apple/History`, `shared/apple/Settings` | Shared screens and persistence |
| Mac integration | `apps/macos/MacIntegration.swift`, `MacGlobalHotkeys.swift`, `MacShortcuts.swift`, `HotkeySettingsView.swift`, `ScreenRegionCapture.swift` | Shortcuts, access requests, selections, Services, clipboard and screen regions |
| Android UI | `apps/android/app/src/main/java/org/openoffline/translator/android/KatApp.kt`, `MainActivity.kt` | Compose/workspaces/lifecycle |
| Android speech/OCR | same place: `SystemSpeechRecognizer.kt`, `OcrRouting.kt`, `MlKitOcr.kt`, `packages/RecognitionRouting.kt` | Engine choice and explicit source language |
| Android packages | same place: `packages/PackageRepository.kt`, `PackageDownloads.kt`, `PackageDownloadService.kt` | Integrity, lifecycle and downloads |
| Android engines | `apps/android/inference/src/main/java/org/openoffline/translator/inference` | IndexEngine, VoxEngine, OfflineMedia, audio |
| Android native | `apps/android/inference/src/main/cpp` | JNI, CMake, scoped Mali optimizations |
| Shared catalog | `assets/catalogs` | URL/revision/size/SHA, manifests, notices and platform capabilities |

## Windows text and voice

`TranslationModelRouting.ProbeTextAsync` gives both windows one detection result for local routing and setup. Explicit Online keeps server-side detection. `IndexCapability` separates hardware eligibility, benchmark qualification and headroom at load time. Each backend profile is read once per check.

Windows `ImageInput` normalizes JPEG orientation once. `OcrEngine` groups unpadded detector components and reuses the line tensor within one recognition job. `ImageTranslationResult` retains the raw order for local layout changes on the same image and language pair. `HistoryFileStore` streams the JSON archive and commits text, audio and image entries on a worker under its existing mutex. `DesktopPanels` discards stale searches and media loads when the page changes. [Checks](benchmarks/windows-images-2026-12-29/README.md).

`RecordingPackets` passes only the filled buffer range to Silero and clears buffers on return to the pool. `RecognitionPcm` writes at most 64 KiB at a time to TinyASR and NeMo. With input recording retention enabled, `HistoryFileStore.RecordVoiceAsync` writes a WAV header and PCM16 to a temporary file while computing the digest, then renames it. [Checks](benchmarks/windows-routing-2026-12-29/README.md).

The main and Alt+1 windows in `apps/windows/Kat.Desktop` keep the selected pair and the direction of a completed translation separate. `Kat.Core/TextLanguageDetector.cs` samples the original for fastText. VoxNexus and Index share paragraph, literal data and split rules in `VoxTranslator.cs`. Online translation uses `PlanWire.Paragraphs` for line layout and validates the final block count before accepting a result.

`LiveVoice`, `LongRecordingRecognition` and `NemoRecognizer` share `RecordingTranscript`. A forced audio cut allows deduplication against the immediately preceding clip only. Pauses and empty recognitions end that overlap. [Windows checks and limitations](benchmarks/windows-quality-2026-12-29/README.md).

## Contracts that must be preserved

- OPUS Tiny, Big and direction packages are retired. Saved OPUS selections return to Auto. On launch Kat removes installed OPUS packages and unfinished downloads. History, other models, audio and original import archives are preserved. An unsupported pair never enables network translation.
- Index uses a 2048 window / 1536 input; the preflight reserves room for the answer. Do not bring back the cancelled experiments with neighbouring context/window settings. Splitting the whole text into sentences can hurt both speed and meaning.
- Kat offers VoxNexus (31 languages, when bundled) and Index 9B (149 languages on Apple and 150 on Android). Auto recommends VoxNexus on every device when both languages are covered and the build includes it. Other offline pairs use Index 9B. Auto can keep using an installed Index when VoxNexus is missing. Manually selecting Index keeps it in use.
- ChatGPT text translation offers 150 languages and variants on Apple and 151 on Android. Balinese is online only. Ukrainian remains available on Android. Choose online mode explicitly and sign in to use it without downloading a translation model. Speech recognition, OCR and playback have separate coverage.
- Cancellation must reach native code and must not publish a stale result; a new request after cancellation must work. Unloading must not race with inference. Check the answer limit and the preservation of the full source audio separately.
- MT preparation and memory are controlled by the autoload/memory-saving settings. Do not confuse load time, ASR, translation, TTS, recording and playback.
- A finished translation must be saved regardless of TTS. Replaying audio does not require another MT pass; the original recording and synthesized speech are different entities.
- Retention settings are saved immediately; pruning is postponed until closing, so that intermediate editing of a number does not delete history.
- On Android, two-way translation constrains language detection to the chosen pair. Whisper can identify the speaker’s language. TinyASR offers two input buttons.
- Apple uses `TranslationLanguage.online` and `AutoTranslation.resolve`. Android uses `TranslationLanguages.choices`, `TranslatorState.resolveModel` and `PackageLanguageSetup.plan`. Voice recording retains its separate network consent.
- Android `kat_index` builds the CPU part of ggml with `GGML_CPU_ARM_ARCH=armv8.2-a+dotprod+fp16`. Do not enable i8mm without switching to runtime variant selection (absent on Tensor G1/G2, Snapdragon 865/888). `index_jni.cpp` refuses via HWCAP before starting ggml. Translation runs on Vulkan; CPU flags do not affect it.
- An installed-package cache does not replace the SHA/integrity path: changed files must be re-verified. Network errors, a missing package and missing support are shown explicitly.

## Models, environment and build dependencies

`model-store/downloads` is the shared cache; `blobs/sha256` stores some files by digest; `research` holds separate candidates. `Dependencies/downloads` is a compatibility link for older scripts. Models are not included in the APK and are not duplicated across platform directories. Copies in phone sandboxes are needed separately.

Catalogs: `models.json`, `voice-manifests.json`, `additional-voices.json`, `recognition-packages.json`, `android-asr.json`, `android-ocr.json`, `android-capabilities.json`, `index-mlx-package.json`, notices. `scripts/generate-model-catalog.py` generates the Apple adapter; Android uses the shared catalog through Gradle. Do not edit the generated adapter instead of the canonical JSON.

Pinned inputs: `Dependencies/runtime.lock.json`, `whisper.lock.json`, `android-runtime.lock.json`, `android-media.lock.json`, `index-mlx.lock.json`; Wayu has its own `shared/native/Wayu/dependencies.lock.json`. Current llama commit `d81235049384534c167caea52b85a694f6103d14`. Index and Whisper have different GGML ABIs; hidden symbols/separate libraries matter. Android patches are applied to a build copy, not to the shared vendor tree.

Mac runtime data of the direct build — `~/Library/Application Support/OfflineTranslator`, outside the replaceable `.app`; the sandboxed store build keeps its data in its own container. The export does not contain user history, recordings, signing keys or the environment. Personal signing settings live in the ignored `apps/ios/Config/Signing.local.xcconfig`; the Android SDK/toolchain is set by `scripts/android/env.sh`; the optional `local.properties` is excluded from Git.

### Mac MLX runtime profile boundary

`Dependencies/index-mlx.lock.json` separates the modern **0.32.5 / ABI v22** frozen inventory, the immutable **0.32.2 / ABI v21** compatibility base, and the derived `macos15` profile. `prepare-index-mlx.py` requires explicit `--profile`, `--source` and `--source-manifest`; it verifies the pinned full inventory before staged promotion and retains the previous destination. `prepare-macos15-runtime.py` derives only from `compatible_base`, overlays SHA-verified macOS 15 wheels and the two current worker sources, and preserves the pinned shaders. Its dependency inventory is independently pinned; worker bytes/SHA are checked against the repository sources.

`bundle-macos-runtimes.py` validates the selected profile before modifying the app bundle, then overlays the current production workers. Mac inference continues through embedded Python and the C bridge. These profiles do not alter iOS GGUF translation or the shared model package. Frozen runtime inputs are prerequisites; this pipeline is not a complete empty-machine bootstrap. See [preparation and current acceptance/signing limits](macos/README.md#verified-index-runtime-inputs).

**Research reproducibility after promotion:** `prepare_mlx_candidate.py` requires an explicit immutable 0.32.2 baseline and a fresh `--candidate-root`; metadata/ABI/full inventory and path boundaries are checked before mutations. Historical B0/B1 and production inputs are protected. GGUF `bench.py` has separate Index and Hy‑MT3 prompt profiles; Hy preserves strict UTF‑8/raw outputs and pinned control tokens. This research adapter does not add a model to the shipped catalog. [E02 method and limits](benchmarks/translation-e02-hymt3-2026-12-02/README.md).

## Practical commands

From the project root, with dependencies prepared. They are listed for continuing the work and **were not run as part of this documentation**.

```sh
# Check catalog sources
python3 scripts/generate-model-catalog.py --check
python3 scripts/android/generate-ui-catalog.py --check
# Swift unit tests
swift test --package-path shared/packages/OfflineCore --scratch-path .build/core
# iOS project and unsigned build
python3 scripts/generate-project.py
xcodebuild -project apps/ios/OfflineTranslator.xcodeproj -scheme OfflineTranslator \
  -configuration Release -destination 'generic/platform=iOS' \
  -derivedDataPath .build/DerivedData CODE_SIGNING_ALLOWED=NO build
# Mac — prepare runtime, project and build
bash scripts/build-macos-runtimes.sh
python3 scripts/generate-macos-project.py
xcodebuild -project apps/macos/KatTranslatorMac.xcodeproj -scheme KatTranslatorMac \
  -configuration Release -destination 'platform=macOS,arch=arm64' \
  -derivedDataPath .build/MacDerivedData ARCHS=arm64 ONLY_ACTIVE_ARCH=YES build
# Packaging; does not install the app
bash scripts/package-macos.sh
# Separate compatibility package; keeps the modern project
bash scripts/build-macos15-26.sh
# Mac App Store: separate store project in .build/macos-store-project, archive and export/upload
KAT_MAC_STORE_BUILD=<n> bash scripts/archive-macos-appstore.sh export
# Android — testDebugUnitTest, lintDebug, assembleDebug/AndroidTest
bash scripts/android/build.sh
```

Android toolchain: JDK 17, NDK 28.2.13676358, SDK 36, Gradle 9.4.1; exact SHA values are in the lock files. Preparation: `setup-tools.py`, `setup-vulkan-tools.py`, `setup-media.sh`, `setup-omnivoice.sh`, `setup-wayu.py` in `scripts/android`. They may download/build dependencies; read a script before running it. SDK/tools are local in `.build/android-tools`; the environment is set by `scripts/android/env.sh`.

Device suites: `scripts/android/test-parity.sh ui|contracts|media|downloads|transfers|camera|voice|cancel|recording|photo`; they require the app/test APKs and fixtures to be installed first. They control the Kat process and save/restore prefs; do not run them in parallel with another experiment. Functional checks run without thermal pauses, per the user's decision. Speed comparisons need controlled heating and identical inputs, beam, runtime and model; GPU timestamps themselves add overhead.

UI automated tests (check screens and choices, without starting model downloads):
- Android — `UiLayoutAuditTest` (androidTest);
- iOS — `testPanelScreensAlignLineStarts`;
- Mac — `testLanguageSetupAlignsLineStartsAndActions`.

Static checks: `scripts/validation/test_ui_typography.py`, `test_docs_app_parity.py`. Mac UI tests need Xcode in Accessibility and an Apple ID account in Xcode → Settings → Accounts; the iOS UI test runner needs the same account. Tests on Pixel, iPhone and Mac can run in parallel. Run Mac test builds from a DerivedData directory outside `~/Downloads` (see the [Mac README](macos/README.md#testing-notes)).

Installing on iPhone: `xcrun devicectl device install app --device <UDID> <.app>`; works over Wi-Fi too. The development profile used on 13.10 expires on 20.10 according to the check of the installed build; in that case "no longer available" was caused by the earlier profile expiring. The new development candidate with a different ID is signed with a profile valid until 14.10.2027; the old container is not migrated automatically. Check the expiry of each installed version. Before changing the ID, save and verify the data migration; do not delete the old app until verified. Service ASR/voice-transfer scripts address the new ID by default; pass `--bundle-id org.openoffline.translator.prototype` for the old one. Mac: `package-macos.sh` only packages an already built `.build/MacDerivedData/.../Release` — build first.

iOS privacy manifests of dependencies: `Dependencies/privacy/ios/`. After embedding the frameworks, the generator runs `scripts/install-ios-privacy-manifests.py`: it installs the framework declarations and re-signs, before the app is signed. Third-party vendor XCFrameworks are not changed. [Basis of the declarations](../Dependencies/privacy/ios/README.md). Python is used for the local Wayu: before packaging, `_ssl` and `_hashlib` containing OpenSSL are excluded; built-in hash functions are kept, model downloads and verification work through URLSession/CryptoKit. [Removal check and limits](publication/ios-openssl-removal-2026-10-14.md). [iPhone acceptance](publication/ios-openssl-device-2026-10-14.md): real HTTPS downloads with SHA-256, ASR→Auto→TTS and Thai Wayu without these modules passed. The iOS export declaration is set in `apps/ios/Info.plist`: `ITSAppUsesNonExemptEncryption` — Boolean false. [Basis and check](publication/ios-export-compliance-2026-10-14.md).

iOS tests: `apps/ios/tests/ui`. Mac: `apps/macos/tests/runtime`, UI tests inside the Mac tree. Swift tests: `shared/packages/OfflineCore/Tests/OfflineCoreTests`. Python diagnostics: `scripts/validation/test_*.py`. Large stress tests need to be enabled separately. Choose checks by the area of change first; do not run the whole tree without need.

## Interface localization

Apple uses `assets/bundled/Localizable.xcstrings` and `OfflineCore/L10n.swift`; iOS permission strings are in `apps/ios/Resources/InfoPlist.xcstrings`, macOS ones in `apps/macos/*.lproj/InfoPlist.strings`. RU/EN/ES/TR are supported, with an explicit choice in settings and the first supported system language; without a match — EN.

Android uses the same catalog plus extra strings in `assets/localization/android-ui.json`. `scripts/generate-android-ui-strings.py` creates `UiStringsEn.kt`, `UiStringsEs.kt`, `UiStringsTr.kt`; `--check` verifies synchronization. `UiStrings.kt` chooses the dictionary and substitutes parameters in a single pass, preserving percent signs in user text. Download notifications follow the saved interface language. User texts and model prompts do not pass through these dictionaries.

## Release resources — 14 October 2026

The new local App Store packages iOS 1.0 (50) / Mac 1.0 (69) contain 42 license documents and nine privacy manifests each. `scripts/install-sdk-privacy-manifests.py` adds separate resource bundles for static/repackaged SDKs and the Mac declarations; OfflineCore ships its own SwiftPM resource. Both installers finish before the app is signed; errors are not hidden by a shell phase.

`shared/native/app/Privacy/InferencePrivacy.c` sets `ORT_DISABLE_TELEMETRY=1` through `pthread_once` before the first ONNX/Sherpa call at all six OCR/Wayu/TTS/VAD/Omnilingual creation points. If setting the variable fails, the SDK is not started. The earlier API opt-out after CreateEnv is not enough for ONNX 1.30 ProcessInfo. The exported IPA/PKG and the state of the real provider were checked. App Privacy for third-party hosting is classified separately: the iOS app manifest and the Mac `Dependencies/privacy/macos/App.xcprivacy` reflect four categories of technical download data. Runtime SDK declarations stay separate and do not get these categories. The new app manifests are included in the verified IPA 50 / PKG 69, which replaced the earlier 49/68; [basis and answers](publication/model-download-privacy-2026-10-14.md). App Privacy was published according to the App Store Connect screenshot; at the time of that note [packages 50/69](publication/hosting-manifests-release-2026-10-14.md) were not uploaded yet. Upstream SDK signatures and Apple's server processing remain: [audit](publication/apple-privacy-sdk-2026-10-14.md).

The shared loading clips ship from `assets/bundled/LoadingAnimations` to all three platforms. The catalog contains 13 clips: two clips were removed; `cat-break` has the English caption CAT BREAK regardless of the UI language. The generator keeps the caption replacement when preparing again. [Resources and gallery](branding/loading-animations/README.md).

The Apple project generators include `assets/bundled/ThirdPartyNotices.txt`, assembled with SHA-256 checks by `scripts/assemble-ios-notices.py`. This was the initial set of iOS attributions; completeness of rights and corresponding sources is checked separately. [Contents and limits](publication/ios-release-preflight-2026-10-14.md).

## Mac store build checks (14.10)

The Mac App Store variant is built by `scripts/archive-macos-appstore.sh`: `generate-macos-project.py` with `KAT_MAC_STORE_PROJECT` creates the ignored project `.build/macos-store-project`, where the bundle ID `app.kattranslator`, the store Info.plist, `KatMacStore.entitlements` and the sandbox are set only on the app target. With `ENABLE_APP_SANDBOX=YES`, `bundle-macos-runtimes.py` signs the helpers with inherit, excludes `protoc` and OpenSSL/rustls, and removes separate signatures from SwiftPM resource bundles. [Mac README](macos/README.md) · [history of builds 61–66](publication/macos-appstore-build-2026-10-14.md).

The Store profile now uses source-built CPython 3.11.17 without `_ssl`, `_hashlib` or `_tkinter` (`scripts/prepare-macos-store-python.py`, pinned official source SHA-256). Direct Mac profiles retain python-build-standalone. Hashing remains available through standard-library implementations; downloads use the OS networking stack. The existing archive crypto guard remains mandatory. Offline Index/Wayu are validated against the packaged runtime before export acceptance.

`archive-macos-appstore.sh` reserves a separate directory for each attempt and stops on archive/log errors; an existing archive is never reused. Regressions are checked by `scripts/validation/test_macos_store_archive.py`. In `MacRuntimeTests`, the opt-in seeding/reset is guarded by the exact address of the store container and a check of the deletion result; ordinary tests use temporary fixtures. UI results are written to `KAT_RUNTIME_REPORT_DIR` or the app's temporary directory. [Check and limits](publication/release-check-fixes-2026-10-14.md).

## License resources

`scripts/assemble-ios-notices.py` assembles the SHA-256-verified source texts from `docs/licensing/2026-10-14/ios-notices` into the shared `assets/bundled/ThirdPartyNotices.txt`. The script name is historical: the resource is packaged into iOS, macOS and Android; Mac additions are marked separately. The shared Apple `PrivacyView` opens the list of documents offline. `scripts/validation/check_release_notices.py` compares the actual resource after build/export in an `.app`, IPA or APK. Having the file does not certify full dependency coverage; the limits are in the [kit review](licensing/2026-10-14/release-package-review.md).

Source kit: `scripts/collect-dependency-sources.py` downloads 614 pinned inputs per `docs/licensing/2026-10-14/dependency-sources.json` with SHA-256 checks; `--check` works offline. Large archives live in the ignored `dist/licensing`. `scripts/assemble-source-notices.py` reproduces the additions from the verified archives without extracting or executing code. Submodule paths, patches and the remaining limits of binary correspondence are in the [kit description](licensing/2026-10-14/source-kit.md).

## Runtime and network checks

`MacRuntimeTests` has the opt-in `KAT_NETWORK_EXPECTATION=allowed|denied`: a HEAD request to a catalog file is compared in an ordinary sandbox copy and in a copy without the network-client entitlement. `KAT_SPEECH_INTEGRATION=1` enables the full Thai Wayu, not only the frontend. The download test uses a unique ID and restores liveDownloadIDs on any outcome. `VoiceAutoRoutingIntegrationTests` checks repeated playback and records only the output type, sample rate and audio session state. The [run 50/69](publication/runtime-acceptance-2026-10-14.md) revealed an intermittent iPhone audio failure; these checks do not mean TestFlight acceptance or a full network trace.

### Audio session cleanup (14 October 2026)

SpeechPlayer and AudioRecorder deactivate the iOS session only after their own successful activation. SpeechPlayer observes interruptions and engine configuration changes, resolves pending playback with an error, removes observers before teardown and guards queued callbacks by engine identity. [Device regression evidence](publication/ios-playback-fix-2026-10-14.md).

### iPhone Metal residency and audio (17 October 2026)

Before any model loads, `OfflineTranslatorApp.init` sets `GGML_METAL_NO_RESIDENCY=1`. The pinned ggml runtime otherwise requests persistent Metal residency for its buffers, consuming the system wired-memory budget needed by CoreAudio. Models remain loaded and inference still uses Metal; the user’s memory-saving preference is unchanged. This iOS startup policy does not change the macOS or Android runtime. [Diagnosis and device checks](publication/ios-microphone-wired-memory-2026-10-17.md).

For iOS memory warnings, `AppModel.memoryWarning` first asks `ConversationPipeline.relieveMemoryPressure` to reclaim an inactive recognizer alongside a large translator. Recovery waits for an ASR/MT/playback boundary if work is active, coalesces pending warnings, and keeps the translator, results and readiness. Recognition readiness is cleared; preparation is required before the next microphone appears. The user preference is unchanged. The existing full-unload fallback remains for cases without a reclaimable recognizer and for the camera.

Release 1.0 (52) packages these changes with the increased-memory-limit entitlement. The distribution package and TestFlight acceptance are tracked separately in [the release report](publication/ios-store-build52-2026-10-17.md).

### Source kit and SDK reproducibility

`scripts/package-dependency-sources.py` creates verified source archives. [Historical SDK provenance](licensing/2026-10-14/publication-and-sdk.md).

Signing the input speech SDKs: `scripts/sign-verified-speech-sdks.py` verifies the archives and all source files, creates separate copies and signs them with Kat's distributor certificate. The signature is not presented as an upstream signature; the payload is not changed. Exact source commits and the embedded ONNX are described in `docs/licensing/2026-10-14/sdk-provenance.json`.
