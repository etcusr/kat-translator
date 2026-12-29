# Kat translator for iPhone and iPad 1.6.6 (155)

**English** · [Русский](ios-1.6.6-2026-12-29.ru.md)

[App Store](https://apps.apple.com/app/kat-translator/id6822496243?platform=iphone) · [Release notes in four languages](ios-1.6.6-release-notes.json) · [Source used for both builds](https://github.com/etcusr/kat-translator/tree/eca015b524c78cc3fe92698d8b98e4a9e0438e9b)

## Using this update

- In **Settings → Quick Setup**, tap either language search field. Matches stay above the keyboard. The download controls scroll with the form during search, in compact landscape and at accessibility text sizes. In regular portrait mode, ending the search brings the controls back to the bottom. At accessibility sizes the language lists appear one below the other.
- Copy a translation directly from a photo or screenshot. Changing the reading order reuses the recognized lines. Table mode keeps right-aligned prices next to multiword item names.
- Auto looks for speech packages that can handle the selected languages. Kat keeps an installed Index 9B when it can translate the pair. Editing the original clears an outdated result. Changing direction preserves the draft.
- Kat-chat translates while you dictate and finishes the remaining phrases after Stop. Read-aloud keeps grouped amounts, currency labels and AM/PM together near phrase boundaries. Cleanup leaves installed Piper voices intact.

[Development checks](../benchmarks/ios-audit-2026-12-29/README.ru.md) cover the small-screen overlap, dictation and camera changes. The Quick Setup test checked visibility **before** tapping the first result on iPhone SE (3rd generation) in the simulator. The original tap scrolled that result into view and hid the problem. Both regular and maximum text sizes passed.

## Release verification

Both Release packages use `app.kattranslator` and the same sources. The Store archive requests VoxNexus 0.6B through the signed `kat-vox-06b` on-demand asset pack. The device build includes the same model inside the app. Both include the download and system translation extensions and five signed shortcut templates.

The iOS Quick Setup fix is in `42296e24`. Apple integration `42742f5a` combines it with macOS `abdecd04`. The version and release notes are in `abbc853d`, the additional speech fixes in `9783c822` and the source used for both builds in `eca015b5`.

- OfflineCore passed 663 tests including 71 voice packages. The optional private recording test was skipped. All 82 validation tests passed. The localization check covered 1,004 entries in English, Russian, Spanish and Turkish.
- Store Release ID `ios-6abdfffa185a0f16` matches the archive and IPA. Device Release ID `ios-df204dfed69c9eae` includes a different Xcode intermediate directory. Both identifiers were reproduced from the same 883 input files. Only paths to three byte-identical generated module maps differed in the recorded compiler settings. Strict signature checks, extension versions, privacy manifests, the on-demand model and all shortcuts passed. UUIDs in the IPA match the archive and dSYMs for Kat and both extensions. The local IPA is 431,898,942 bytes. Its SHA-256 is `ed72b9bea3177e4bc18d46b2eb8701a2ce5707b3c7b6c2a58bc1cffe4b003925`. Xcode packages the archive separately for upload.
- An in-place installation on iPhone 17 Pro (iOS 27.3.1) upgraded the developer build from 1.6.4 (150) to 1.6.6 (155). Kat started normally. The same process was still running after a minute. Before first launch all 2,156 support entries matched by relative path, size and modification time. Preferences and the history index matched byte for byte.
- After model preparation all user settings matched. Only the previous animation clip marker changed. The history index remained empty, so this phone did not exercise a populated history migration. All 49 stored verification identities matched. The 1,491 model, recognition and voice files retained their paths, file numbers, sizes and modification times. The comparison used the on-device verification records and file metadata. It did not rehash the full 11.42 GB. Kat refreshed the verification records and download state.
- The upload package contains the same 3,935 paths as the local IPA. Xcode submitted a 431,898,989-byte IPA with SHA-256 `bd21e9350a3490a86fe4b285587639b9bd5a56f8d4d518c1a0e03cf26022c929`.
- Xcode reported a successful upload at 11:43 UTC on 29 December 2026. Its 70 missing-dSYM warnings refer to the same embedded frameworks as in build 154. Crash reports may lack function names inside those frameworks.
- [App Store Connect](https://appstoreconnect.apple.com/apps/6822496243/distribution/ios/version/inflight) accepted build 155 as `VALID`. The iOS submission was sent at 11:53 UTC on 29 December 2026. A second read confirmed `WAITING_FOR_REVIEW` and `AFTER_APPROVAL`. At submission, the public version was 1.6.5 (154).
- Before and after submission, all 71 screenshots for iPhone and iPad were complete. The English, Spanish and Russian listings each had 18 screenshots and the Turkish listing had 17. Release notes matched the four localizations. Descriptions, support links and review instructions matched 1.6.5. No demo account was required.
