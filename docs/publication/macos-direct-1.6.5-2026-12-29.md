# Kat translator — macOS Direct 1.6.5 (140)

[Download ZIP](https://github.com/etcusr/kat-translator/releases/download/macos-v1.6.5/Kat-translator-1.6.5-build140-mac-arm64.zip) · [Release](https://github.com/etcusr/kat-translator/releases/tag/macos-v1.6.5) · Apple Silicon · macOS 27+

## Translate while recording

Click the microphone in the main window or open quick input with ⌥1. Kat shows the transcript and translation as phrases become available. Click Stop to finish the last phrase. A short utterance may appear in one piece at the end. Automatic copying in quick input and speech playback wait for the full translation.

For local translation, enable “Translate during recording” and turn off memory saving in Settings. Optional verification runs recognition over the entire recording again. Online translation still waits until Stop.

## Update

Install from Kat’s update prompt or replace only Kat translator.app in Applications. If you have build 137 or 138, close Kat Settings before clicking Install and Relaunch.

## Verification

The extracted app passed Gatekeeper, Developer ID signature, notarization ticket, protected storage and bundle privacy checks. All files in the extracted app have the expected read and execute permissions. Sparkle verified both the archive and the update feed. OfflineCore had 581 passes, 3 skips and no failures.

On M1 Max, a 77-second replay through Whisper and VoxNexus showed five updates in quick input before Stop. Accelerated 10-minute replays using TinyASR and Whisper preserved all 205 phrase markers in both languages and in order. [Test method and limits](../benchmarks/desktop-live-dictation-2026-12-28/README.md)

Build ID `mac-f835fc1fdb9fa393` · ZIP 633 655 908 B · SHA-256 `c4ae7c96dac9549b2aab346ac5f8aadc5d17532e2ad89cc3f5f5799db74dd759`

[Source 5393122c](https://github.com/etcusr/kat-translator/commit/5393122c6fbd43eb5657adf54265138da015cca6) · `KAT_MAC_DIRECT_UPDATES=1` · `KAT_MAC_PROVISIONED_DIRECT=1` · `KAT_MAC_DIRECT_UPDATE_VERSION=1.6.5` · `KAT_MAC_DIRECT_UPDATE_BUILD=140`
