# FluidAudio v0.18.8 Kat integration
Exact upstream revision 7e73ea3099706a21cf06e478c4440d1e9cdd0830 (Apache-2.0).
The old compatibility overlay is retained as historical source for previous
releases; the upstream Small Pocket 2M API now supports the same pinned model.

Run `python3 scripts/prepare-speech-recognition.py` to prepare the tag in
`Dependencies/vendor/fluid-0.18.8/FluidAudio`. The source patch is applied only
to the exact verified original hashes and checked against post-patch hashes.
It embeds the reviewed codeless SDK privacy declaration directly as a SwiftPM
resource so incremental bundle copies cannot remove it. It removes the unused
prebuilt NeMo dependency, defaults to TTS-only (ASR stays
enabled), and redacts raw text in the used Pocket Small diagnostic messages.
The product explicitly calls `ModelHub.offlineMode = true` once before ASR or
Pocket SDK initialization. Only the app's validated local model packages are
loaded; existing model hashes, voice catalog, routing and UI remain unchanged.
