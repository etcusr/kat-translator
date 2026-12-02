# Apple optimization update — 2 December 2026

This is a release-preparation snapshot. The candidates are iOS **1.2.1 (76)** and Mac App Store **1.2.0 (80)**; the direct Mac version remains **0.7.0 (69)**.

## Store state

| Platform | Published version | New version | Current state |
|---|---|---|---|
| iOS/iPadOS | 1.2.0 (75), Ready for Distribution | 1.2.1, planned build 76 | Prepare for Submission; EN/RU/ES/TR notes saved |
| macOS App Store | 1.1.0 (79), Ready for Distribution | 1.2.0, planned build 80 | Prepare for Submission; EN/RU/ES/TR notes saved |

Manual release is retained. No fresh versioned archive, export or upload has completed, and neither new draft has been submitted for review. Published versions remain separate from these candidates. The eight saved release-note texts are preserved in [the locale JSON](apple-optimization-update-2026-12-02.release-notes.json).

## Shipping scope

- Modern Mac: verified MLX 0.32.5 runtime, bounded OPUS batching for already available Text/OCR segments, two prepared CT2 directions, and OPUS scalar RU↔EN beam3. Other scalar directions and ready batches retain beam5. Voice, Quick and audio import remain scalar.
- iOS: shared OPUS queued-cancellation handling. The existing iOS llama.cpp/Metal runtime, capacity-one direction route and sequential ready-input fallback remain selected. No iOS MLX, batching or new-model speed claim is made.
- Models, persistent identifiers and storage layout are unchanged. No general translation-quality improvement or whole-app memory saving is claimed. Stage-specific measurements must not be added together.

Implementation evidence: [MLX](../benchmarks/apple-mlx-integration-2026-12-02/README.md), [batching](../benchmarks/translation-e05-batch-2026-12-01/README.md), [direction retention and cancellation](../benchmarks/translation-e06-residency-2026-12-01/README.md), [scalar decoding](../benchmarks/translation-e09-decoding-2026-12-01/README.md).

## Version inputs

`apps/ios/Info.plist` records **1.2.1 / 76** and matches the isolated candidate's versioned bytes. Archive settings must explicitly use `MARKETING_VERSION=1.2.1` and `CURRENT_PROJECT_VERSION=76`; the exported app and DownloadActivityExtension must both be checked for those values. The shared iOS project file is not changed by this release-version update.

`apps/macos/Info.plist` stays **0.7.0 / 69** for direct distribution. The Store line uses a separate generated project and Info.plist overlay with **1.2.0 / 80**, the existing Store identity and sandbox profile. The existing Store archive script exposes these inputs as `KAT_MAC_STORE_VERSION=1.2.0` and `KAT_MAC_STORE_BUILD=80`; an isolated generated-project recipe must bind the equivalent explicit values. Record and verify the actual generated project and overlay alongside the archive. The direct Info.plist is not a Store version source by itself.

## Checks and unresolved gates

Store Index and OPUS import and model component checks passed when launched through the actual sandbox parent: four separate executions, each with exactly one passed test, zero failures and zero skips. Their receipt status is `passed_component_via_sandbox_parent`. These checks cover component execution through the sandbox parent; they do not establish complete Store application or release acceptance.

The first owned update fixture passed its seed phase and failed verification before the file-preservation comparison. Its launch arguments overrode the saved model selection. A subsequent read-only comparison found all 23 tracked preference keys identical to the baseline on disk. That observation does not turn the failed update test into a pass. The original failure and separate temporary-recording cleanup error are retained. The old round’s explicit cleanup subsequently passed (`passed_frozen_update_fixture_checks`, exit 0, no further cleanup required). This restores the declared disposable-domain preferences and retains data/history/models; it does not change the failed verification into a pass. At this checkpoint, the fresh corrected round’s before-build has passed and its after-build is running. Its seed, verify, rollback and cleanup results remain unaccepted until actually executed. The first iOS 1.2.1 (76) archive exited 65 because the vendored Python build script reported an ambiguous redirect for an output path containing spaces. Source and dependency inputs were unchanged before and after that failed attempt. A separate attempt is archiving the same source from a path without spaces; signing settings and product code were not changed. The latest dependency inventory checks passed for 31,961 Mac entries and 1,484 iOS entries. No successful archive/export/upload is claimed.

E11 is **not complete**. Applicable actual OS/UI, long-session, microphone/audible-output and physical-iPhone checks remain separate. Research hosts, generic builds and signature checks do not prove a production data-preserving update.

Before submission: finish applicable candidate acceptance, create and validate versioned archives/exports using existing signing settings, verify app/extension versions and resources, upload, wait for Apple processing, select the matching builds and submit each platform independently. Upload, review and public release are separate outcomes.


## Retained check receipts

Private receipt files remain preserved locally; these SHA-256 values bind the observations above without publishing local paths or account/device metadata. This table is an audit reference, not a publicly downloadable evidence bundle.

| Check | Receipt SHA-256 |
|---|---|
| Store Index imports | `c1cb996897e915956f54f34e92109038b6b540e98317dcfd7ef23810a8484a7f` |
| Store OPUS imports | `64bb9ff21834a36105e633d20830f01ba4073390987ef90d9c5edaab37524abd` |
| Store Index model | `9c6b5b3f1487ff8839187eaa99f3e9d99fe7e5229b5e51050187c37fa69372ed` |
| Store OPUS model | `e79ad50509b2fba6f91717576ea37623b182128839a2e7c64cb637cd1472e1b2` |
| Original fixture cleanup | `b82f3793f0ada1ddd0160393a6fa704e7a11de9307d00d6e7ab728102f6cf742` |
