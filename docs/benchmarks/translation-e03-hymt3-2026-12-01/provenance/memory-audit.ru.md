# E03: смысл показателей памяти

Read-only аудит сохранённой greedy-серии; новых загрузок моделей и измерений нет. Машина Commander host_id=m1-max, Apple M1 Max. Исходная сводка: `.build/translation-continuation-2026-12-01/e03/greedy-summary.json`. SHA сводки и просмотренных исходников закреплены в соседнем `e03-memory-audit.json`.

## Вывод

Разница `phys_footprint` около 6,1 GiB против 0,39 GiB **не означает**, что Hy‑MT3 использует в 15 раз меньше RAM, или что 7B работает в 400 MiB. Сравнение задействует разные способы загрузки и учёта памяти. Реальные наблюдавшиеся RSS обоих процессов близки: примерно 5,2 GiB. Metal сообщает многогигабайтные ресурсы обоих runtime.

| Максимумы, наблюдавшиеся в отдельных блоках, MiB | Index 9B MLX 0.32.5 MTP2, четыре контроля | Hy‑MT3 7B GGUF, три кандидата |
|---|---:|---:|
| phys_footprint | 6219,25–6311,04 | 398,82–401,85 |
| resident_size, максимум sampled RSS | 5325,33–5328,31 | 5344,14–5347,19 |
| resident_size_peak, high-water процесса | 5619,50–5621,28 | 5344,17–5347,20 |
| currentAllocatedSize Metal | 5925,61–6017,94 | 5228,23 |

Это разные метрики, их нельзя складывать. Максимумы разных столбцов могли возникнуть в разные моменты. Максимумы RSS/footprint/Metal относятся к sampled успешным измеряемым запросам, с интервалом 100 ms; high-water относится ко всей предыдущей жизни процесса и включает уже прошедшую загрузку. Whole-app memory, ASR+MT+TTS, system pressure, page faults и memory-pressure recovery в этих строках не измеряются.

## Проверенная цепочка

1. `scripts/research/index-quantization/Memory.mm` напрямую получает `TASK_VM_INFO`: `phys_footprint`, `resident_size`, `resident_size_peak`; отдельно берёт `MTLCreateSystemDefaultDevice().currentAllocatedSize`. Здесь нет самостоятельного расчёта «вся RAM», вычитания mapped files или суммирования CPU/GPU.
2. `scripts/research/mac-index-runtime/bench.py:sampled_run` снимает показатели до/после и каждые 0,1 s во время запроса. `analyze_series.py` берёт максимум отдельно для каждого поля.
3. `shared/native/TranslationRuntime/TranslationRuntime.cpp:ot_mt_load_config` на Apple явно выбирает `LLAMA_LOAD_MODE_MMAP`, 99 GPU layers и flash attention в default desktop entry.
4. В используемом vendor llama.cpp `llama-mmap.cpp` вызывает `mmap(..., PROT_READ, ...)`. `llama-model.cpp` при mmap и поддержке host pointer использует `ggml_backend_dev_buffer_from_host_ptr`. Metal backend поддерживает этот путь и создаёт `newBufferWithBytesNoCopy` с shared storage поверх исходной памяти. Следовательно, file-backed GGUF и Metal resource могут описывать одни и те же физические страницы; это не отдельные суммы RAM и «VRAM».
5. MLX worker вызывает `mlx_lm.load(path)`; установленный `mlx_lm/utils.py` загружает safetensors через `mx.load`, устанавливает веса через `model.load_weights`, а при обычном non-lazy load вызывает `mx.eval(model.parameters())`. Worker также включает MTP2 и собственные kernels. Этот Python-код и наблюдаемые метрики не дают полного расклада всех native allocator/VM категорий. Нельзя приписывать конкретно каждому байту MLX dirty/file-backed категорию без дополнительного VM-профиля.

## Как интерпретировать

Apple различает clean memory (в том числе memory-mapped read-only files), dirty memory и compressed/swapped dirty memory. Footprint соответствует учтённой dirty/compressed нагрузке; clean pages могут быть resident, не входя в footprint. Поэтому низкий footprint при большом RSS согласуется с используемым read-only mmap-путём. Это объяснение механизма и обоснованная интерпретация, **не** измеренный точный VM breakdown данного процесса: vmmap/memgraph для этих завершившихся запусков не собирался.

Допустимо сообщить исходные footprint, RSS и Metal allocation рядом, обозначив API и scope. Внутри одного runtime при одинаковом способе загрузки допустимы осторожные A/B сравнения каждого показателя отдельно. Для E06 особенно полезно измерить прирост каждого показателя при второй резидентной модели и факт её выгрузки.

Недопустимо:
- называть 400 MiB полным потреблением RAM Hy‑MT3;
- объявлять примерно 94% экономии общей RAM на основании footprint;
- складывать footprint/RSS/Metal или трактовать Metal как отдельную физическую VRAM на unified-memory Mac;
- считать меньший Metal resource accounting точным уменьшением системной RAM;
- переносить эти engine-only показатели на физический iPhone или совместный Voice стек.

Чтобы доказать экономию общей физической памяти/лучшее поведение под давлением, потребовалось бы отдельное контролируемое испытание приложения и VM accounting (например VM Tracker/vmmap по категориям, system pressure/compression/page-ins и соседние контрольные состояния). Оно не нужно для честной фиксации нынешнего вывода и не запускается этим аудитом.

## Первичные внешние источники

- [Apple: Analyzing the memory usage of your Metal app](https://developer.apple.com/documentation/xcode/analyzing-the-memory-usage-of-your-metal-app) — allocation не равен footprint; clean mapped files, dirty/compressed memory и VM Tracker.
- [Apple WWDC21: Detect and diagnose memory issues](https://developer.apple.com/videos/play/wwdc2021/10180/) — clean/dirty/compressed и состав footprint.
- [Apple WWDC22: Profile and optimize your game's memory](https://developer.apple.com/videos/play/wwdc2022/10106/) — RSS включает clean mapped files, footprint учитывает dirty/swapped.
- [Apple: MTLDevice.currentAllocatedSize](https://developer.apple.com/documentation/metal/mtldevice/currentallocatedsize) — размер выделенных Metal resources.
