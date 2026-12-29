# Windows · Image translation, history and literal data · 29 December 2026

**English** · [Русский](README.ru.md)

Development work after Windows Direct Preview 0.1.2 (49). The reference source is [the previous Windows check](../windows-routing-2026-12-29/README.md), commit `7b9cf6e8`. The public installer, model files and update feeds are unchanged.

## Changes

- JPEG orientation is applied to source pixels once, including all reflected orientations. The same coordinates drive OCR, previews, export and optional retention. The rotated path uses a strip of up to 65,536 BGRA pixels in addition to the result. Unreadable or invalid optional orientation metadata falls back to the original view.
- OCR groups detector components by the common vertical band before padding. Normalizing absolute edges avoids rejecting touching rows because of floating-point addition. Actual overlap still blocks structured layout. Opaque samples skip compositing over white. The line tensor and label IDs are reused inside one recognition operation. A narrower line clears its padding.
- Reordering a completed offline image uses the original lines for that image and language pair. The two-way setting and actual source direction are retained. The same sequence requires no new translation, no duplicate record and no replacement of edits. Cancelled or failed changes restore the picker. A two-way retry with the same OCR model and dictionary avoids the second inference.
- The overlay copies only painted rectangles into a clone of the original. Transparent images appear over white. Hit testing uses the same half-open bounds as rendering. Opted-in source and translated PNG encoding runs on workers. PNG export writes a temporary file next to the destination and checks cancellation before replacement.
- History reads and writes JSON as a stream. Text, voice and image records commit under the existing lock on a worker. Full-text search ignores case and matches either field after a 130 ms typing delay. A change of page invalidates pending previews and media actions. The UI builds at most ten cards at once and limits thumbnails to 240 × 140. The preview keeps joined Unicode characters intact.
- Auto and Offline return literal-only text locally before language detection or model loading. Explicit Online keeps its original route. Both local engines check literal data again after a length retry. Splitting keeps signs, currency, percent and common units with the amount. This also applies to English speech fragments.
- Repeated language searches with the same matches reuse the current rows. Enter prefers a code, a unique result or a unique full name. The fallback Windows player retries Stop until a cancelled synchronous playback returns. Normal fragments have no added delay. Settings and language popups use the current monitor work area. Quick setup lets long action labels wrap and resets scroll on navigation.

## Reproduction

Use the [Windows build instructions](../../../apps/windows/README.md) with the matching native libraries in an isolated test environment. Run the following in the published smoke directory. The dedicated UI fixture uses its own settings and temporary history.

```powershell
.\Kat.Smoke.exe --translation-model-routing
.\Kat.Smoke.exe --index-route-self-test
.\Kat.Smoke.exe --ocr-reading-order
.\Kat.Smoke.exe --literal-text $vox
.\Kat.Smoke.exe $vox --ocr $fixtures
```

From the repository root, use `dotnet run --project apps/windows/Kat.UiSmoke -c Release -p:KatIsolatedPackageFixture=true`. The OCR fixtures are 1050 × 160 BGRA files with the English and Russian library-opening sentences in `Kat.Smoke/Program.cs`.

## Results

The development source through `30a8e2a3` was tested in Windows 11 ARM64 in UTM with .NET 10.0.16. All 24 changed C# and generated JSON files matched the workspace by SHA-256. Both Release builds passed 23 smoke invocations and the isolated WPF suite. x64 ran under Windows emulation. CS0162 warnings remain for code excluded by build constants.

| Check | Observation |
| --- | --- |
| JPEG and overlay | All eight orientations, invalid orientation, cancellation, every decoded pixel across strip boundaries, PNG round trip, transparency outside labels, interrupted export and successful replacement passed |
| OCR layout | 49 component arrangements passed. The separate table and column tests accept touching rows and reject one-pixel overlap |
| Real recognition | PP-OCR with ORT 1.28.3 read the two English and Russian fixtures exactly. VoxNexus output matched the respective translation of the reference text |
| Text | 24/24 language probes and 9/9 literal samples passed. Routing covered explicit Online, two-way, no language detector, long numeric input and mixed prose. Index split policy was tested without running 9B inference |
| Interface | History paging, search past the preview, deleting the query, closing with a pending search, compound emoji and corrupt history passed. The 380 × 310 setup layout test checked scrolling and wrapped actions. Fallback playback used a fake device that ignores the first Stop |

### Allocation and timing

Managed thread allocations exclude native WPF and ORT memory. These figures do not represent total application memory.

- The same warmed ARM64 read of 40 synthetic history entries (about 1.93 MB JSON) allocated 9,233,576 bytes on the previous build and 1,480,280 bytes on the current one, about 84% less. The previous build used the same read fixture inserted in its UI test harness. x64 on the current build allocated 1,479,832 bytes.
- Compositing three rectangles in an 800 × 500 image allocated 1,601,456 managed bytes for a 1,600,000-byte frame. Removing the second frame saves 48,000,000 bytes at the 12 MP input limit. This last number is calculated. Reusing the warmed OCR line buffer for 64 lines allocated zero bytes on the measured thread.
- The scalar reference and new sampler produced identical floats across the opaque and translucent crops tested. Median time over seven alternating runs of four opaque 320 × 192 crops fell from 6.58 to 3.97 ms on ARM64 and from 23.25 to 12.19 ms on emulated x64. These are preparation times only.
- An isolated ARM64 harness called `OcrEngine.RecognizeDocumentAsync` on 18 local synthetic fixtures at 1050 × 160 for cs, de, en, es, fr, id, it, ja, ko, ms, nl, pl, pt, ru, th, tl, tr and zh. Total elapsed seconds in run order were 7.335 (previous), 6.968 (current), 6.523 (current), 6.764 (previous). Text digests and line counts matched in 36/36 comparisons. The small set measures consistency. Only the two reference sentences above were checked against expected text.
- The ARM64 language picker measured seven queries with a dispatcher flush per change. The three run medians were 268.7, 327.4 and 329.8 ms before, and 341.4, 309.9 and 278.5 ms after. Run variability prevents a reliable overall speed claim. The WPF test also verified row reuse and exact-name selection with an unchanged result set.

No live online translation, user recordings, physical x64 PC, installation or update was involved.
