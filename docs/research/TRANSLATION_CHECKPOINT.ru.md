# Контрольная точка исследования перевода

[English](TRANSLATION_CHECKPOINT.md) | **Русский**

Ниже сохранены результаты E03–E10. Отдельные эксперименты не доказывают приёмку объединённого выпуска. [Текущее состояние](../CURRENT_STATE.ru.md) содержит последние подтверждённые результаты E11 и ограничения.

Воспроизводимый протокол экспериментов: [план испытаний](TRANSLATION_TEST_PLAN.ru.md).

| Пункт | Состояние / решение | Доказательства |
|---|---|---|
| E03 | Screen завершён; интеграция Hy 7B отложена | [Отчёт](../benchmarks/translation-e03-hymt3-2026-12-01/README.ru.md) |
| E04a | Завершён; сохранить CT2 4.6.0 CPU | [Отчёт](../benchmarks/translation-e04a-ct2-2026-12-01/README.ru.md) |
| E04b | Завершён; сохранить PyTorch MPS Big и CT2 4.6 CPU directions | [Отчёт](../benchmarks/translation-e04b-mps-2026-12-01/README.ru.md) |
| E05 | Принято для проверенных Mac Text/OCR: Big max8, directions max2; Voice и iOS scalar. | [Отчёт](../benchmarks/translation-e05-batch-2026-12-01/README.ru.md) |
| E06 | Принят кеш двух направлений Mac; iOS один; полная приёмка E11 открыта | [Отчёт](../benchmarks/translation-e06-residency-2026-12-01/README.ru.md) |
| E07 | Native screen пройден; обновление отложено до памяти целевого приложения/устройства | [Отчёт](../benchmarks/translation-e07-llama-gdn-2026-12-01/README.ru.md) |
| E08 | Условие запуска выполнено; smoke полного состояния пройден; скорость неопределённа, интеграции нет | [Отчёт](../benchmarks/translation-e08-prefix-cache-2026-12-01/README.ru.md) |
| E09 | Принят Mac OPUS Big RU↔EN scalar beam3; остальные scalar/ready сохраняют beam5; комбинация и профили поставки проверяются в E11 | [Отчёт](../benchmarks/translation-e09-decoding-2026-12-01/README.ru.md) |
| E10 | Завершён: Hy30 не продвинут после final100; NativeLong не продвинут; Omni technical sidecar принят, semantic gate отрицателен; новых базовых Index weights нет | [Отчёт E10](../benchmarks/translation-e10-conditional-2026-12-02/README.ru.md) |
| E11 | Приёмка приложения остаётся отдельной; см. подтверждённое состояние | [Текущее состояние](../CURRENT_STATE.ru.md) |

Современный Mac использует проверенные MLX/MLX-metal 0.32.5 с прежними весами Index 9B/MTP2. Совместимый вариант Mac сохраняет отдельно подготовленный runtime 0.32.2. iOS сохраняет прежний llama.cpp/Metal runtime. Ни одна модель E10 не принята в продукт.

Инструкции продолжения сессии остаются локально. [Запись о целостности публикации](../publication/source-snapshot-2026-12-02.md) описывает сохранённые оригиналы и публичные производные файлы.
