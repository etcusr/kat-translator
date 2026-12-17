# Kat 1.4.0 for iPhone, iPad and Mac

**English** | [Русский](kat-apple-1.4.0-2026-12-15.ru.md)

Apple received both submissions on December 15, 2026, Pacific time. Each contained a single app version. Both use automatic release to all users after approval and keep the existing ratings.

| Platform | Build | Upload completed | Submitted | Status at submission |
| --- | --- | --- | --- | --- |
| iOS and iPadOS | 84 | 19:29 | 20:09 | Waiting for Review |
| Mac App Store | 90 | 19:43 | 20:30 | Waiting for Review |

The [candidate report](kat-2026-12-16.md) covers the earlier local exports. This report records the subsequent submissions. Apple had yet to approve each version at the recorded time.

## What changed

- Kat can translate both ways in a selected pair. Automatic spoken language detection requires Whisper. Quick setup checks the device and recommends translation and speech models separately. Users can still select them manually.
- On supported iPhones and iPads, the system action for translating selected text uses Apple’s local language packs. It has no access to Kat history and sends no text to OpenAI. Translating an entire web page in Safari is a separate action.
- Mac users can look up keyboard shortcuts in settings. In Online mode, sending a final transcript to ChatGPT requires separate permission. Recognition runs on the Mac and microphone audio stays there. Voice translation in Auto and Offline runs locally. The [privacy policy](https://etcusr.github.io/kat-translator/privacy/) covers both changes.

## Store and verification

The English (U.S.), Russian, Spanish (Spain) and Turkish listings have new promotional text, descriptions, keywords and release notes on both platforms. Each platform has its own review notes. We reopened all 16 galleries to check the order of 92 screenshots. Each language has five iPhone, eight iPhone Duo, five iPad and five Mac screenshots. New setup and language screens account for 32 of them. The other 60 remain current.

The final signed packages target iOS 18.0 and macOS 27.0 or later. Checks covered the archive and export signatures, matching executable UUIDs, both iOS extensions, the Mac sandbox, the VoxNexus model checksum, 71 iOS frameworks and 143 Mac Mach-O files.

The repeat run passed 485 of 488 Swift tests and 263 of 264 Python tests. Three Swift tests and one Python test were skipped. No tests failed. The new screenshots came from Mac and simulator runs. This submission check included no new full test on a physical iPhone or iPad.

Xcode reported 71 dSYM upload warnings for iOS and 142 for Mac. All warnings mapped to bundled dependencies and helper binaries. The main apps and both iOS extensions have matching symbols. Some dependency frames in crash reports may lack function names or line numbers.
