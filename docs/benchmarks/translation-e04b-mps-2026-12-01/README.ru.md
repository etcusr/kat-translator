# E04b — CT2 MPS, FP16 и существующие INT8-пакеты

[English](README.md) | [Русский](README.ru.md)

Дата: 1 декабря 2026 года. Все эксперименты, конверсии и загрузки выполнены последовательно на M1 Max 64 ГиБ. Статусы основных и дополнительных серий — completed.

## Решение

**Сохранить нынешние маршруты: OPUS Big на macOS — PyTorch MPS float16 с двумя загруженными направлениями; OPUS directions — CT2 4.6.0 CPU INT8.** Ни один испытанный CT2 MPS-профиль не принят.

MPS существенно быстрее CPU float32 на одинаковом новом FP16-артефакте. При сравнении готовых конфигураций CT2 MPS проигрывает нынешним продуктовым путям. Отдельная проверка существующих INT8-весов directions также не дала выигрыша. Production runtime, каталог, веса, Auto, Index Bn и iOS-пути не менялись. [Машиночитаемое решение](decision.json).

## Что сравнивалось

Первичная пара использует **одинаковый CT2 4.9.1 и один сохранённый FP16-пакет**: CPU исполняет его как float32, MPS — как float16. Это эффект backend и исполняемой точности, а не только смена устройства. Runtime telemetry подтверждает cpu/float16→float32 и mps/float16→float16 после подготовки каждого запроса.

Отдельные продуктовые пары используют выбранный CPU4.6 INT8 либо существующий PyTorch MPS. У PyTorch обе стороны уже resident; CT2 держит одно направление. Новые FP16 weights получены из оригинальных checkpoints. Для directional shipping INT8 исторические исходные revisions не были записаны: совпадение tokenizer не доказывает тождество исходных весов. Поэтому сравнение нового FP16 с shipping INT8 явно включает дополнительные различия.

В shipping follow-up фактический saved_compute_type — **int8_float16**; effective compute — **int8_float32 на CPU** и **float16 на MPS**. Эти значения записаны native telemetry. Старый CPU4.6 production bridge не экспортирует новый research-info ABI; его фиксированный CPU/int8_float32 профиль закреплён исходниками и metadata. PyTorch control фиксирует MPS/float16 без CPU fallback.

Beam5, batch1, 480/512 token limits, CPU threads4; sampling выключен. В каждом процессе — прогрев направления и один полный conditioning pass вне измерения. Каждая полная серия содержит три пары и повтор начального контроля с тем же seed/порядком. Основная request_seconds включает token count, загрузку/prepare и полный перевод. [План](evidence/primary/predeclared-plan.json), [runtime pins](evidence/primary/runtime-pins.json).

## Численные результаты

Δ = 100 × (candidate time / baseline time − 1); отрицательное значение — меньшее время. Big содержит 29 обычных случаев; отдельный stress не включён в эти суммы. Directions содержит 8 известных случаев EN↔ES и RU↔DE.

| Сравнение | Обычных n | Пара 1 | Пара 2 | Пара 3 | Дрейф контроля | Изменено* / пара |
|---|---:|---:|---:|---:|---:|---:|
| Big: один FP16, CPU32 → MPS16 | 29 | -68.301% | -68.072% | -68.549% | -0.058% | 3/3/3 |
| Big: действующий PyTorch MPS → CT2 MPS | 29 | +44.828% | +33.165% | +37.041% | +0.198% | 4/4/4 |
| Big: legacy CPU INT8 → новый FP16 MPS | 29 | +21.139% | +15.924% | +18.333% | +1.717% | 8/8/8 |
| Directions: один FP16, CPU32 → MPS16 | 8 | -63.905% | -65.443% | -63.794% | +0.127% | 0/0/0 |
| Directions: shipping CPU INT8 → новый FP16 MPS | 8 | +20.557% | +30.190% | +29.589% | -0.123% | 0/0/0 |
| Один shipping INT8: CT2 4.9 CPU → MPS | 8 | +99.440% | +125.756% | +114.596% | -0.761% | 0/0/0 |
| Один shipping INT8: выбранный CPU4.6 → MPS4.9 | 8 | +106.004% | +104.519% | +119.161% | -0.177% | 0/0/0 |

