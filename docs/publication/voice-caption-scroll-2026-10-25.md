# Voice language captions while scrolling — 25 October 2026

**English** | [Русский](voice-caption-scroll-2026-10-25.ru.md)

## Behavior

On iOS/iPadOS, Voice hides only the “From language” and “To language” captions once the reading viewport moves more than one point below its top. This includes automatic result reveal and manual scrolling. Returning to the top or bouncing above it restores them. Text mode and Mac keep their existing captions. Language names, flags, selection values and buttons remain available.

`ConversationView` observes the normalized scroll offset as a Boolean; `LanguagePairPicker` changes opacity/accessibility visibility while retaining the caption's layout space. No conditional row removal, resizing or extra animation is introduced. Automatic result reveal and user scrolling remain unchanged.

## Verification

The previous unfolded Duo screenshot reproduced the defect: 402 colored text pixels remained in the partially clipped source-caption band. The same image check after the change returns zero, at the same automatic-reveal position, without scrolling to the top before capture. Visual inspection also confirms both captions reappear after returning to the top. This is a fixture-specific visual check, not a general OCR test.

Two unfolded Duo XCTest cases passed with short and 30-paragraph prepared results: initial reveal, return to top, manual 35-point drag, return again, then Text. Source/target remain EN/RU; language-card height stays equal within one point. Captures cover each state. These are actual SwiftUI renders in an isolated simulator-only presentation build, not speech/translation benchmarks. Native Mac remained closed. The ordinary simulator build was rebuilt separately from shipping source and restored in place; no model or data container was deleted.

24 Python packaging/device/docs checks passed. Simulator Debug and shipping Release/archive/export outcomes and candidate hash are recorded in the [candidate record](ios-1.2.0-2026-10-25/README.md). The initial export is retained separately; the corrected export is `dist/store/ios-1.2.0-75-caption-fix/OfflineTranslator.ipa`, still the same unsubmitted 1.2.0 (75).

Local evidence: `.build/voice-captions-2026-10-25`, including the one-off pixel check and XCTest result; previews under `dist/store/ios-1.2.0-75-caption-fix/preview`. Updated gallery: `dist/store/ios-1.2.0-75-preview-v3/index.html`; only unfolded Voice was recaptured, other scenes retain their initial provenance. No physical-device test, Store upload/review change, push or website publication.
