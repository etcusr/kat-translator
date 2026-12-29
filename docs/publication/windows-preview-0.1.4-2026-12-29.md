# Windows Direct Preview 0.1.4 (51)

**English** · [Русский](windows-preview-0.1.4-2026-12-29.ru.md)

[GitHub Release](https://github.com/etcusr/kat-translator/releases/tag/windows-preview-v0.1.4-51) · [bc6e04fa](https://github.com/etcusr/kat-translator/commit/bc6e04fa43c3c51611117951dad9f8e6a5acdb02)

The installers target Windows build 19041 or newer and include .NET Desktop. Models are downloaded separately. The installers have no Windows publisher signature. Compare SHA-256 with SHA256SUMS on the release page and leave Windows security protections enabled.

In a source-level run on Windows 11 ARM64, Index 9B translated Ukrainian into Russian and Russian into Ukrainian offline. Both architectures passed checks for automatic Ukrainian language identification, OCR on a Ukrainian test image and language selection. The online test covered request preparation without contacting the service.

Both editions were installed over 0.1.3 (50) on Windows 11 on Arm. The x64 edition ran under emulation. We checked 453 files on each architecture before and after the upgrade. In an isolated test profile, hashes matched for six files covering the main and target languages, application settings, history preferences and entries, a model marker and the VoxNexus model.

In another WPF editor, we selected part of a line and pressed Alt+1. Kat received exactly the selected text and displayed an offline Russian translation. With no selection the editor opened empty. This test did not cover Telegram or other apps whose access to selections depends on their UI Automation implementation.

Both feed signatures passed verification against the existing public key in Windows and through OpenSSL. The client accepted the update from 50 and excluded 51 from repeat offers. These checks used local files. We did not test a physical x64 PC.

| Architecture | Bytes | Installer SHA-256 | Update feed |
| --- | ---: | --- | --- |
| [ARM64](https://github.com/etcusr/kat-translator/releases/download/windows-preview-v0.1.4-51/kat-translator-0.1.4-51-arm64-setup.exe) | 74994903 | `faa332998dcd896959d7894afaafcf6335f92465190277347f4550b22de56eed` | [windows-preview-arm64.json](https://etcusr.github.io/kat-translator/updates/windows-preview-arm64.json) |
| [x64](https://github.com/etcusr/kat-translator/releases/download/windows-preview-v0.1.4-51/kat-translator-0.1.4-51-x64-setup.exe) | 79218914 | `23ec0de9599bda26ba5fcb6edc88d5fea25a0434c7c89ce7dd70dac4cce6403a` | [windows-preview-x64.json](https://etcusr.github.io/kat-translator/updates/windows-preview-x64.json) |
