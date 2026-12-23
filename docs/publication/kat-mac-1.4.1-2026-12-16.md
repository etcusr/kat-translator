# Kat translator 1.4.1 (93) for the Mac App Store

**English** | [Русский](kat-mac-1.4.1-2026-12-16.ru.md)

On December 16, 2026, Pacific time, the upload to Apple completed at 20:34. The version went to App Review at 23:36. App Store Connect showed **Waiting for Review**. The submission contained only macOS 1.4.1 (93). At submission, 1.4.0 (90) showed Ready for Distribution. The iOS release remains unchanged.

The update will reach all users automatically after approval and keep the existing rating. English, Russian, Spanish and Turkish received new descriptions, promotional text and release notes. After reloading the page we verified all four listings, review instructions, URLs, retained keywords and the order of the 24 screenshots.

## Changes

- Select text in a compatible app and press ⌥1 or choose Kat from the Services menu. The source app handles the shortcut. If it cannot pass a selection, copy the text and press ⌥3. The prompt to access other apps belongs to direct build 92.
- Image places the original and translation closer together, fits long captions and enlarges a translation on click. With ChatGPT connected, translate a screenshot into your primary language while keeping your conversation pair.
- Voice groups both checkboxes. For supported languages, switch from two TinyASR buttons to one microphone with Whisper language detection.

## Verification

Built from `f0aca98d3282` for Apple Silicon on macOS 27 or later. Signed package `Kat-1.4.1-macOS-93.pkg` has SHA-256 digest `3cfffad2824306f8348ef14c79d227407575884388f2769305373442f526b599`.

- Checks covered both the archive and the export, including signatures, App Sandbox, helper processes, the selection service, main app symbols, bundled models and licenses. The audit covered 143 Mach-O files. All nine privacy manifests matched build 90. The Mac App Store target kept the same 94 source files and 152 resources.
- Swift passed 485 tests and skipped three requiring extra fixtures. The Mac suite passed 57 core tests and two voice tests with local samples. An early run failed selection language and image checks. Both passed in isolation, in two full runs and in a replay of the original order. The initial cause remains unknown.
- Of 265 Python checks, 263 passed. One skipped test depended on the Python 3.11 path and passed separately with the packaged interpreter. One iOS file list fixture still failed. The actual iOS and Mac target membership matched builds 84 and 90 in separate checks.
- Uploaded six 2880 × 1800 screenshots each for English, Russian, Spanish and Turkish. The new Voice and Image screenshots use sample content. Checks for build 93 excluded an in-place upgrade, live microphone, live ChatGPT traffic and pressing ⌥1 in a third-party app.
- Xcode confirmed the upload. Missing debug symbol warnings covered 142 helper modules. Each warning was matched to its binary. The main app symbols matched its UUID.
