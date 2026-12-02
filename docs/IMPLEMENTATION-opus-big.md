# Optional OPUS Big translator

**English** | [Русский](IMPLEMENTATION-opus-big.ru.md)

**Current scope (1 December 2026):** the legacy EN↔RU/UK/BE package uses PyTorch Metal FP16 on modern Mac and CTranslate2 CPU INT8 on iOS/Android. The separate catalog now contains 54 OPUS direction packages, including direct pairs without EN, using CT2 CPU on all three platforms. Initial translation selection is Auto; saved manual choices persist. See [current state](CURRENT_STATE.md), [direction integration](android/benchmarks/2026-10-13-opus-directions/README.md) and [Mac legacy-package GPU evidence](benchmarks/mac-opus-gpu-release-2026-10-12/README.md).

## E09: a separate RU↔EN scalar profile

Mac PyTorch Big uses beam3 only for RU↔EN scalar calls. The other four scalar directions and every ready group retain beam5, including Text/OCR batch8. Weights, language markers,480/512 limits, EOS and sampling=false are unchanged. Beam1 stopped after a substantial condition error; unrelated parameters are not swept without a new measured bottleneck.

After100 unique cases, functional transfer and three fresh actual Engine.run pairs, beam3 is selected: pooled latency−10.35%, drift−0.40%, p95 817.95→646.19ms. Four actual application checks confirmed exact outputs, observed kwargs/token IDs, ready batch8/beam5 and the next request after cancellation. App cancellation is checked at request level; active-decode observation belongs to the separate functional bridge. Shared translation-quality errors remain.

The worker source is common to Direct/Store/Compatible, requiring separate E11 packaging gates; the modern host on macOS27.2.1 does not validate macOS15. Full Voice, physical devices and production update are not established here. [E09 report](benchmarks/translation-e09-decoding-2026-12-01/README.md).

## E06: two prepared native directions on Mac

Mac catalog directions retain up to two successfully prepared native contexts, with bounded LRU eviction before creating a replacement. PyTorch Big already retains both directions and is unchanged. The cache key includes generation/root/package/direction/receipt SHA; current package checks and model identities are preserved. Explicit unload and model/root changes clear the cache. Active scalar/ready work pins its context; warning/critical pressure reduces effective capacity to one and frees inactive entries at safe queue checkpoints. Returning to normal permits later lazy loading, without eager preparation. The shared owner also preserves cancellation that arrives before activation, using a submission epoch; iOS still uses capacity one.

The same CPU4.6 native binary, weights, beam five and scalar timing inputs gave52.1–53.4% lower full request time in three hosted pairs, with−1.79% control drift. The p95 was249.89→134.97ms for120 paired requests per variant. Sampled app footprint rose by264.75MiB; this is a measured memory cost, not a memory reduction. Eleven functional tests and seven measured test executions passed; all322 timed-block outputs match, including the shared09:10 translation error. Pressure injection verifies owner behavior, not OS delivery; full Voice, phone and in-place update acceptance remain E11. [E06 evidence](benchmarks/translation-e06-residency-2026-12-01/README.md).


## E05: bounded translation of ready segments

Text and image OCR opt in to `TranslationBackend.translateReady`. The modern Mac PyTorch Big worker translates up to **eight** ready segments per call; Mac native CT2 catalog directions translate up to **two**. Both use a **960-token total input budget**, at most **480 input tokens per segment**, beam five and a **512-token output limit per segment**. They operate on work already available within the request; no timer or queue waits for additional input. Voice, Quick, audio import and preview keep scalar calls. iOS and the legacy native Big route retain the serial fallback, including when a caller uses the ready API.

The shared planner keeps source order, paragraph boundaries, per-item progress and OCR scene guards. EOS is required for every item. An item that exceeds the output limit is split and retried individually; successful neighbours are retained. Cancellation discards the cancelled batch's items, and the next request can reuse the backend. Existing routing, retention leases and explicit unload remain in effect. E05 does not implement a two-direction native cache.

The Python wire command is `run_batch` with ordered `texts`; its ordered item statuses distinguish successful translations from items requiring retry. The native ABI is `ot_opus_run_batch_direction` in `shared/native/OpusRuntime/{OpusRuntime.h,OpusRuntime.cpp,exports.txt}`. Swift, the packaged `shared/native/OpusGPU/opus_gpu.py` worker, and the native framework must come from matching E05 sources. Rebuilding Swift against an older framework cannot supply the new native symbol. For a full dependency rebuild, `bash scripts/build-opus-runtime.sh` builds all three Apple slices using the existing pinned CT2/SentencePiece sources and preserves the previous generated XCFramework. The accepted E05 installation replaced only the local Mac dependency slice with the tested bridge and retained its exact rollback; it did not replace iOS slices. [Mac build requirements](macos/README.md).

