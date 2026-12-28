# Kat 1.6.4 for iPhone and iPad

**English** | [Русский](ios-1.6.4-2026-12-27.ru.md)

On 27 December 2026 at 12:07 UTC, App Store Connect received build 145 and began processing the upload. On 28 December at 06:47 UTC Apple confirmed that iOS 1.6.4 (145) was waiting for review. On 28 December, App Store Connect marked iOS 1.6.4 (145) as ready for distribution. The submission contains only the iOS version. The four localized release notes cover changes since 1.6.3. The screenshot counts and other localized fields match the previous version.

[Source](https://github.com/etcusr/kat-translator/commit/37a7e2e46e185fcba7a3e5399f73ea3de2b5f6df) · [Release notes in four languages](ios-1.6.4-release-notes.json) · [iPhone and iPad guide](https://etcusr.github.io/kat-translator/guide/#ios)

## What changed

- Kat now picks up selected text delivered after the translation sheet opens. Tap the system close button to leave the original intact. In editable fields, choose Replace selection to insert the translation.
- On iOS and iPadOS 18.4 or later, use the prompt on the empty Text tab or **Settings → Default translation app** in Kat. In Default Apps, choose **Translation → Kat translator**. Opening Settings does not change the default.
- In Kat settings, **Shortcuts** gives access to built-in actions and three templates. **Screen translation** includes a link to Kat-preview in Shortcuts and instructions for the Action Button.

## Checks

The development build passed Safari translation, editable selection and Settings navigation on iPhone 17 Pro with iOS 27.3.1. The iOS 27.2 simulator covered dismissing the prompt, importing and opening Kat-preview, and browsing the available actions. See the [device test report in Russian](../benchmarks/ios-system-selection-2026-12-27/README.ru.md) for the scope of each check.

The App Store export for build 145 passed distribution signature, provider and widget, privacy manifests, 70 embedded frameworks, resource pack and localization checks. The store package delivers the same verified VoxNexus weights as an on-demand resource. The development build used a bundled copy for device testing.

The public integration passed 37 checks. OfflineCore ran 569 tests, with 566 passes, three opt-in voice checks skipped and no failures.

Debug symbol UUIDs matched the app and both extensions. Apple reported missing dSYMs for 70 embedded frameworks. Crash reports may lack detail for frames inside those libraries.
