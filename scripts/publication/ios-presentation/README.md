# iPhone presentation scenes

**English** | [Русский](README.ru.md)

Prepared original/translation text for Voice and an example sign for Image, rendered by the actual SwiftUI screens. These are **presentation fixtures**, not recognition, translation, playback or camera acceptance tests. No model inference is needed. The fixture enables result controls for the captured state; it is not a functional app.

`prepare.py --output .build/<new-directory>` copies committed Apple sources into a new ignored directory and patches only that copy. Dependencies are read through a symlink; weights and installed device data are not copied or changed. A compile-time guard rejects physical-device builds. The shipping source and existing Store packages are untouched.

Build the copied `source/apps/ios/OfflineTranslator.xcodeproj` with `-sdk iphonesimulator`, Debug and `CODE_SIGNING_ALLOWED=NO`, using a separate DerivedData directory. Use the dedicated Kat iPhone 17 Pro simulator, never a phone. Shut down native Mac Kat first and acquire the shared heavy-job lock. Generate the independent runner with `scripts/simulator/run.py --screenshots --prepare-only`, replacing its reference to `PublicationScreenshots.swift` with this directory's `Screenshots.swift`.

Install the fixture only in that simulator, run the four `PublicationScreenshots` tests, and export XCTest attachments. Require four passes, no failures/skips and eight named PNGs. Inspect the images. Pass the attachment directory as `--ios-presentation` to `collect-interface-captures.py`; the manifest and gallery identify prepared scenes separately from actual inference captures. Never use fixture timings or controls as performance/behavior evidence.

After capture, reinstall the ordinary app from `.build/SimulatorDerivedData/Build/Products/Debug-iphonesimulator/OfflineTranslator.app` over the fixture (no uninstall/data deletion), restore the ordinary test runner, and shut down the simulator. Keep the provenance JSON and local test result. Do not distribute or upload this fixture build.

The collector keeps only Voice captures in the current presentation set; camera screenshots were excluded by the owner on 23 October.

## iPad and Duo

`--extended-scenes` additionally prepares Text results, a ready-to-record appearance and available speech controls; it copies the current candidate Info.plist version and regenerates only the isolated project. No model is loaded or marked installed in the user's store. `TabletScreenshots.swift` captures seven native screens (Voice, Text, Languages, Settings, Models and voices, Voices, Quick setup) with diagnostics off and no Camera screenshot. Run all four locale tests on the dedicated iPad Pro 13 profile, and the Russian test on Duo, sequentially. Use `XCUIScreen.main` captures and restore the ordinary app after each profile. These scenes are not functional inference or playback checks.

Collect the two exported attachment directories with `scripts/publication/collect-device-captures.py --ipad … --duo … --output dist/store/<new-folder>`. It requires 28 iPad and seven Duo PNGs, checks native dimensions/no alpha, preserves pixels and writes a local HTML review gallery and SHA-256 manifest. No website or Store publication is performed.

For the inner display, the owner first opens Duo in Device Hub. Run `DuoUnfoldedScreenshots.swift` without changing the hinge. Pass its exported attachments with `--inner …` to add three Russian local previews. XCTest orientation coordinates and screen rasters differ here; use the actual images, not app-frame width, to identify display orientation. The collector retains exact 2006×2852 rasters/orientation metadata; these three previews are not Store uploads. The Voice capture scrolls to the top so language captions are fully visible.

Follow-up: `VoiceCaptionScrollTests.swift` checks short/long Voice result scrolling and stable language-card height. The extended fixture accepts `KAT_PUBLICATION_LONG_VOICE=1` for 30 prepared paragraphs. Keep before/after screenshots: opacity changes require visual verification in addition to the geometry assertions.
