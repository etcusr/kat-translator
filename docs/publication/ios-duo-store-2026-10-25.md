# iOS 1.2.0 (75): Duo screenshot correction

**English** | [Русский](ios-duo-store-2026-10-25.ru.md)

The first 1.2.0 submission contained iPad screenshots but omitted the prepared Duo views. At the owner's request, only iOS was removed from review to correct this omission. The binary remains build 75; macOS is outside this task.

Uploaded 31 screenshots to the separate iPhone Duo section: seven outer-display views in each of EN/RU/ES/TR, plus three Russian unfolded views (Voice, Text, Settings). The existing iPhone and iPad assets and all metadata remain unchanged. The uploaded file list, sizes and SHA-256 hashes are in [the Duo manifest](ios-1.2.0-2026-10-25/duo-store-manifest.json).

The approved Russian outer captures were reused without changes. A fresh isolated simulator presentation run passed all four locale cases; the new EN/ES/TR outer images were copied unchanged. The simulator-only prepared text fixture demonstrates actual interface screens, not a new inference benchmark. The ordinary simulator app was restored in place and the simulator shut down after capture; no physical-device installation or data deletion occurred.

The three approved unfolded images had 2006×2852 raw pixels and orientation metadata. Their orientation was baked into a 2852×2006 landscape raster; one black pixel was added on the right and bottom, producing the accepted 2853×2007 size. The original interface was neither cropped nor resampled. A pixel comparison confirmed zero changed RGB channels in the original region for all three files. The outer images are 1398×2034. All 31 PNGs have no alpha channel. [Apple's screenshot specifications](https://developer.apple.com/help/app-store-connect/reference/app-information/screenshot-specifications) and the live upload form confirmed these dimensions.

All four locales were reopened after refreshing the page: 7/10/7/7 own processed assets were confirmed. Apple processing blocked the first attempt. The Turkish language-picker image was detached recoverably and reattached from the same file, with its order restored. Once every file processed, Apple confirmed one submitted item: iOS **1.2.0 (75)**, **Waiting for Review**, **25 October 2026 at 04:52 MSK**. Release remains manual; macOS 1.1.0 (79) was not changed.

Local evidence: `.build/ios-duo-resubmit-2026-10-25/`; upload package: `dist/store/ios-1.2.0-75-duo/`. Four fresh screenshot tests, dimensions/hashes/alpha checks and three pixel comparisons passed. No new physical-device, inference, thermal or hinge-transition acceptance is claimed. The two unrelated Android working files remain unchanged and excluded from this task.
