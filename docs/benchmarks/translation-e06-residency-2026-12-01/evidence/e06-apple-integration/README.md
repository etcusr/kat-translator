# E06 Apple integration — source freeze preparation

Status: implementation prepared; builds, tests, inference and device acceptance are not implied by this note. E05 baseline is local commit 68d1444b1bdad82b268d79bc53d5637223d59910. The prepatch manifest and copies are retained in this directory.

## Product scope

Only the Mac catalog-direction construction in RoutedTranslationBackend opts into directionCapacity: 2. The initializer defaults to one. The iOS direction path keeps its original single context, and native legacy Big remains single-context. PyTorch Big, E05 batch sizes/token budgets, Index/MLX, model files, signing and project source lists are unchanged.

OpusTranslationBackend.swift contains the queue-confined bounded store and the small locked pressure latch; no new source file/project entry is needed. The key is generation, canonical root, package ID, direction and SHA-256 of the existing nonempty bounded receipt. No new receipt schema/admission rule is introduced and model weights are not rehashed on a cache lookup. A replaced receipt cannot hit the previous entry. Existing package installation/removal validation remains responsible for complete artifact integrity.

A hit requires a completed prepare. The cache frees an inactive victim before opening a provisional context, so the bound includes preparation. Failed/cancelled preparation frees its provisional handle; a healthy unrelated entry survives when space allows. One request pins one context across all scalar parts or ready batches. Switching/unloading clears all contexts and advances the generation. The stopwatch starts before metadata/open and explicit prepare, preserving load cost in processingSeconds.

## Cancellation correction found in review

Moving active-flag registration onto the serial queue prevents another queued request from replacing the active flag. The first draft could, however, lose backend.cancel() before activation. The corrected owner snapshots a cancellation epoch before submission and atomically activates its local flag under the same lock. backend.cancel() advances the epoch and cancels the active flag; stale submissions are cancelled before validation/prepare/output. A subsequent submission receives the new epoch and can succeed. Task.cancel() remains local through the task cancellation handler.

The optional beforeRequestActivationForTesting initializer closure is nil in production and runs on the backend queue before activation. It enables deterministic pending-cancellation tests without timing assumptions. Tests block only the backend queue; submissions use detached work and XCTest waits asynchronously.

This cancellation/lifecycle correction is shared Apple code. iOS therefore must not be described as byte-unchanged; its capacity-one and scalar policies are preserved, while physical-device acceptance remains separate.

## Pressure and leases

A capacity-two Mac backend owns a DispatchSourceMemoryPressure observer. Its weak callback only records state/trim epoch and schedules a coalesced queue wakeup. It neither touches native handles nor calls cancel/unload. At safe queue checkpoints the active pin survives, the known inactive spare may be freed, and an owed idle trim runs after release. Sustained warning/critical uses effective capacity one without keeping idle contexts. Normal allows future on-demand capacity two but does not erase an unhandled warning or prefetch models.

Pressure retains the selected root, so a later request can load lazily. It does not change RetainedTranslationBackend's lease or loaded/selection state. Explicit unload and model switch use the existing queue/lease ordering. The observer remains available while unloaded and is cancelled on owner deinit. Injection tests establish this reaction only; actual OS event delivery and process memory behavior need their own evidence.

## Diagnostics contract

OpusTranslationBackend(directionCapacity: 1, recordCacheEvents: false, observeMemoryPressure: true, beforeRequestActivationForTesting: nil)

- await cacheDiagnostics() returns a queue-barrier Codable OpusCacheSnapshot.
- Counters exist even when event recording is off.
- creates counts successful explicit ot_opus_load handles; this is metadata/tokenizer creation.
- prepareCalls counts explicit Swift ot_opus_prepare_direction calls. prepareSuccesses requires success plus the post-prepare cancellation guard.
- Neither counter is the native implementation's hidden model-load count.
- cacheHits requires an already prepared entry. frees records completed native free calls; peakLiveContexts includes provisional contexts.
- Optional bounded events include create, prepare_begin, prepare_success/failure, cache_hit, pin, release, evict, free and pressure.
- systemPressureEvents and injectedPressureEvents are separate. injectMemoryPressureForTesting accepts OpusMemoryPressureState.normal/warning/critical.

Use recordCacheEvents:false in timing comparisons, snapshots outside each timed interval and request wall time around the awaited real translation. Functional tests can enable the full event record.

## Functional cases prepared for root

The existing OpusRoutingTests target now includes:

1. testDirectionLRURetainsPreparedOutputsAndNeverCreatesThirdContext — A,B,A,C,B at capacities one/two, output identity, no freed-handle reuse, free before third create.
2. testFailedPreparationDoesNotBecomeAHitOrDestroyUnrelatedWarmDirection.
3. testDirectionIdentityChangesCannotReuseStalePreparedWeights — root/package/direction/receipt/generation, plus marker reuse.
4. testPressureKeepsActiveOutputAndTrimsSpareThenIdleContextWithoutCancellation.
5. testCoalescedWarningThenNormalStillTrimsIdleCache.
6. testDirectionOwnerDefaultsAndPressureSubscriptionReleaseWithoutWeights.
7. testCatalogDirectionLeaseForwardsReadyAndUnloadsOnModelSwitch.
8. testPendingCancellationRejectsOutputAndAllowsTheNextSubmission — backend.cancel and Task.cancel, observable rejected output and successful subsequent request.

The original routing test remains. Root can select MacRuntimeTests/OpusRoutingTests in the isolated same-settings host. Existing RetainedTranslationTests cover lease/reload/expiry/cancelled-waiter behavior; they are not duplicated.

The separate OpusGPUIntegrationTests additions use real pinned direction weights to compare capacities, record whole-app memory, exercise pressure/cancellation/reuse and validate pending cancellation with no create/prepare. Their exact entry names/environment are recorded by the confirmation preparation. No PASS is claimed until root runs them sequentially.

## Frozen app filters

- MacRuntimeTests/OpusRoutingTests
- MacRuntimeTests/OpusGPUIntegrationTests/testRealDirectionResidencyMeasuredBlock
- MacRuntimeTests/OpusGPUIntegrationTests/testRealDirectionResidencyLifecycle
- MacRuntimeTests/OpusGPUIntegrationTests/testRealDirectionResidencyQueuedCancelRecovery

The measured entry runs only with the explicit E06 opt-in and per-process capacity/block settings prepared by the confirmation launcher. Cross-capacity parity and distinct app PIDs must be validated from completed XCTest results, not inferred from emitted JSON lines. Capacity one does not register a pressure observer: its zero systemPressureEvents is not an observation of absent OS pressure. The app memory samples have a target interval of 100 ms and do not claim a continuous per-request peak.
