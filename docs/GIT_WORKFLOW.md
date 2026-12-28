# Git: saving changes and releases

**English** | [Русский](GIT_WORKFLOW.ru.md)

- After a finished change and an appropriate check, create a separate local commit with a short description of the result. Do not accumulate several releases in an uncommitted tree.
- Keep fixes, features and documentation updates separate when they are independent. State the check performed and its limits in the description.
- For a release, use a message with platform, version and build number, for example `release(ios): 0.5.6 (36) — …`. The commit itself does not mean installation or publication. Do not make separate "installed on Mac/iPhone" commits: record a local install in the local logs (`HANDOVER.md`, `GPT_HANDOFF.md`) and update the release table in `docs/CURRENT_STATE` in the release commit itself.
- Keep a mixed historical state as a snapshot; do not invent intermediate versions. The 12 October 2026 snapshot includes the accumulated move to apps/shared, Android, Apple and documentation.
- Before `git add`, check the file list, sizes, secrets, models and artifacts. Repeat the check after staging. Keep sources, catalogs/lock files, small shipped resources and test evidence.
- Do not commit downloaded weights, dist, vendor/build outputs, local signing settings or user imports. `.gitignore` does not delete files from disk and does not automatically untrack files that are already tracked.
- Do not use reset/clean or rewrite history to save space without a separate instruction. Ignored weights and builds are not protected by Git; they need a separate backup.
- Push/publication happens only on a corresponding instruction; a local commit is not an external backup.

## Local build retention

Keep up to three latest completed releases separately for iOS, Mac App Store, direct macOS and compatible macOS 15–26. If fewer than three remain, do not rebuild historical versions merely to fill the quota. Check this limit when preparing the next release; this is a maintenance rule, not automatic deletion during a build.

Before deletion, verify build numbers, absence of tracked files and incoming links into the target directories. Preserve current submitted packages, sources, models, dependencies, signing assets, reports and user data. Move old build logs outside release directories. Verify retained package checksums and record the result in a dated report. Do not remove unknown environments or SDKs based only on size.

## Public history

Work from the root of the current project: `main` → `origin/main` of the `etcusr/kat-translator` repository. The public history was restarted on 14.10.2026 with the `Initial source import` commit; earlier commits were not pushed to the new repository. The code is published under GPL-3.0-or-later. Do not add local backup archives of the old history to Git, do not merge old branches and do not run `push --mirror`. Save new changes as separate short commits. Publishing the sources does not grant permission for every later push.

## Public changes

Commit messages are written in English and briefly describe what was added, fixed or removed. Discussion history, internal instructions and assistant journals are not included in Git. Documentation describes the product, build, checks and limitations. Update CURRENT_STATE, ARCHITECTURE and the affected instructions when the implementation changes.

## Documentation languages

Living documentation is kept in two languages: `NAME.md` is English and is the default; `NAME.ru.md` is the Russian version. Both start with a language switcher and must state the same facts; update both in the same commit. Dated reports, benchmarks and research notes are historical evidence and stay in their original language. See the [documentation index](README.md).

## Preserve downloaded models during updates

- An ordinary application update must retain downloaded models, installed package receipts, settings and history. Never uninstall the app or clear its data container as an update step.
- Keep the bundle/application identity and persistent model storage location stable. For unchanged weights, keep model/package IDs, content hashes and file layout stable; display names or mirror URLs must not trigger a download.
- A catalog or layout migration must restore compatible local assets without deleting the old usable copy before the replacement is verified. Do not add version-triggered model cleanup. Historical, explicitly retired model migrations are separate from routine updates.
- Before a release that changes storage/catalog/migration logic, test an in-place upgrade with preinstalled models. Compare model hashes, installed status, settings and history before/after; prove reuse without a new download. Store/PackageStore regression tests are necessary but do not replace device upgrade acceptance.
- A user-requested deletion or an explicitly approved incompatible model replacement is separate from an app update. Explain any required additional download before release.

## App Store versions

Each public App Store update gets a new marketing version (for example 1.0 → 1.0.1 for fixes, 1.1 for a feature release). Increase the build number for each upload; multiple candidate builds may share an unreleased marketing version. Keep the iOS app and extension versions aligned. Set versions explicitly in source; do not let export silently change them.

Uploading a build does not publish an update. Create the matching version in App Store Connect, select the processed build, fill release notes and submit it for App Review. Automatic release means release after Apple approves; changing release mode or submitting for review requires the corresponding owner instruction. iOS and macOS release independently. Record upload, processing, review and publication as separate states.

### App Store Connect API

Use `node scripts/kat-asc.mjs --help` with Node.js 22.12 or later and Xcode on the Mac that signs releases. This tool is specific to Kat. Use a team key with the App Manager role. Store the downloaded key outside Git in `~/.appstoreconnect/private_keys/AuthKey_<keyId>.p8`. Put the strings `issuer`, `keyId`, `teamId` and `bundleId` in `~/.appstoreconnect/kat.json`. Use the App Store Connect issuer ID, the key ID, the signing team ID and `app.kattranslator`, respectively. Keep the directories private (0700) and both files owner-only (0600). The team key covers all apps on the account even though the tool checks the Kat app ID.

1. Run `status` for current versions and processed builds. Run `check` with the platform (`ios` or `macos`), version, build number and signed Store archive. Continue to verify the exported distribution package and entitlements separately.
2. With the same arguments, `upload` calls Xcode using the team key and preserves both version numbers. Wait for the build to become `VALID`. If an upload times out, check App Store Connect before retrying.
3. Run `prepare` with the same platform, version and build, replacing the archive path with a release notes JSON file. Use the platform name as the top-level key and the exact App Store locales as keys under it. See [the iOS example](publication/ios-1.6.4-release-notes.json). This step keeps automatic release after approval and reads back the localized notes.
4. Verify the metadata, screenshots and review instructions. Run `submit` with the same arguments as `prepare` only for an authorized release. Verify the resulting state using `status`. Resolve existing review drafts and other release modes separately.
