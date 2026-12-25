# Android 0.7.4 (34) · Автокалибровка моделей распознавания

Android 0.7.4 (34) опубликован с автоматической локальной калибровкой распознавания. На подходящих устройствах проверенные установленные модели сравниваются по эталонной речи и фактической задержке, ручной выбор сохраняется. Опциональную загрузку Fluid Speech Pro (726 МБ) стало проще найти. Добавлена проверка сомнительного результата и исправление тихого PCM16. На ARM64 API 36: 276 JVM-тестов (четыре прежних пропуска), 6/6 реальных инструментальных тестов, RU обе модели 0/56 ошибок, Tiny быстрее; UK Tiny 5/58, Fluid 0/58. Подписанная установка 33→34 сохранила настройки. Скорость физического устройства и общее качество для всех языков не утверждаются.

[APK](https://github.com/etcusr/kat-translator/releases/download/android-v0.7.4/kat-translator-0.7.4-arm64.apk) · [Release](https://github.com/etcusr/kat-translator/releases/tag/android-v0.7.4) · [Acceptance](../android/benchmarks/2026-12-24-whisper-latency-current/fluid-speech-pro/auto-calibration-074.md) · [Auto](../AUTO_MODEL_SELECTION.ru.md).

SHA-256: `0324599f46586157da8a0b039459f1c9a21a7097ae274f3c1653714222950922`
