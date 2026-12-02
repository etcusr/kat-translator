# E09: independent audit of the actual app gate

**The scoped functional PASS is supported.** All 32 consistency checks of the retained evidence passed: four XCTest cases passed without skips, and the complete output strings extracted from the log match the app/native output artifacts. This was an evidence audit, not a new test execution.

The audit checked six scalar outputs and token-ID arrays, observed beams `3/5/5/3/5/5`, a separate ready `[8,18]` batch with beam5, MPS/FP16, exact bundled worker identity, and app PID 35422 loading the embedded OpusRuntime. The three changed current sources match their build copies; the test append preserves the complete former prefix.

The full before/after inventory receipts are byte-identical: **25,511 = 24,179 OpusPython files + 1,332 standalone Python files**. The existing runner records preservation of 1,413 source files, four settings, ten resource pins and 28 model files. This reviewer did not repeat model or full-runtime hashing; it independently checked the receipts, verification code, three changed sources and the small bundled worker.

The app tests establish request-level cancellation and exact recovery in the same worker. Active-generation cancellation belongs to the separate direct bridge evidence. Text exercises the ready API/router; OCR exercises ImageTranslationSession with supplied text blocks/boxes, without Vision recognition. RU→DE still contains the known locks→Burgen and package-opening→Autopsie errors. Technical parity is not error-free translation quality, and six route cards are not broad UK/BE quality acceptance.

No new contradiction requiring an E09 stop was found. The gate does not establish speed, audible Voice latency, ASR/TTS, physical-phone behavior, production installation/update, Store/Compatible15 acceptance or publication. Complete pins, consistency results and qualifications are retained in `audit.json`.