*Число изменённых ответов включает stress там, где он присутствует; время stress учитывается отдельно.*

У всех полных серий абсолютный дрейф контроля ниже 5%. Это наблюдения данных блоков, без доверительных интервалов и без переноса на всё приложение. Полные суммы секунд, отдельные stress-метрики и разбиение времени сохранены в [decision.json](decision.json) и исходных summaries.

Итого **882 измеряемых запроса**, 1052 прогревочных/conditioning запроса, **146 успешных functional checks** в 54 отдельных процессах-блоках. Все measured/warmup ответы вернули code0, пропусков нет, thermal state везде 0. Основной E04b: 762 / 868 / 102; shipping follow-up: 120 / 184 / 44. Повторы не создают новые независимые примеры качества; совокупный известный корпус — 38 входов.

## Почему допущен отдельный shipping-эксперимент

Новый FP16 directions MPS проиграл CPU INT8 на 20,6–30,2%. Операционная поддержка MPS на установленных INT8 при этом была проверена отдельным smoke. [Условие допуска](provenance/shipping-admission.json) разрешило один ограниченный эксперимент на **точно тех же сохранённых INT8-артефактах**, чтобы исключить смену исходных весов и проверить другой путь загрузки/раскрытия точности. Польза заранее не предполагалась.

В этом follow-up сначала сопоставлены CPU int8_float32 и MPS float16 внутри CT2 4.9.1; затем выполнен свежий продуктовый контроль CPU4.6. MPS оказался примерно вдвое медленнее; все восемь ответов совпали побайтно в каждой паре. Раскрытие INT8 в float16 не восстанавливает отброшенную информацию. [План follow-up](evidence/shipping/predeclared-plan.json), [same-version](evidence/shipping/e04b-shipping-directions-same-version-summary.json), [выбранный CPU](evidence/shipping/e04b-shipping-directions-selected-cpu-summary.json).

Shipping Big не запускался: действующий Big уже использует PyTorch MPS, а новый CT2 MPS проиграл ему во всех трёх парах и добавил смысловую регрессию. Отказ Big не использовался как основание автоматически отвергнуть directions.

## Качество и граница sentence planner

В трёх Big-сравнениях изменились ответы на **8 обычных известных входов и 1 stress**; все уникальные варианты сохранены и рассмотрены. Первые три FP16-различия оценены моделью со скрытыми runtime labels; последующий полный разбор явно указывает, что эти три случая уже были раскрыты. Это не человеческая панель и не новый независимый holdout.

CT2 MPS добавил уверенно установленное обращение условия в technical-standby: «until the main server is functional» вместо смысла «while the main server is functioning». В prior-ru-paragraph аэропортовая стойка стала rack вместо counter — локальная терминологическая ошибка, оценённая как minor. Общие существенные пропуски и искажения cooling/software/standby сохранены. Stress содержит лишь одну повторяющуюся фразу семь или восемь раз; это не семь/восемь полных исходных блоков из двенадцати.

[Первый masked review](evidence/primary/blind-fp16-changes-review.json), [полный разбор Big](evidence/primary/blind-big-all-review.json), [решение Big](evidence/primary/big-decision.json).

В directional comparisons изменённых ответов нет. Побайтовое равенство на восьми известных входах не означает общее качество без ошибок.

**Harness переводит целые multi-sentence inputs; приложение OPUS предварительно делит их на предложения.** Наблюдаемые длинные пропуски нельзя автоматически объявлять воспроизведёнными дефектами приложения. Перспективная интеграция потребовала бы реальных сегментов и всех обнаруженных condition/terminology cases. Code0 и EOS подтверждают завершение decode, но не смысловую полноту.

