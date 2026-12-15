# Kat 1.3.1 for iPhone, iPad and Mac

**English** | [Русский](apple-1.3.1-2026-12-14.ru.md)

Apple received both updates on December 14, 2026. All times are Pacific. Each submission contains one app version. The release setting is automatic for all users after approval, with the current ratings retained.

| Platform | Build | Submitted | Status at submission |
| --- | --- | --- | --- |
| iOS and iPadOS | 82 | 21:45 | Waiting for Review |
| Mac App Store | 86 | 22:37 | Waiting for Review |

[Source](https://github.com/etcusr/kat-translator/commit/2cebecfaa9cc60c09cd0cac94576ae28da0ea2b3) · [Release notes in four languages](apple-1.3.1-release-notes.json) · [Screenshots](https://etcusr.github.io/kat-translator/screenshots/)

## Offline translation

- Select VoxNexus during setup to skip the initial Index download. VoxNexus covers 31 languages. The iPhone and iPad download is 362.85 MB. Mac includes the model.
- Auto prefers VoxNexus on less powerful devices and Index 9B on powerful devices. The powerful profile requires at least 11.5 GB of physical memory and an estimated Index rate of at least 6 tokens per second on iOS or 8 on Mac. Without a saved result, Kat starts with the smaller profile.
- When VoxNexus has priority and the pair is outside its coverage, Kat can use installed OPUS resources for that direction or an installed Index 9B. If a download is needed, Kat offers the matching package where available, otherwise Index 9B. The user starts the transfer. Index 9B covers 149 languages. Its memory requirements can exceed the capacity of a smaller device.
- [Finnish OPUS packages](https://github.com/etcusr/kat-translator/releases/tag/opus-fi-ct2-int8-v1) are independent. Russian to Finnish takes 246.20 MB, Finnish to Russian 245.82 MB, English to Finnish 241.49 MB and Finnish to English 241.46 MB. Each direction includes five files with SHA-256 verification.
- Index 2B is retired on Apple platforms. Kat removes its managed files, receipts and incomplete downloads on upgrade. A previous 2B selection switches to Auto. Ukrainian is no longer available for selection. A saved pair using Ukrainian opens language setup for review. Existing history remains readable.
- On Mac, translating selected or clipboard text with a shortcut uses the target language in the main window.

## Checks and limits

Both builds passed signature, packaging, dependency, localization and privacy checks. Each ran 468 OfflineCore tests with 465 passes, three opt-in audio and voice tests skipped and no failures, plus 51 Python checks. Routing tests covered 22,052 ordered language pairs in both device profiles. This checks model selection, not translation quality for every pair.

There were 14 Mac integration tests, 50 shortcut and language checks, and nine simulator UI tests. A simulator update removed a downloaded 2B model, preserved VoxNexus and let us translate using VoxNexus, download only Finnish to Russian, then return to VoxNexus. A separate upgrade used a saved Ukrainian source. The Mac export translated eight sample sentences with all four published OPUS directions. In one Russian to Finnish example, OPUS rendered a station track as a route.

The iPhone tests used a simulator with CPU inference. Physical devices retain Metal. The global shortcut was tested through application handlers without a live system-wide key press. Xcode reported missing debug symbols for packaged components during both uploads. This limits crash diagnostics for those components.

We verified 72 iOS screenshots and 20 Mac screenshots in English, Russian, Spanish and Turkish, including the inner iPhone Duo display. We checked 36 metadata fields per platform after saving the build.
