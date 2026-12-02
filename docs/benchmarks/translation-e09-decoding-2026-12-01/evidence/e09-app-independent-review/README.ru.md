# E09: независимый аудит фактической app gate

**Поддержан ограниченный функциональный PASS.** 32 проверки согласованности сохранённых данных пройдены: четыре XCTest завершились успешно, пропусков нет; полные строки из log совпадают с опубликованными app/native outputs. Это повторный разбор доказательств, не новый запуск тестов.

Сверены шесть scalar outputs и token IDs, реальные beams `3/5/5/3/5/5`, отдельный ready batch `[8,18]` с beam5, MPS/FP16, точный bundled worker SHA и AppPID 35422 с embedded OpusRuntime в DYLD. Три текущих изменённых исходника совпадают со сборочными копиями; test append сохраняет прежний префикс целиком.

Две полные inventory receipts побайтно одинаковы: **25 511 = 24 179 файлов OpusPython + 1 332 файлов standalone Python**. Существующий runner фиксирует сохранность 1 413 source files, четырёх settings, десяти resource pins и 28 model files. Этот reviewer не повторял hashing моделей и всех файлов runtime; независимо сверены receipts, код проверки, три изменённых исходника и маленький bundled worker.

Границы обязательны: отмена в приложении проверена на уровне запроса с точным следующим ответом и тем же worker PID. Active-generation cancellation подтверждается другим direct bridge, а не таймером app gate. Text проверяет ready API/router, OCR — ImageTranslationSession с готовыми text blocks/boxes; Vision здесь не запускался. RU→DE сохраняет известные `замки→Burgen` и `вскрытие упаковки→Autopsie`; технический PASS не означает качество без ошибок. Шесть карточек не подтверждают качество всех UK/BE-сценариев.

Новых противоречий, требующих остановки E09, не найдено. Скорость, audible Voice, ASR/TTS, physical iPhone, production installation/update, Store/Compatible15 acceptance и публикация этим опытом не подтверждаются. Полные pins, 32 результата сверки и остальные оговорки находятся в `audit.json`.
