# Kat translator · Android 0.8.3 (43)

**English** | [Русский](android-0.8.3-2026-12-29.ru.md)

[APK](https://github.com/etcusr/kat-translator/releases/download/android-v0.8.3/kat-translator-0.8.3-arm64.apk) · [GitHub Release](https://github.com/etcusr/kat-translator/releases/tag/android-v0.8.3) · [SHA256SUMS](https://github.com/etcusr/kat-translator/releases/download/android-v0.8.3/SHA256SUMS) · [Android Direct](https://etcusr.github.io/kat-translator/updates/android.json)

The Kat keyboard now translates phrases as you dictate. Review the result before inserting it. In editors that allow changes, you can replace selected text with the finished translation. Quick setup buttons scroll with the form in short windows. Search history by the original or the translation. Auto now considers the detected language when choosing an offline model. We also improved number handling, speech recognition and pronunciation.

Install over the previous official version. You can also check for updates under Settings → About → App updates. To send a translation back, select text in your editor, open it in Kat, wait for the result and tap Replace selection. The button requires a writable selection and an unchanged original.

## Verification

The APK v3 signature matches the certificate for 0.8.2 (42). The permission set and all 587 asset and library paths are unchanged. Checks covered 16 KiB alignment, package contents and license notices.

On an isolated Android 16 ARM64 emulator with networking disabled, we installed the official build 42, set synthetic preferences, selected the Kat keyboard and translated English to Russian. We then installed signed build 43 over it via ADB. The app UID, first install time, permissions, keyboard, languages, history limit and automatic update opt-out were preserved. The VoxNexus file and its installation receipt retained their SHA-256 digests, sizes, modification times and inode numbers. We opened the previous entry in History and verified that a new offline translation was added alongside it.

The Debug JVM suite passed 445 tests. Two optional external archive tests were skipped in the final run. The Pixel 9 Pro passed 26 tests in an isolated Debug installation. Release Lint reported no errors, 74 warnings and four hints. This run did not exercise the in-app installer confirmation dialog or upgrade personal data on the phone.

The Release update client running on the JVM downloaded the APK from its public GitHub URL and checked the length and SHA-256. Its bytes matched the file used in the migration test. The client offered 43 to build 42 and offered no update to builds 43 and 44.

Source [3211c2e2](https://github.com/etcusr/kat-translator/tree/3211c2e2b14ef3b756c2b9801205a3245c063df0) · [Pixel 9 Pro checks in Russian](../benchmarks/android-quality-2026-12-29/README.ru.md)

Android 12+ · ARM64 · 550,474,955 bytes

SHA-256 `b0a6c8525ad30bd34025becad8561a99d995b9d03293170c4f6f3ede133d8b6b`

## Published files

[Integration e47de0d1](https://github.com/etcusr/kat-translator/commit/e47de0d1638b9c76860dc6ecbc368876671449ca) · [Site and feed ba1e7d26](https://github.com/etcusr/kat-translator/commit/ba1e7d26ce9fb25023cb58781d40afaf9f6d6de8) · [GitHub Pages check](https://github.com/etcusr/kat-translator/actions/runs/52514547311)

After deployment on 29 December 2026, the [site](https://etcusr.github.io/kat-translator/) and [update feed](https://etcusr.github.io/kat-translator/updates/android.json) returned HTTP 200. Both Android links pointed to 0.8.3 in all four languages. The Kat client fetched build 43 metadata without redirects. The signed APK, source supplement and SHA256SUMS downloaded from GitHub matched the local files byte for byte. The other platform feeds were unchanged.
