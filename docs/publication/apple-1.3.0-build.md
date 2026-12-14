# Kat 1.3.0 for Apple platforms

Release profile for iOS and iPadOS build 80 and Mac App Store build 83 on Apple silicon. The release used Xcode 27.2 with the Metal toolchain, CMake, Python 3.11 and stable Rust. Prepare the [base runtime sources](https://github.com/etcusr/kat-translator/releases/tag/dependency-sources-2026-10-14) and native libraries as described in the [build instructions](../../README.md). Minimum versions are iOS 18 and macOS 27. Keep signing settings local.

Run these commands from the repository root before generating the projects.

```sh
python3 scripts/prepare-speech-recognition.py
rustup target add --toolchain stable aarch64-apple-ios aarch64-apple-ios-sim aarch64-apple-darwin
python3 scripts/build-tinyasr.py --source Dependencies/sources/tinyasr
bash scripts/build-vox-runtime.sh
```

The FluidAudio overlay supplies the English Pocket voice implementation. The TinyASR builder checks the included Rust sources and licenses and downloads the pinned Silero VAD data. Only three test paths in `tinypar.rs` are relative in this copy. Omit `--source` to fetch the original pinned revision. Recognition packs are separate downloads.

**Powered by VoxNexus**. Obtain the [VoxNexus MT 0.6B Q4_0 model](https://huggingface.co/voxnexusai/VoxNexus-MT-0.6B-GGUF) under its applicable terms. Set `VOX_DIR` to a directory containing the unmodified GGUF, `LICENSE`, `NOTICE` and `GEMMA_TERMS`. Check the registration requirements before distributing the model.

For OPUS Tiny use a clean Python environment with CTranslate2 4.8.2, PyTorch, Transformers, safetensors and SentencePiece. The scripts fetch two pinned Helsinki-NLP models, convert them offline and verify the resulting archive against both catalogs.

```sh
w=.build/opus-tiny
mkdir -p "$w"
python3 scripts/models/opus-tiny/tools/fetch.py "$w"
HF_HUB_OFFLINE=1 TRANSFORMERS_OFFLINE=1 python3 scripts/models/opus-tiny/tools/convert.py "$w"
python3 scripts/models/build-opus-tiny.py "$w/small" "$w/Kat-OPUS-Tiny-RU-EN.tar.bz2"
python3 scripts/compact-translation.py prepare "$VOX_DIR" "$w/Kat-OPUS-Tiny-RU-EN.tar.bz2"
python3 scripts/assemble-ios-notices.py --check
python3 scripts/generate-project.py
```

Archive the regenerated iOS `OfflineTranslator` scheme in Release. The two translation packs use on-demand resources on iOS and ship inside the Mac app. For the sandboxed Mac profile, set your Apple team locally and run `KAT_MAC_STORE_VERSION=1.3.0 KAT_MAC_STORE_BUILD=83 bash scripts/archive-macos-appstore.sh export`. This regenerates the store project and its Info.plist separately from the direct-download build. Do not rely on checked-in project files for this profile. Model weights and signing identities stay local.
