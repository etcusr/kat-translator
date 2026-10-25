# iOS 1.2.0 (75): upload record

**English** | [Русский](ios-1.2.0-upload-2026-10-25.ru.md)

The corrected universal iPhone/iPad archive from source `115f0bf` was uploaded on 25 October 2026. Xcode reported **Upload succeeded** and **EXPORT SUCCEEDED** at **04:05:25 MSK (01:05:25 UTC)**. App Store Connect independently displayed version **1.2.0**, build **75**, **Processing**. Processing completion and review acceptance are not established by this result.

The owner authorized upload, commit and push. No new review was submitted; existing reviews, metadata, screenshots and tester groups were not edited. The current Distribution page independently showed iOS 1.1.0 as **Ready for Distribution** and macOS 1.1.0 as **Waiting for Review**. Public storefront availability was not checked.

The archive includes the actual Voice caption scroll fix, universal app/extension families and adaptive iPad/Duo layouts. The corrected local export is identified by [artifact.json](ios-1.2.0-2026-10-25/artifact.json), SHA-256 `5cdeb9a437711e588af091d9df795eabe3b2968e223534f1855ead12164ba813`. Upload export re-signs/repackages the archive; this hash identifies the retained local IPA, not an assertion about Apple's transferred bytes.

Fresh preflight rechecked archive strict/deep signing, the local IPA checksum and documentation parity (2 tests). Xcode emitted nonfatal missing-dSYM warnings for bundled frameworks; upload succeeded, but crash symbolication for those frameworks remains limited. Prior package and simulator checks are recorded in the [candidate report](ios-1.2.0-2026-10-25/README.md), not rerun hardware acceptance. No device installation, model deletion or new inference test occurred.

Four existing commits (`473b9a7`, `156802f`, `519e33b`, `115f0bf`) were pushed to `origin/main`; the remote head was verified. Two unrelated Android modifications were preserved and excluded. Upload logs and screenshots remain local in `.build/ios-1.2.0-75-upload-2026-10-25/`; private distribution logs and signed packages are not committed. This report and paired release documentation form the follow-up status commit.

Next: confirm Apple processing completes, then prepare/select the 1.2.0 Store version with approved metadata and iPad screenshots before separately authorized review submission. Physical iPad performance, in-place upgrade and repeated Duo folding acceptance remain open as documented.
