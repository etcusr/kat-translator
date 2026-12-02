# Apple optimization update — 2 December 2026

This checkpoint records packaged candidates iOS **1.2.1 (76)** and Mac App Store **1.2.0 (80)**. The direct Mac version remains **0.7.0 (69)**. E11 and public release are not complete.

## Store state

| Platform | Published version | Candidate | Current observed state |
|---|---|---|---|
| iOS/iPadOS | 1.2.0 (75), Ready for Distribution | 1.2.1 (76) | Waiting for Review; one submitted item |
| macOS App Store | 1.1.0 (79), Ready for Distribution | 1.2.0 (80) | Waiting for Review; one submitted item |

The iOS build was selected, saved, added for review and submitted successfully: Waiting for Review, with one submitted item. The Mac build also completed processing, was selected as 1.2.0 (80), saved, added for review and submitted successfully. Both platforms show Waiting for Review, with one submitted item each. Neither update is recorded as publicly released. Manual release is retained. The eight saved EN/RU/ES/TR release-note texts remain in [the locale JSON](apple-optimization-update-2026-12-02.release-notes.json). Upload completion, Apple processing, build selection, submission and public release are separate states.

## Availability and age-rating settings

Mainland China was removed from the selected App Store territories: **175 → 174**. The earlier settings check showed **Processing to Not Available**; Apple indicates propagation within 24 hours. Hong Kong, Macao and Taiwan remain selected. The territory status was not rechecked during final submission; this records the saved selection and previously observed pending propagation, not a completed availability transition.

The newly requested **Shared Location** and **Dating** answers were saved as **No** and verified again after reload/reopening. The calculated rating is **4+**; other questionnaire answers were retained. China declaration forms were not saved and remain **Missing Info**. The iOS submission still shows **Waiting for Review**.

At **15:31 PST**, Mac **1.2.0 (80)** had reached Ready to Submit and was selected, saved and submitted. App Store Connect showed **Waiting for Review** for both iOS **1.2.1 (76)** and Mac **1.2.0 (80)**, and each submission showed **1 Item Submitted**. Manual release remained selected.

## Verified local artifacts

| Artifact | Version/build | Bytes | SHA-256 |
|---|---|---:|---|
| iOS IPA | 1.2.1 (76) | 67,327,457 | `33980352e5ddb84cfed7faaedb93b328e53ca913aad4d975aa5eea9c8bb49eae` |
| Mac App Store PKG | 1.2.0 (80) | 469,459,375 | `8b3771e21969a09d7a91a5b59b4759d35f5996020eb8b8ddd1b8260f3ddc1b2f` |

Both archives and local exports passed. iOS signature and packaged-resource checks passed; the app and DownloadActivityExtension use the candidate version/build. The Mac package passed signature, strict app signature, bundle/resource and release-notice checks, with the expected Store identity and version and no test bundles. These hashes identify the retained local export files; upload may repackage the same archive, so they are not claimed as hashes of Apple's received bytes.

## Shipping scope

- Modern Mac: verified MLX 0.32.5 runtime, bounded OPUS batching for already available Text/OCR segments, two prepared CT2 directions, and OPUS scalar RU↔EN beam3. Other scalar directions and ready batches retain beam5. Voice, Quick and audio import remain scalar.
- iOS: shared OPUS queued-cancellation handling. The existing iOS llama.cpp/Metal runtime, capacity-one direction route and sequential ready-input fallback remain selected. No iOS MLX, batching or new-model speed claim is made.
- Models, persistent identifiers and storage layout are unchanged. No general translation-quality improvement or whole-app memory saving is claimed. Stage-specific measurements must not be added together.

Implementation evidence: [MLX](../benchmarks/apple-mlx-integration-2026-12-02/README.md), [batching](../benchmarks/translation-e05-batch-2026-12-01/README.md), [direction retention and cancellation](../benchmarks/translation-e06-residency-2026-12-01/README.md), [scalar decoding](../benchmarks/translation-e09-decoding-2026-12-01/README.md).

## Version inputs and retries

`apps/ios/Info.plist` records **1.2.1 / 76**. Archive settings explicitly bind `MARKETING_VERSION=1.2.1` and `CURRENT_PROJECT_VERSION=76`; app and extension versions are checked in the package. The release version update does not modify the shared iOS project file.

`apps/macos/Info.plist` stays **0.7.0 / 69** for direct distribution. The Store archive uses a separate generated project and Info.plist overlay with **1.2.0 / 80**, retaining the existing Store identity and sandbox profile.

The first iOS archive failed with exit 65 because the vendored Python build script encountered an ambiguous redirect in a path containing spaces. Source and dependency inputs remained unchanged. The same source archived successfully from a separate path without spaces; product code and signing settings were not changed.

