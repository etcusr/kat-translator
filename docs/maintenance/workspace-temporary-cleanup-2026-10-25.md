# Workspace temporary-output cleanup — 25 October 2026

Scope: inspect the whole working directory, not only `.build`; remove confirmed unused experiment copies and reproducible intermediate output. Preserve models, reports, build prerequisites, source, signing and the three-release retention policy. No application or Store change, build, upload or push.

## Removed

| Category | Allocated size of removed paths |
| --- | ---: |
| Python compilation experiment | 1.472 GB |
| VoiceGarden prototype output/environment | 0.195 GB |
| OPUS Vulkan probe output | 0.189 GB |
| Index experiment Swift cache | 0.031 GB |
| Android intermediate libraries/native objects | 1.836 GB |
| Swift package/import-tool caches | 0.404 GB |

Removed 25 explicitly enumerated ignored trees, totalling 4,126,789,632 allocated bytes. Actual available-space gain was 3,276,800,000 bytes; APFS sharing and other disk activity make the figures differ.

- Python bytecode experiment: removed copied `IndexPython`, `OpusPython` and Python standard library under `.build/pyc-bench`. Current packaging reads the frozen runtimes in `Dependencies/build`; preparation scripts still have their separate source environments. The experiment log, Wayu dictionaries/assets and bespoke top-level Python entrypoints are retained. No deployed runtime was removed.
- VoiceGarden: removed the stopped prototype's compiled Rust `target` and small Python virtual environment. Retained prototype source, Cargo lockfile, source packages, Rust toolchain, voices, audio and reports. Python environment metadata is saved for recovery.
- OPUS/Vulkan: removed only CMake build output. Pinned vendor source, conversion scripts, models and measured results remain; `scripts/android/opus-gpu/build.sh` can recreate the output.
- Android: removed selected intermediate native-library copies/local lint AAR. Kept all final APK/AAR outputs, test results, assets, source edits, Gradle dependency cache, SDK/NDK/JDK and prepared `.build/android-media` inputs. Preserved the entire `.cxx` tree after finding that the OPUS/Vulkan research CMakeLists directly links its CT2 static libraries. The next packaging/compilation pass recreates deleted intermediates; no downloads of dependencies were forced.
- Swift: removed explicit compiled-module/intermediate caches under `shared/packages/OfflineCore` and `Tools/LocalModelImport`, plus the old Index experiment's Swift cache. Current app products and dependency checkouts remain.

## Preserved and why

- Model store and every model file outside the deletion manifest, including research model copies; no `.onnx`, `.gguf`, `.safetensors`, `.mlmodel`, `.pt`, `.ckpt` or media files were allowed in deletion targets.
- Current Index/OPUS/Wayu preparation environments: `prepare-index-mlx.py`, `prepare-opus-gpu.py`, `build-macos-runtimes.sh` and `bundle-macos-runtimes.py` still reference them. Their metadata remained unchanged.
- All XCTest result bundles and test media. Apparent large test folders often contain reports, models or both.
- `dist/licensing` contains source-delivery archives; `.github-publish` contains historical source/Git backups. Neither was treated as temporary junk.
- Dependencies, Android tools, signing material, release packages and retained Apple archives. No installed application or data container was touched.

## Evidence and verification

- Read active build/packaging callers; no references to `pyc-bench` were found in the inspected executable source/scripts outside the cleanup evidence. The production bundler explicitly uses `Dependencies/build` instead.
- No relevant compiler, Gradle, Python experiment or Kat process was running at the process check.
- Initial cleanup stopped on a Finder-created `.DS_Store` after two test caches and part of a Python copy were removed. Remaining files were inspected, `.cxx` was excluded before reaching it, and cleanup resumed with bounded retries only for Finder metadata.
- Every target was ignored, without tracked descendants or incoming repository symlinks. Deletion did not follow symlinks.
- Preserved 119 files containing logs, environment metadata and entrypoints before deletion; hashes matched the originals.
- All 2299 tracked-file hashes remained unchanged during deletion, including the two unrelated Android edits.
- Metadata of 621879 remaining files/symlinks across the workspace was unchanged; Finder `.DS_Store`, Git internals and the cleanup's own evidence directory were excluded.
- SHA-256 matched for all 11 retained DMG/IPA/PKG/APK/AAB packages under `dist`.
- Detailed local manifest, inventory, preserved files and checks are in `.build/test-env-cleanup-2026-10-25` and are not published.
- Full rebuild/device acceptance was not performed: this task deletes generated output, and does not change runtime behavior. Reproducing the retired VoiceGarden Python environment would require reinstalling its recorded packages.

Validation: documentation parity (2 tests), Mac runtime input/bytecode rules (3 tests) and whitespace/diff checks passed. The large local metadata snapshot was gzip-compressed with its uncompressed SHA-256 verified, preserving the evidence without retaining another large temporary JSON.