## Источники FP16 и runtime

| Направление / источник | Закреплённая revision |
|---|---|
| [Helsinki-NLP/opus-mt-tc-big-en-zle](https://huggingface.co/Helsinki-NLP/opus-mt-tc-big-en-zle/tree/708be1d372fe4c358a352f404e6dc9ca0126ba48) | 708be1d372fe4c358a352f404e6dc9ca0126ba48 |
| [Helsinki-NLP/opus-mt-tc-big-zle-en](https://huggingface.co/Helsinki-NLP/opus-mt-tc-big-zle-en/tree/09a40f722d6d8b76aaad6fe51a06c914622a13d1) | 09a40f722d6d8b76aaad6fe51a06c914622a13d1 |
| [Helsinki-NLP/opus-mt-tc-big-en-es](https://huggingface.co/Helsinki-NLP/opus-mt-tc-big-en-es/tree/8f4d4924189681076e9c642b2fd85278d793fd4d) | 8f4d4924189681076e9c642b2fd85278d793fd4d |
| [Helsinki-NLP/opus-mt-tc-big-cat_oci_spa-en](https://huggingface.co/Helsinki-NLP/opus-mt-tc-big-cat_oci_spa-en/tree/bf61da0ad53492bb780ec0b2c52981b9c95332e9) | bf61da0ad53492bb780ec0b2c52981b9c95332e9 |
| [Helsinki-NLP/opus-mt-tc-big-zle-de](https://huggingface.co/Helsinki-NLP/opus-mt-tc-big-zle-de/tree/b2e247f0c413ca6aa51a32f2f2be8666cf72405e) | b2e247f0c413ca6aa51a32f2f2be8666cf72405e |
| [Helsinki-NLP/opus-mt-tc-big-de-zle](https://huggingface.co/Helsinki-NLP/opus-mt-tc-big-de-zle/tree/d4db2a2cbaa6c2f1ea57d0ed40924d35767b05f9) | d4db2a2cbaa6c2f1ea57d0ed40924d35767b05f9 |

Big использует существующие закреплённые оригиналы из PyTorch package catalog; четыре directional checkpoint загружены по закреплённым официальным revisions. Манифесты сохраняют SHA всех исходных весов, tokenizer/config и новых model.bin. Конвертер: CT2 4.8.2, torch 2.14.1, transformers 4.57.6, SentencePiece 0.2.2; **C++ runtime измерений — CT2 4.9.1**, это отдельная версия.

[Big conversion](evidence/primary/fp16-big/conversion-state.json), [Big FP16 manifest](evidence/primary/fp16-big/model-manifest.json), [directional source/download receipt](evidence/primary/direction-originals/state.json), [directional FP16 manifest](evidence/primary/direction-originals/ct2-fp16/model-manifest.json).

## Проверки и применимые следующие шаги

Functional checks включают pre-cancel/recovery; новый native harness также проверяет explicit unload/reload. Они не являются проверкой отмены в активном MPS decode. Такой точный diagnostic probe подготовлен, но **условие запуска перед принятием backend не выполнено: backend отвергнут**, поэтому probe не собирался и не запускался.

E05 применим независимо: batch1/2/4 для текущего Big PyTorch и native CPU4.6 directions; batch8 только при заранее заданном gate. E06 исследует реальную цену загрузки двух направлений CPU CT2; PyTorch Big уже сохраняет обе стороны.

Sampled process footprint, RSS и Metal не складываются и не равны памяти приложения ASR+MT+TTS. Полная Voice/OCR latency, энергия, первая слышимая фраза, OS memory pressure, физический iPhone, signing, production installation и публикация в E04b не проверялись. Полные raw ответы, schedules, receipts, reviews и контрольные серии сохранены; веса и tokenizer binaries в отчёт не включаются. [Воспроизведение](REPRODUCE.md).
