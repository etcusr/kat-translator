# iPad and iPhone Duo — development support, 25 October 2026

## Scope

The iOS application, download extension and generated test targets now declare `TARGETED_DEVICE_FAMILY = 1,2`. The app supports all four interface orientations, retains its launch screen and does not opt into full-screen compatibility mode. Camera/microphone permission messages say “device” in RU/EN/ES/TR.

Text original/translation panels use two columns when the available content width is at least 840 points. Narrower windows and accessibility Dynamic Type sizes use one column. `AnyLayout` retains editor identity across arrangements. The shipping UI uses window geometry rather than device-name checks. Mac field layout remains unchanged.

The minimum deployment target remains iOS/iPadOS 18.0; native iPad support is not restricted to M-series chips. Model suitability still depends on available device memory. No model, inference engine, storage path, bundle ID, data migration or physical-device installation changes. The shipping marketing/build numbers are not advanced for this source-only change. Existing iOS 1.1.0 (74) and Mac 1.1.0 (79) review submissions are untouched.

## Reproducible checks

`scripts/simulator/run.py` accepts `--device iphone17|duo|ipad-mini|ipad13`. Each profile uses a dedicated Kat simulator and an installed runtime that explicitly supports that model; no automatic runtime/model downloads. A different booted simulator or native Kat process blocks the run. Seeded model clones remain limited to the original iPhone 17 Pro profile.

Navigation checks cover settings categories, Quick setup, model/voice pages, Voice/Text/Camera, language search, history, Home/return and retained synthetic input. A Russian-language rotation check covers both landscape directions and portrait, retained input, panel arrangement and reachable settings/language/translation controls. It does not perform a microphone recording or inference benchmark.

Raw results remain ignored under `.build/KatSimulatorUITests/runs/`.

- iPad mini (A17 Pro), runtime 27.0: three scenarios passed, zero failures/skips (`20261025-024938-ipad-mini`). Actual portrait/landscape changes exercised one/two-column layouts and retained input. Later changes to shipping UI only add the outer panel accessibility identifier.
- iPhone Duo, runtime 27.1: mode navigation and layout/input checks passed in `20261025-025714-duo`; settings/voice search passed separately in `duo-settings-final-20261025`. The latter is the successful rerun of the remaining settings case, not a claim that the earlier aggregate run passed.
- iPad Pro 13-inch (M5), runtime 27.0: settings and main navigation passed in `20261025-030343-ipad13`; rotation/input passed separately in `ipad13-layout-final-20261025` (47.173 s), after excluding a hidden duplicate keyboard control in the test fixture. Full-screen portrait/landscape captures were visually inspected. All three unique scenarios passed across these two runs, not in the initial aggregate run.
- Seven Python checks passed: device-family/orientation contract, exact runtime selection/no automatic download, native-Mac memory guard and bilingual documentation parity.
- Built simulator app and download extension both contain `UIDeviceFamily = [1,2]`.

Initial Duo failures exposed fixture assumptions: the native Back button is in a side toolbar, mode selection needs to wait until enabled, and the compact voice-search result is covered by the keyboard until Search is submitted. The fixtures now handle these through ordinary native controls. On the large iPad, keyboard dismissal also excludes hidden system controls with the same label. They do not replace or bypass app navigation. Duo retained a 466×678-point window after orientation requests, so that run is **not evidence of landscape rotation or fold/unfold**. Assertions use the actual text-container width. Full-screen screenshots replace application-cropped captures, which were misleading after iPad rotation.

The runner disables automatic verbose system-diagnostic collection after test failures; ordinary test logs, assertions, UI hierarchy and screenshots remain available. One already-started diagnostic collector from the failed Duo run was stopped after the tests had finished.

## Release and acceptance limits

- Simulator timing/memory is the Mac's, not the physical iPad/iPhone's. OPUS/Index 2B suitability and especially Index 9B residency must be checked on real hardware; small-screen support does not guarantee every model fits.
- Runtime 27.1 provides the Duo profile; runtime 27.0 provides the selected iPads/ordinary iPhone. Installed older runtimes were not available for this matrix.
- Orientation tests do not establish fold/unfold, arbitrary window resizing, Split View, keyboard attachment, all locales or all accessibility-size acceptance.
- Camera capture, microphone interruptions, audio routes, background downloads and Live Activities still require physical-device checks.
- Before the next Store submission: prepare a new iOS candidate with an incremented build/version as appropriate, add iPad screenshots, verify distribution packaging and validate on actual hardware. Do not replace the current review as part of this task.

Apple's [resizable-scene guidance](https://developer.apple.com/documentation/technotes/tn3192-Migrating-your-app-from-the-deprecated-UIRequiresFullScreen-key) was consulted for orientation, launch-screen and full-screen compatibility requirements.
