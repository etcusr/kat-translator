# Apple candidates — 23 October 2026

The adaptive language picker is included in the new local iOS and direct Mac packages. Android implementation, device checks and release are deferred; [the separate source checkpoint](../android/DEFERRED_PARITY.md) records the differences and restart criteria.

| Candidate | Result |
|---|---|
| iOS 1.1.0 (74) | Release archive and App Store export succeeded; development-signed archive app installed over 1.0.1 (72), launch succeeded |
| Direct Mac 0.7.0 (69), macOS 27+ | Release build, signed DMG/ZIP, in-place update over 0.6.9 (67), ordinary launch succeeded |
| Mac Store 1.1.0 (79) | Existing candidate retained; already includes adaptive language rows. No redundant rebuild or upload |

[Artifact paths, byte sizes and SHA-256](apple-final-candidates-2026-10-23.json). Source baseline: `c161eac` plus the version/project changes in the commit containing this report. No translation-model, runtime or storage code changed in this task. All packages remain local; App Store Connect and the existing review were not changed. The older macOS 15–26 compatibility package remains a separate follow-up.

## Fresh checks

- iOS app and widget both declare 1.1.0 (74); exported IPA has no XCTest bundles. Strict archive signature verification passed with system trust access. Packaging scan: 72 Mach-O images, no OpenSSL implementation markers/dependencies, all five built-in hash fallbacks present.
- Direct Mac strict signature and bundle audit passed: 83 Mach-O images, no unresolved or external non-system dependencies. Designated signing requirement matches the previously installed app. DMG and ZIP packaging completed.
- 15 regression/documentation tests passed: continued background-task lifecycle, recording lifecycle, Mac profiles, Store archive configuration, simulator memory guard and documentation parity. These controlled/source checks are not a fresh long recording or download session.
- Prepared Store copy validation passed: eight localizations, 72 fields and two reviewer notes. This checks local files, not the current remote metadata or editorial quality.
- No simulator or inference benchmark was run; heavy build/package steps were serialized with the thermal guard.

## In-place update preservation

**iPhone:** 1,174 files under the app's Application Support directory retain their paths and sizes, including models and history. Preferences are equal before/after installation. The full container has 1,192 files in both snapshots; the only path changes are four system SplashBoard snapshots. Version 1.1.0 (74) was confirmed after installation and the app launched. iOS refused the pre-update history-content copy: this is a path/size comparison, not a byte-for-byte or semantic comparison of history. No model weights were copied off the phone for hashing. The snapshot was taken before the acceptance launch; a subsequent long interactive session is not covered.

**Mac:** all 2,133 app-data files retain their paths and sizes; all 30 history media files retain their SHA-256 values. The 440 per-download JSON files, top-level transfer JSON and history index were rewritten during startup. The history index retains its size but has a different hash; its pre-update bytes were not captured, so semantic identity is not established. Source inspection shows refresh invokes history policy persistence via an unsorted JSON encoder; this explains a possible byte-order change but is not proof of this particular rewrite. All preferences except the window-frame value are unchanged. The signing requirement matches and the updated process was observed running after an explicit ordinary launch. The first asynchronous launch was not observed running at the first probe; the repeated launch succeeded, with no new crash report found. No app/container uninstall or model cleanup was performed.

This is bounded update evidence, not a claim of complete release acceptance. Before Store submission, finish the remaining user-facing acceptance and preserve raw history content for any repeated retention check.

## Next release steps

1. Reconcile the prepared EN/RU/ES/TR descriptions, release notes and selected screenshots with the current App Store Connect fields, preserving prior manual keyword/title decisions.
2. Complete the remaining acceptance limits above and decide whether the separate macOS 15–26 package belongs in this release batch.
3. When upload is authorized, upload iOS 1.1.0 (74) and the retained Mac Store 1.1.0 (79) candidate, verify processing and selected versions, and keep upload, review submission and publication separate. Do not disturb the existing Mac review without authorization.
4. Resume Android later from the linked parity checkpoint; it does not block the Apple release.

Raw build, signing, device and preservation records are local under `.build/apple-final-2026-10-23/`; personal histories and device identifiers are excluded from Git.
