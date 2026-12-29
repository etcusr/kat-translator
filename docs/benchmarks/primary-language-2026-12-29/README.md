# Main language and image captions

**English** | [Русский](README.ru.md)

29 December 2026. Development checks following Apple 1.6.6, Android 0.8.3 and Windows build 50. The main language settings shipped in Mac Direct 1.6.7 (142) and Windows 0.1.4 (51). The iOS and Android results here refer to development builds.

## Reproduction

1. Open Settings → Quick setup. On a clean device with an English locale and no saved profile, verify that Kat suggests English.
2. Choose Russian as the main language and save. If it was the only target, English should take its place. This check requires no model downloads.
3. Change the working pair, enable automatic detection and restart the app. Reopen Quick setup. Russian should still be the main language.
4. Open a package prompt for another pair and cancel it. Verify the saved profile.
5. Offline on Mac, open an image with uppercase Spanish captions among small interface labels. Check Auto → Russian and Spanish ↔ Russian. With English ↔ Russian, a third language should require an explicit direction.

## Results

| Environment | Checks |
| --- | --- |
| Shared Apple code | 85 tests passed, including locales and scripts, persistence, paragraph boundaries, stale response handling and per-block recovery after a failed group request. |
| Windows 11 | Kat.UiSmoke passed on ARM64 and emulated x64. Checks covered 7 locales, promoting the only target, reopening settings and isolating package prompts. |
| Android | 5 offline UI checks passed on AOSP 36 ARM64, including reopening and cancelling at 320 dp width and 150% font scale. 350 JVM tests passed and 2 requiring external packages were skipped. |
| macOS | Eight hosted checks passed on Apple silicon, including 15 scroll positions and offline processing of a Spanish image with Index 9B. Auto → Russian and Spanish ↔ Russian exported byte-identical PNGs. |
| iOS Simulator | Over four launches, Quick setup showed English initially, retained Russian after a change of pair, saved Spanish in online mode and retained it on return to offline mode. No model downloads were needed. |

Both Index 9B and VoxNexus detected Spanish on the Mac. Index 9B used the surrounding captions to resolve a word with multiple meanings. VoxNexus still mistranslated that word. Model priority is unchanged. The image comparison was run on macOS only. Mobile checks used simulators or emulators.
