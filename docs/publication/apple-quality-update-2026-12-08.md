# Apple quality update — 8 December 2026

## Release status

**iOS 1.2.2 (78)** and **Mac App Store 1.2.1 (82)** were submitted for App Review on 8 December 2026. App Store Connect confirmed **1 Item Submitted** for each platform and then showed both versions as **Waiting for Review**. Both use **automatic release after approval**; public availability of these updates has not yet been observed.

Both builds were processed and available for selection. The matching version cards were created, the final builds selected, and EN/RU/ES/TR release notes saved. Mac reviewer notes were updated for 1.2.1. Existing screenshots, descriptions, review contacts, privacy and territorial settings were retained. A transient Mac save error cleared on retry; a full page reload verified the selected build, notes and automatic-release setting before submission.

Xcode previously reported successful uploads at **12:49:30 UTC** for iOS and **13:01:15 UTC** for Mac on 8 December. Those upload receipts and the checks below remain separate from the observed review-submission result.

The previous iOS 1.2.1 and macOS 1.2.0 versions were observed as **Ready for Distribution** in App Store Connect on 7 December. Initial candidates iOS 77 and macOS 81 uploaded successfully on 8 December, but are **superseded and excluded from submission** because the subsequent independent quality check found a regression.

## Changes and retained behavior

- The [model-download cache fix](../maintenance/macos-download-cache-2026-12-06.md) creates the system user cache directory before preparing/reusing the background session, including retries, and exposes the filesystem cause on failure.
- Index preparation handles eligible complete instruction-like inputs, tables with a prose footer and narrow time expressions before the existing splitter. Actual token budget and response reserve must fit. Budget failure, active MLX glossary and limit retries retain the previous path.
- **Index 2B RU→EN retains the original request for every input.** New preparation remains enabled for eligible Index 2B EN→RU and Index 9B RU↔EN inputs. This is a general model/direction restriction, not a word-specific patch.
- Model weights, package identities, persisted source text, history, runtime versions and catalog locations do not change. There is no cleanup of user data or additional mandatory inference call. This release does not claim a general speed improvement.

## Independent held-out evaluation

A new synthetic 20-case corpus and semantic oracle were frozen before inference. It contains 10 inputs per direction: instruction-like text, tables, clock expressions and unchanged quote/date/negation/money controls. There are no full-text duplicates of the prior 20-case screen or the 87 preparation fixtures.

- Corpus SHA-256: `b66ef7ab9bdb751fce470b4cc32d880f6d15e91e074502df488c070af70320ed`.
- Oracle SHA-256: `a1ff197d152cbef5c96066cf84744d2d692fab8dd90127528c225fa4c5473173`.
- Real Swift Llama/Index 2B GGUF and MLX/Index 9B backends each produced 20 OFF and 20 ON answers: **80 complete translations**.
- All 40 A/B pairs were read in full with OFF/ON hidden. Review was frozen before the mapping was disclosed. This was an independent model-assisted reviewer, not a human panel; the reviewer also authored the corpus and oracle. Frozen review SHA-256: `64af21205787fec089a4e209524e7585e3b26fead828c346df667a85c4a50e00`.
- All 16 ordinary-control pairs were byte-identical. Rollback, cancellation and reuse checks completed for both backends. These are native macOS host checks, not product UI or physical iOS acceptance.

| Original unrestricted candidate | OFF major-error cases | ON major-error cases | New regression |
|---|---:|---:|---|
| Index 2B GGUF | 8/20 | 4/20 | One new major-error case; a distinct new issue in an already erroneous clock case |
| Index 9B MLX | 3/20 | 0/20 | None observed in this corpus |

For `ho-meta-ru-2`, the original candidate translated **«неисправен» as “not faulty”**, reversing the meaning; baseline preserved it as “non-functional”. For `ho-clock-ru-half`, preparation corrected the clock value but changed a deadline (“by”) into an event time (“at”); this separate issue has medium confidence. Aggregate improvement does not erase these regressions. The final model/direction guard excludes both transformations for 2B RU→EN, at the cost of retaining earlier translation/table errors in that pair.

The rerun after applying the guard uses the same frozen corpus as a regression check; it is not another independent held-out set. A fresh host rebuilt from current production sources completed all **80 translations** and both sets of four lifecycle checks. All OFF outputs match initial OFF exactly; all 10 guarded 2B RU→EN ON outputs match OFF; the retained 10 2B EN→RU and 20 MLX ON outputs match initial ON. There are **zero unexpected text changes**. Carrying the frozen semantic ratings only across exact full-output matches gives **2B 8/20 → 5/20 major-error cases, 9B 3/20 → 0/20**, with no new major-error cases in this corpus. Existing errors remain; this is not universal translation accuracy. [Corpus, complete outputs, frozen review, mapping and rerun](../benchmarks/index-quality-heldout-2026-12-08/README.md).

