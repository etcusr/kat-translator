# Android 0.7.5 (35) · Автовыбор распознавания с приоритетом качества

Автовыбор распознавания речи теперь отдаёт приоритет измеренному качеству, учитывая скорость при сопоставимой точности. Он избегает чрезмерных задержек и не выбирает модели с критическими ошибками распознавания. Локальный тест использует проверенные реальные образцы речи; модели, ручной выбор и история сохраняются. Установленная Fluid Speech Pro теперь обозначается отдельно от рекомендации теста устройства.

Подписанный APK с приоритетом качества Auto и уточнённым статусом моделей. Обновление с сохранением проверенных моделей проверено на ARM64-эмуляторе.

[APK](https://github.com/etcusr/kat-translator/releases/download/android-v0.7.5/kat-translator-0.7.5-arm64.apk) · [Release](https://github.com/etcusr/kat-translator/releases/tag/android-v0.7.5) · [Acceptance](../android/benchmarks/2026-12-24-whisper-latency-current/fluid-speech-pro/auto-calibration-074.md) · [Auto](../AUTO_MODEL_SELECTION.ru.md).

SHA-256: `c09518f1edae242831baff40a0d47155f26b204f435865194295ea1d1a4b13e4`
