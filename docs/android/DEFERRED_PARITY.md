# Android follow-up after the Apple release

**English** | [Русский](DEFERRED_PARITY.ru.md)

**Deferred by the owner on 23 October 2026.** Android implementation, builds and device tests are outside the active Apple release. This is a source-based checkpoint at `c161eac`, not fresh Pixel acceptance. The declared Android version is 0.4.6 (21). Older `FEATURE_PARITY.md` and `IOS_INTERFACE_PARITY.md` are historical; use this list plus CURRENT_STATE when resuming.

| Area | Apple baseline | Android source checkpoint | Resume / acceptance |
|---|---|---|---|
| Settings and models | Categorized Settings, Models and voices together, Quick setup on the root, no standalone Models toolbar icon | `KatApp.kt` still has `toolbar.models`, separate models/voices routes and a long SettingsSheet | Decide the shared category map, implement with Android navigation conventions; check whole-row taps, Back, search and saved choices |
| Microphone activity | Translucent lime bars behind the recording button | `KatApp.kt` uses a full-width LinearProgressIndicator driven by `state.level` | Adapt the accepted visual; check real voice/silence, pause, reduced motion and no layout jumps |
| Recording/background | Stop/deferred processing survives background transitions; experimental phrases remain limited | `TranslatorState.background()` calls `discardRecording()` when recording | Decide the intended Android background policy; then test voice → background → return, recoverable audio and duplicate-free history. Do not claim parity now |
| Bulk cancellation | iOS Cancel all removes packages completed by the current batch as well as partials, preserving earlier installs | `PackageRepository.cancelAll()` selects busy/paused packages; no equivalent completed-batch rollback established | Add explicit batch ownership if parity is wanted; prove pre-existing packages survive and only current-batch files are removed |
| Speech recognition | Apple route/model catalog and experimental LocalAgreement path | Auto routing in `RecognitionRouting.kt`: RU GigaAM v3, EN Parakeet v2, others Whisper turbo Q8; own sentence/preview pipeline | Preserve intentional platform differences; compare frozen audio for omissions, additions and time-to-text, no assumed common engine |
| Translation runtimes | Modern Mac Index MLX/MTP2, OPUS GPU; iOS paths have their own constraints | Index Vulkan, OPUS INT8 CPU in `TranslatorState.translationRuntimeLabel` | Record exact model/backend/device for any comparison; do not copy Apple performance claims |
| History and long labels | Recent Apple history/reader and adaptive language row work | No fresh Android parity acceptance in this task | Test long RU names, text expansion, scrolling, copy/share and compact/wide layouts before deciding changes |
| Screenshots and release copy | Approved Apple EN/RU/ES/TR gallery; website published | New Android screenshot set not captured | Capture final Android UI on all four languages after changes; mark platform-specific features honestly |

## Resume procedure

1. Read this checkpoint, CURRENT_STATE and the latest handoffs; compare changes since `c161eac` rather than treating this table as permanent truth.
2. Inspect local dirty files before touching Android. At deferral two unrelated edits existed: `IndexTranslateProbe.kt` and `IndexEngine.kt`. They were neither changed nor committed by the Apple preparation task; preserve ownership and ask their author if an overlap is necessary.
3. Agree which visual differences should converge and which runtime/lifecycle differences are intentional. Do not blindly port iOS background APIs.
4. Run scoped tests and cooled Pixel acceptance, including in-place update retention of models/settings/history. Save version, source commit, device-independent evidence and remaining limitations.
5. Update this table and both living-language docs; prepare Android screenshots/release separately. No Android task is complete merely because Apple shipped.

Source anchors: `apps/android/app/src/main/java/org/openoffline/translator/android/{KatApp.kt,TranslatorState.kt}`, `packages/{RecognitionRouting.kt,PackageRepository.kt}`, `shared/apple/Settings/SettingsView.swift`; Apple evidence in `docs/publication/apple-settings-2026-10-22.md`, `microphone-activity-2026-10-22.md`, `apple-recording-image-fixes-2026-10-22.md`, `ios-download-checks-2026-10-22.json`.