**Additional 9B GGUF coverage:** the existing 5,780,090,304-byte weights matched production catalog SHA-256 `9cc6758b0007f4cbf42ea3400768cbff91ae74ef8d640e467158348426d33713`. A separate fresh host using `.index9B` and the real Swift Llama backend completed **40 OFF/ON translations and four lifecycle checks**. All 40 outputs were reviewed with profile labels hidden before disclosing the key. Major-error cases fell **5/20 → 1/20**, with no new regressions; all eight ordinary-control pairs were identical. The remaining 11:30/11:45 error is shared with baseline. Frozen review SHA-256: `b9fc9e1b844ada11451d69a2c615d456c14e497ee7ddf571790d79c83f08458a`. This uses the same corpus for an additional native macOS model/format/backend combination; it is not a new held-out set or physical-iOS acceptance. The reviewer knew earlier backend results, while the current A/B key remained hidden until freeze. The final source therefore has **120 native backend outputs and 12 lifecycle checks** across 2B GGUF, 9B GGUF and 9B MLX.

## Verification and limits

- Fresh `TranslationPromptTests`: **8/8 pass**, including the model/direction fallback, the original 87 fixture expectations where eligible, rollback and unaffected 9B/EN→RU behavior.
- Documentation parity: **2/2 pass** after updating the source build table. An initial run correctly caught the stale iPhone build number; the failure is retained in local logs.
- Earlier cache regression and cancellation tests passed; the 6 December isolated sandbox UI run exercised missing Caches → Download → five verified model files → Installed, then obstruction/error/retry without restart. That historical run preserved the first model and a synthetic history marker. It is not a new final-build UI run.
- Both final archives built successfully and passed strict code-signature verification. iOS app and download extension are 1.2.2 (78), with iPhone/iPad device families and iOS 18 minimum. All 70 embedded framework metadata checks passed; 72 Mach-O images had no excluded OpenSSL implementation/dependency, with required hash fallbacks retained. Packaged notices match the source.
- The iOS archive explicitly passed `MARKETING_VERSION=1.2.2 CURRENT_PROJECT_VERSION=78` to both targets; export did not manage or rewrite their versions. The Mac Store overlay explicitly sets version 1.2.1 / build 82 and the Store profile. Direct Mac development metadata remains unchanged. The actual signed app/extension metadata, rather than older project defaults, was verified above.
- Mac 1.2.1 (82) has the existing Store bundle ID, sandbox/network-client entitlements, arm64 and macOS 27 minimum. Its 142 Mach-O images have no unresolved or external non-system dependencies, architecture or deployment mismatches, test bundles or mixed signing teams. Packaged notices match. Restricted-environment `codesign` queries initially produced an invalid-entitlements diagnostic; the same unchanged artifact passed the system-tool query with normal trust-service access. No signature or security setting was changed to obtain that result.
- Both archive build identities were reproduced from their frozen source and actual logged build settings; all **805 iOS / 807 Mac identity inputs** also match the current release source. Identities: `ios-070538fab5a95848`, `mac-8e9cc133e5ef93f3`.
- Local IPA and PKG exports passed. The extracted applications passed strict signature, version, notices and matching archive-identity checks. The Mac package has an Apple-issued Mac App Store installer certificate; app sandbox and helper inheritance were verified. A first payload signature check ran before PKG extraction had finished and failed; after extraction completed, the unchanged exported package passed. [Artifact sizes, SHA-256 and source-binding receipts](apple-quality-update-2026-12-08.artifacts.json).
- Physical iOS devices were disconnected. No new physical-device Text/OCR/Voice, acoustic, production in-place upgrade or whole-app resource acceptance is claimed. Native host quality checks do not complete the broader E11 acceptance plan.
- A native UI automation call stalled and lost its connection; no successful final-build Mac UI interaction is inferred from that attempt. Existing production models and history were not modified.
- Uploads emitted nonfatal missing-dSYM warnings for embedded Python/native dependencies. Uploads succeeded; those dependencies may have incomplete crash symbolication. The warnings were not suppressed or treated as complete symbol coverage.
- The public source/evidence delta was checked for private home paths, credential patterns, sensitive file types and unexpected large artifacts. No matches were found. Only synthetic texts, source, small review evidence and artifact hashes are published; signing configuration, raw build/upload logs, models, packages and local journals remain excluded. This is a scoped change audit, not a proof about every possible historical secret.

The [7 December integration report](../benchmarks/index-quality-integration-2026-12-07/README.md) remains historical evidence and includes Android work outside this Apple release branch. The release-specific Apple restriction above supersedes its unrestricted model/direction scope. [Submitted EN/RU/ES/TR release notes](apple-quality-update-2026-12-08.release-notes.json) describe only the retained behavior.