The first Mac upload failed before transfer because `xcodebuild` resolved to the Command Line Tools developer directory. Its failure remains preserved. The retry selects the installed Xcode for that process only; system `xcode-select`, signing settings, archive contents and export options apart from the upload destination are retained. The retry passed; Apple subsequently completed processing and the Mac build was submitted for review as recorded above.

## Application checks and limits

Store Index and OPUS imports and model operations passed through the actual sandbox parent: four executions, each with exactly one passed test, zero failures and zero skips. This establishes component execution through that parent, not complete Store application acceptance.

The initial owned update fixture passed seed and failed verification before its file-preservation comparison because launch arguments overrode the saved model selection. A separate disk comparison found all 23 tracked preference keys unchanged. The original failed verification and temporary-recording cleanup error remain retained; the original round's explicit cleanup later passed.

A fresh corrected round removed only the five declared preference overrides. Its **seed, verify, rollback and cleanup all passed** with the existing source, resource and report checks. These are disposable-fixture continuity results across reconstructed binaries. They do not prove an in-place update of the user's production installation, physical iPhone operation, GUI behavior, microphone input or audible output.

E11 is **not complete**. Applicable actual OS/UI, long-session, microphone/audible-output and physical-iPhone gates remain separate. No whole-app memory saving or unmeasured platform speed improvement is claimed.

Both platform reviews are pending. Apple approval and manual public release remain later outcomes for both platforms.

## Retained check receipts

Original receipts remain private. Their SHA-256 values bind these observations without publishing local paths, account metadata or device identifiers; this is an audit reference rather than a public evidence download.

| Check | Observed result | Receipt SHA-256 |
|---|---|---|
| iOS archive | PASS | `695e434850d7235b1808c8df706f7bbbeb6efbc2b5a8811e633442cd26ef032e` |
| iOS export | PASS | `fde53a61c38b2f001ada799e9969e2b640d90b33757aa9ba78652d4ea580cddd` |
| iOS package checks | PASS | `8cac604c6ebe236ff87d2886dba045c3ca63138daf69e8fb09429ea36704f288` |
| iOS upload | PASS | `3938433072d65515c2334d2e99117b033ab534e5e8efe2b919b9e01a2a1ff383` |
| Mac archive | PASS | `85e7e9b13f3dda22e5e8e83a67254bcb3df2cdc3ac01ae9a58984190273d5bd1` |
| Mac archive checks | PASS | `ea8a7218739c00e38619dd552ed620ca2802fde9c1801d9d625451cdc66a9677` |
| Mac export | PASS | `2b8b27ccd19515b4a77b0d3b2dcd9fd9c24ef0bb620c09b6b689195ff3eb344a` |
| Mac package checks | PASS | `7fd6f7db06c069d0a3d33da86661174bd967ceba460487a91e1227a3ff6a7fc1` |
| Corrected fixture seed | PASS | `909f977cc8be649cbf2f75fedeeaa2dbe817b47692c18186d442146ed5ea40de` |
| Corrected fixture verify | PASS | `8d690bfb795e55d6a39a87fbd3eac3976b5065da98cfb495042e60ca01a68f9c` |
| Corrected fixture rollback | PASS | `ded7452a4f9d57afa4d6b7d7eab49989d5ea3e6bef4e23dc453ec6735391bd33` |
| Corrected fixture cleanup | PASS | `6cd1a3e01df0b03c41f8522fa503bd40bb4c9c289b6dbd0decb1b5332fbcd2ec` |
| Store Index imports | PASS | `c1cb996897e915956f54f34e92109038b6b540e98317dcfd7ef23810a8484a7f` |
| Store OPUS imports | PASS | `64bb9ff21834a36105e633d20830f01ba4073390987ef90d9c5edaab37524abd` |
| Store Index model | PASS | `9c6b5b3f1487ff8839187eaa99f3e9d99fe7e5229b5e51050187c37fa69372ed` |
| Store OPUS model | PASS | `e79ad50509b2fba6f91717576ea37623b182128839a2e7c64cb637cd1472e1b2` |
| Initial fixture cleanup | PASS | `b82f3793f0ada1ddd0160393a6fa704e7a11de9307d00d6e7ab728102f6cf742` |
| Mac upload retry | PASS | `2962be12a3ff156437326a5b668dcaefe0e15d0e2cfbb06f6a1c6359d55786d8` |
| App Store submissions, both platforms | Waiting for Review | `f70726e776bcfca8cc8acedec6cd0fe958f21a6d75385258f8be36bd1ac9ece0` |
