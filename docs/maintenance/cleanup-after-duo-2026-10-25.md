# Generated-file cleanup after Duo submission — 25 October 2026

Removed 35 ignored generated paths after the iOS 1.2.0 submission:

- 24 compiler/module/index cache directories.
- Five old Mac rollback app copies: builds 61, 62, 63, 64 and 67. The two finished modern releases 68/69 remain available for rollback.
- Two unpacked iOS export payloads.
- The superseded, unsubmitted initial build-75 archive and IPA; the corrected submitted build-75 archive/IPA remain.
- Two obsolete build-73 IPA exports. iOS 74 and corrected 75 are retained.

The two compatible Mac release packages (61/69), Mac Store 79, existing Store history outside the explicit superseded candidate, models, dependencies, signing material, reports, recordings, screenshots, video and simulator runtimes were not targeted. No app uninstall, data-container edit, Store action, Git clean/reset or history rewrite occurred. Cache deletion may slow the next compilation; product behavior and versions are unchanged.

## Verification

The manifest was reviewed before deletion. Every target was ignored, with no tracked descendants, no redirected target path and no incoming symlink from outside the deletion target. No active Kat/Simulator/compiler process was found during preflight.

All 2,296 tracked-file hashes remained unchanged before adding this report, including the two unrelated modified Android files. All 63,321 protected model/dependency/package/archive file and link metadata entries remained unchanged. This checks paths, sizes, modification times and links, not every model's full content hash. The first preflight stopped before deletion because Finder rewrote four `.DS_Store` display-metadata files; only `.DS_Store` was excluded from the comparison on retry. Those files were not removed.

All 11 retained release-package hashes matched their pre-cleanup values; seven also matched the existing release manifests. All 35 deletion targets are absent. Reports, screenshot originals and Store manifests remain; obsolete package references in historical reports describe prior artifacts, not currently retained binaries. No rebuild or device test was needed for this file-only cleanup.

## Space

Deleted paths accounted for **10,525,929,472 bytes** of allocated space (10.53 GB). Available disk space increased by **7,372,800,000 bytes**, approximately **7.37 GB**. APFS clones/compression and concurrent filesystem activity explain why allocated totals and newly available space can differ.

The reviewed path list, before/after evidence, preserved-package hashes and verification result remain locally in `.build/cleanup-after-duo-2026-10-25/`. No private file inventory or binary was committed.
