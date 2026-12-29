# Kat for Windows · Direct Preview

**English** · [Русский](README.ru.md)

[Download Kat](https://etcusr.github.io/kat-translator/?language=en#download) · [Release 0.1.4 (51) and checksums](https://github.com/etcusr/kat-translator/releases/tag/windows-preview-v0.1.4-51)

## Install

1. Check **Settings → System → About → System type**. Use **x64** for a 64-bit Intel or AMD PC, or **ARM64** for an Arm PC. The installer requires Windows build 19041 or newer. We tested on Windows 11 Arm, including x64 under emulation. Physical x64 PCs, microphones and speakers still need testing.
2. Download the matching EXE from the official site. In PowerShell, run `Get-FileHash .\kat-translator-0.1.4-51-x64-setup.exe` with your file name and compare the result with SHA256SUMS on the release page. **These installers have no Windows code signature.** Windows may report an unknown publisher or block installation. Leave system protections enabled. Kat does not require developer certificates.
3. Run Setup for your Windows user. The .NET runtime is included. Choose your languages in Kat. For offline translation, download Index in the model settings or import an authorized copy of VoxNexus MT 0.6B Q4_0. Kat checks the file size and SHA-256. The installer contains neither translation model. Download the speech, voice or image models you need before going offline.

**Live voice translation.** Click the microphone in the main or quick window. In local mode, Kat adds to the transcript and translation while you speak. Stop recording to finish the text. Online translation starts after you stop. [How it works](../../docs/benchmarks/desktop-live-dictation-2026-12-28/README.md).

**Keyboard shortcuts.** In the Alt+1 window, open the language picker and type a code such as `ru` or a language name. Enter selects an exact code or the only match. The footer shows your configured translate shortcut. If a voice is unavailable, hover over the speaker icon for details. [Windows tests](../../docs/benchmarks/windows-interaction-2026-12-29/README.md).

Offline translation reuses completed identical paragraphs within one request and keeps spacing and indentation between them.

**Main language.** In Settings → Quick setup, select your main language and click **Save languages**. Switching the working pair or requesting language packs for it keeps your selection. Images default to automatic language detection with your main language as the target. An explicit pair takes precedence. Still WebP images require a Windows decoder.

**Ukrainian.** Translate text online or with a downloaded Index 9B model. VoxNexus does not support Ukrainian. For text recognition on images, install the shared East Slavic OCR pack.

**Selected text from other apps.** Select text and press Alt+1. Kat can read the selection if the other app exposes it through Windows UI Automation. Otherwise the editor opens empty and you can paste text manually.

**Quick setup.** The target selector changes the first pair immediately. Use **Add target language** for extra languages. Returning from model management keeps the draft. An interrupted model download can resume twice during the same session. Local imports still check the staged files before replacing the installed copy. [Windows checks](../../docs/benchmarks/windows-transfer-2026-12-29/README.md).

**Translate a screen region.** Press Alt+2 and drag to select an area. Kat opens the translated image. Choose Compare to show the original beside it, or Text to edit the translation. Copy or Ctrl+C copies the full-size translated image in either image view and the edited translation in Text. When text is selected, Ctrl+C copies the selection. If labels cannot be placed reliably, Kat shows the text.

**Images and history.** Kat reads the camera orientation of local JPEGs. In offline image mode, try Table or Columns to change the reading order. An unconfirmed structure falls back to the ordinary order. If the lines stay in the same order, your edits are preserved. In History, search the full original or translation, including text beyond the preview. The arrows move through ten results at a time.

In the main window and Alt+1, an exact language code or an unambiguous full name works with Enter. Offline and Auto preserve standalone numbers, web links and email addresses without invoking translation. [Test cases](../../docs/benchmarks/windows-images-2026-12-29/README.md).

**Alt+1 and models.** Use the expand button in the compact window to edit the selected text. Esc during translation cancels the request and keeps the draft. Press Esc again after cancellation to close the window. With automatic source detection, Kat checks the actual pair before offering local setup. Index requires at least 11.5 GiB of usable RAM and a passing benchmark. [Details](../../docs/benchmarks/windows-routing-2026-12-29/README.md).

**Text and speech.** After a failed translation of selected text, Alt+1 shows the editor and lets you retry. Changing the input or language pair clears the old text result. When a two-way translation reverses direction, the speaker uses the actual source language. [Windows quality checks](../../docs/benchmarks/windows-quality-2026-12-29/README.md).

## Updates and data

Kat automatically checks for a newer version once a day while it is running. You can turn this off or check manually under **Settings → About**. A declined version can be offered again after one week. Kat verifies the signed release information and the downloaded installer before opening it. In build 47, close Settings, choose Quit Kat from the menu and confirm installation in Windows. Starting with build 48, Kat asks to quit when it opens the installer. Save your work before agreeing. Windows still requires confirmation to install.

Your settings, models and local history live in `%LOCALAPPDATA%\Kat translator`. Setup keeps them during updates and removal. Only install one architecture for normal use. Both share the same data directory. Audio and images are processed locally. Online translation requires separate consent to send text.

## Build from source

Use the repository root, Windows 11, .NET SDK 10.0.405, Visual Studio C++ tools, Windows SDK, LLVM, CMake and Ninja. Start in the Visual Studio developer prompt for your target. The following example uses ARM64. Replace it with x64 for Intel or AMD.

```bat
apps\windows\build.cmd arm64 C:\src\voxnexus-mt.cpp
apps\windows\build-voice.cmd arm64 C:\inputs\whisper-v1.9.6.tar.gz
apps\windows\build-ocr.cmd arm64 C:\inputs\onnxruntime-win-arm64-1.28.3.zip
apps\windows\build-index.cmd arm64 C:\inputs\llama.cpp.tar.gz
apps\windows\build-speech.cmd arm64 C:\inputs\sherpa.zip C:\inputs\silero_vad.onnx
apps\windows\build-tiny.cmd arm64 Dependencies\sources\tinyasr C:\inputs\tinyasr-vad.onnx scripts\tinyasr-files.json C:\rust
```

- Use [VoxNexus MT v0.1.3](https://github.com/VoxNexusAI/voxnexus-mt.cpp/tree/356d5e133bf24fa831c792bbe7996dfb415f37af) and the [Whisper source lock](../../Dependencies/android-media.lock.json). Pass a verified local model as the third argument to build.cmd for the inference smoke test.
- The [Index notice](native-index/NOTICE.txt) identifies the llama.cpp archive and model card. Put Index-Model-Card.md and Index-Model-LICENSE.txt beside that archive. The OCR build also builds language detection from the shared fastText source.
- See [speech inputs](native-speech/NOTICE.txt) and [CMake checks](native-speech/CMakeLists.txt) for the architecture-specific Sherpa archive and its adjacent header and notices. Use the original release archive name. The speech and OCR workers use different ONNX Runtime versions.
- The [TinyASR worker](native-tiny/NOTICE.txt) uses the matching shared sources and its own VAD. The build script expects Rust 1.99.1 on an ARM64 Windows build host with both targets, rustup and cargo directories and the offline dependency cache under the supplied Rust root.

Run `.build\windows-arm64\desktop\KatTranslator.exe` for development. The normal development build has no public update channel. [Direct packaging](direct-packaging/BUILD.md) describes the separate installer build.