All seven selected hosted Mac tests passed, including real Big and native-direction ready calls, scalar routing, cancellation and reuse. This establishes functional integration on the tested Mac fixtures; translation quality remains a separate corpus review. It does not establish physical-iPhone acceptance or a production app installation/publication. The [E05 report](benchmarks/translation-e05-batch-2026-12-01/README.md) separates experimental throughput, confirmation runs, full outputs, quality changes and app acceptance; its reproduction guide records the retained inputs.

## Historical initial EN-package integration

The rest of this document records the original Apple EN-package integration, its old defaults, UI and paths. It does not describe the current Auto planner or the full direction catalog.

OPUS Big is an additional model choice on macOS and iOS. The language-setup download plan recommends OPUS for Russian ↔ English; adding further languages retains the broad-coverage Index/Qwen recommendation. The recommendation is applied only when the user starts that plan. Existing users' selections and the fallback default (Index) are preserved, and the Index native runtime is unchanged. The package supports English ↔ Russian, Ukrainian and Belarusian (six direct directions). It does not silently pivot between the three Slavic languages. Same-language input follows the existing passthrough behavior.

The model information describes the smaller download, lower memory use and offline operation, together with the limits on complex-text quality. The language picker and model information list only the four supported languages.

## Files and runtime

- `App/Resources/opus-package.json` pins all 12 downloads by revision, exact size and SHA-256. The complete package is 492,650,422 bytes. Both directions, both pairs of SentencePiece tokenizers, vocabularies and licenses are required.
- Original weights: Helsinki-NLP `opus-mt-tc-big-en-zle` and `opus-mt-tc-big-zle-en`. Public INT8 conversion: `crash-sv/scribe-translate-ct2`, revision `366ea5f4bd2bc417a7430006408a0c6cd72a9f91`, CC BY 4.0.
- CTranslate2 4.6.0 (`617405f4b050e994e829d527da6caa0e0030afe7`) and SentencePiece 0.2.1 (`31646a467d2051eb904e0b45de3a73e91fe1c1e3`). Native CPU INT8_FLOAT32 with Ruy and Accelerate, four threads and beam size five. This is distinct from the earlier Python/Metal OPUS benchmark.
- `scripts/build-opus-runtime.sh` builds arm64 Mac, iOS and simulator frameworks. It never rebuilds or replaces the Index runtime. `mobile-cancel.patch` adds cancellation checks to greedy/beam decoding and respects the caller's Apple deployment target. Runtime and model license notices ship in `opus-notices.json`.
- `RoutedTranslationBackend` chooses the engine and unloads the previous model when switching. The original native CT2 path loads only one direction's weights at a time. Voice, text, camera/image and macOS integration use the same route.
- Input is segmented by source sentences and paragraphs, then split further to fit 480 tokens. End-of-sequence is required; hitting the output limit causes a retry with smaller source fragments. Truncated output is never accepted as a complete translation. No network is used during inference.

## Download and preloading

`OpusPackage` uses existing resumable `ModelDownloader` instances and the verified atomic `PackageStore` installer. Readiness requires the complete package, not just the first model. The models page exposes one aggregate download/pause/cancel/remove row. Background download completion can assemble the full package.

The local device-preload path is `Documents/DevelopmentModels/opus-big/{en-zle,zle-en}`. Files are checked against the same download manifest before being installed in `Application Support/OfflineTranslator/TranslationPackages/opus-mt-big-en-zle-int8`. Only this staging folder is removed after successful verification. Existing Index/ASR/voice files are reused and preserved.

## Validation

The isolated lab at `/Users/USER/Downloads/kat-translation-lab-2026-10-10` contains the frozen 18-text RU↔EN corpus, three native OPUS repeats, six-direction smoke checks, cancellation evidence and quality review (`OPUS-NATIVE.md`). On M3 Pro the two full articles took 10.20 s EN→RU and 4.64 s RU→EN; measured process peak RSS was 486.6 MB. These are standalone Mac measurements, not iPhone performance claims.

Core tests cover all four languages, direct-pair restrictions, default restoration and lossless segmentation. Hosted Mac tests verify routing/unloading; shared `OpusUITests` exercise actual installed weights, six directions, language filtering and model information on both platforms. Device test results are saved under `.build/opus-integration/`.

The separate Index engine comparison finished and its unchanged-project audit passed before this integration began. All 162 Index results were identical, with a median speed ratio of 1.001×. The experimental updated Index runtime is confined to the lab.
