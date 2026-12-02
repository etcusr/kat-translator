# Build retention audit — 25 October 2026

The local retention policy is now three completed releases per independent platform/distribution line. This supersedes the earlier two-release cleanup policy. No Store upload, review change, application installation or Git push was performed.

## Removed and retained

- Removed 9 ignored binary trees: Mac App Store archive 76; iOS archives 55/57/58 and device app copies 51/52/67 (two locations)/72.
- Mac App Store now contains only release directories 77/78/79. Logs and export metadata from 64–71 and 76 were moved to `.build/build-history-logs/macos-appstore`, with all 48 non-Finder files verified by SHA-256.
- iOS archives 73/74/75 remain, including the final caption-fixed 75 archive. Both original/final 73 archives remain as distinct packaging evidence. Simulator builds 73/75 remain.
- Direct-download DMGs remain modern 68/69 and compatible 61/69. Only two per line existed after the earlier cleanup; historical releases were not recreated. Active Mac build products 69 are retained.
- Removed allocated size: 3,195,785,216 bytes. Measured available-space gain: 2,457,600,000 bytes. APFS shared blocks and concurrent filesystem activity mean these measures differ.

## What else is in .build

This directory also contains development dependencies and test evidence, not only release versions. Before cleanup it held about 51.31 GB of logical data, including Android tools (7.98 GB), Mac Store archives/exports/logs (7.26 GB), active modern/compatible Mac products (3.67 GB combined), Python environments, model research assets and numerous XCTest result bundles. Hidden `.build` contributes to the project size shown by Finder even when its contents are absent from the visible folder listing.

SDK/NDK/JDK tools, model preparation environments, model weights, test reports and media were preserved. The 1.43 GB `pyc-bench` directory contains copied Python runtimes from a compilation experiment; its independence from all local tooling was not established, so it was not deleted. Removing further research environments requires checking their callers and recoverability rather than treating all ignored files as disposable.

After cleanup, `.build` contains approximately 48.28 GB of logical data. Retention is documented in [Git workflow](../GIT_WORKFLOW.md).

## Verification and limits

- Explicit deletion manifest; every target ignored, without tracked descendants or incoming repository symlinks. Symlink targets were not traversed for deletion.
- Tracked file hashes unchanged during cleanup, including the two unrelated Android edits.
- Protected models, dependencies, distribution packages, media and retained application/archive metadata unchanged (Finder `.DS_Store` excluded).
- All 9 remaining DMG/IPA/PKG files under `dist` passed before/after SHA-256 comparison.
- Private detailed inventory and verification: `.build/retention-three-2026-10-25`.
- No recompilation or device execution was needed for deleting obsolete generated output. App Store status was not queried.

Documentation parity: 2 tests passed; `git diff --check` passed.
