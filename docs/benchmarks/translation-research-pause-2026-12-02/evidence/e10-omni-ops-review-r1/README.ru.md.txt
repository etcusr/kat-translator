# E10 Omni: проверка допуска к ops-only smoke

**Статус: source review поддерживает минимальный запуск с явной проверкой происхождения и результата. Никакого runtime smoke в этом ревью не выполнялось.** Хост инструмента повторно подтверждён: `m1-max`, `<HOSTNAME>`, arm64. Тяжёлое окно принадлежит root; текущий Hy30 не затрагивался.

Основные машинные артефакты: [review.json](review.json), [source-pins.json](source-pins.json), [launch-contract.json](launch-contract.json), [шаблон допуска](ops-admission.template.json), [последовательность gates](phase-gates.json).

## Что уже выполнено ранее

Изолированное окружение `.build/e10-omni-prep/env-native-mps` установлено: receipt `e05be52fac9ba8fffdc045b598a5cdfef57dfdac3e0ef0962314d28f31ab0295`, `installed=true`, `exit_code=0`. Повторная установка не требуется. Старые `README.ru.md` и `status.json` в preparation описывают состояние до установки и не переопределяют этот более новый receipt.

Рецепт фиксирует 58 distributions: 36 существующих через ссылки только на чтение и 22 wheel (84 669 370 байт). Проверка 82 ограничений зависимостей была метаданной. Для запуска используется существующий standalone Python3.11, Torch2.14.1 и собственный Transformers5.6.0; это конфигурация переноса на Mac, а не официальное CUDA-окружение издателя. Импорт и MPS этим receipt не подтверждены.

Scope decision `87a36bdb…` уже разрешает **изолированное локальное исследование без распространения** на основании закреплённых README/LICENSE официального Index. Это не новый юридический вывод данного ревью. Отсутствие отдельного поля лицензии HF/ModelScope и неопределённость точного происхождения обученных audio tensors сохраняются в ограничениях. Product integration, каталог, распространение и Store не допускаются.

## Допуск только для ops

Новый допуск root должен иметь следующие значения:

| Поле | Значение |
|---|---|
| `host_id` | `m1-max` |
| `phase` | `ops-only` |
| `scenario_eligible`, `license_resolved` | `true`, с прежним локальным scope/evidence |
| `allow_compatibility_smoke` | `true` |
| `compute_reserved` | `true` **только после фактического освобождения M1** |
| `allow_environment_setup` | `false` |
| `allow_weight_download`, `allow_inference` | `false` |
| `allow_product_integration`, `allow_redistribution` | `false` |

В сохранённом шаблоне `compute_reserved=false`: он намеренно не является действующим разрешением запуска. Root создаёт новый `e10-omni-ops-admission-r1.json` с текущей резервацией, временем и SHA scope/environment/helper. Старые admission не переписываются.

## Точный будущий CLI

Рабочий каталог: `<REPO>`. Команда ниже **не запускалась**. Она не устанавливает окружение, не загружает веса и не передаёт модель или аудио.

~~~sh
OMNI_ROOT="$PWD/.build/e10-omni-prep"
OMNI_STAGE="$PWD/.build/translation-continuation-2026-12-01"
PYHOME_OMNI="$PWD/Dependencies/build/macos15/StandalonePython/python"

env PYTHONHOME="$PYHOME_OMNI" PYTHONNOUSERSITE=1 PYTHONDONTWRITEBYTECODE=1 PYTHONPATH="" PYTORCH_ENABLE_MPS_FALLBACK=0 \
  "$PYHOME_OMNI/bin/python3.11" -S -B scripts/research/mac-index-runtime/omni_audio_smoke.py \
  --environment "$OMNI_ROOT/env-native-mps/environment-install.json" \
  --admission "$OMNI_STAGE/e10-omni-ops-admission-r1.json" \
  --out "$OMNI_STAGE/e10-omni-ops-r1" --ops-only --execute
~~~

Тот же exact argv и allowlisted env сохранены в `launch-contract.json`. Выходной каталог должен отсутствовать до запуска. Root сохраняет stdout/stderr, время, реальный PID и exit code; сбой не перезаписывается. Любое ненулевое значение нестандартных `PYTORCH_MPS_*` или `DYLD_*` overrides нужно зафиксировать, а не считать частью профиля по умолчанию.

## Что именно проверяет существующий helper

`omni_audio_smoke.py` SHA `5ba6278e83ddaaaf6fda6597dd82fd7ed0dc5cd75e202830df5771900596209a` не менялся. Его ops-ветка не импортирует `index_omni` и не входит в model-ветку.

Он выполняет три записи результата: Conv1d + audio Conv2d + SDPA для FP32, затем для BF16, затем GDN prefill65 + recurrent1. Длина65 пересекает границу chunk64. Сигнатуры обоих GDN вызовов сверены с фактически установленным исходником Transformers; его SHA `3e2b6239e4b2c3e512d4f9836a1dba12e975ae652407e84f2d3c2beebf0c9528` совпадает с закреплённым release source. GDN вход/выход BF16, внутренние вычисления и recurrent state FP32. Нельзя описывать это как BF16 recurrent state.

MPS fallback отключён до импорта Torch; все исходные tensors создаются на MPS. CUDA/FLA дополнительные packages и fast-path отвергаются. HF offline, bytecode отключён, runtime caches направлены в новый output.

### Конкретный provenance gap и минимальное исправление

Helper записывает `torch_file`, но не требует соответствия закреплённой ссылке `site/torch`. METADATA/RECORD существующих packages проверяются по исходным путям, что само по себе не связывает их с импортированным модулем. Фактически осмотренные сейчас `site/torch` и его dist-info указывают на ожидаемый OpusPython; неправильный импорт не наблюдался, поскольку исполнение не проводилось.

Достаточен отдельный маленький **ops-only outer guard**: закрепить helper/receipt/plan, проверить все `receipt.links` до/после, запустить неизменный CLI, затем потребовать фактические `torch_file` и `transformers_file`, равные exact путям из launch-contract. Никакой переустановки, изменения frozen helper или runtime для этого не нужно. Guard здесь предложен как узкий successor; его исполнение и реализация в этом review не выдаются за выполненные.

Для принятия ops нужны одновременно process exit0, `report.status=pass`, exact3 записи в заданном порядке с MPS/finite и ожидаемыми dtype, `mps_built/available=true`, правильные environment/admission SHA и происхождение модулей. Полный список — в launch-contract.

Ограничения primitive smoke: нет численного CPU oracle, не записаны все промежуточные shape/device, отдельно не проверяется finite final state. Нет весов, полного audio encoder, качества, скорости, memory peak или cancellation. Это минимальный gate совместимости для следующего шага.

## Переход к весам, 8 вызовам и 32-call screen

Каждая фаза получает отдельный допуск; generic `status=pass` не даёт автоматического перехода.

1. **Веса**: только после exact ops receipt и отдельного `allow_weight_download=true`, при `allow_inference=false`. Закреплены 37 файлов, 6 116 516 678 байт; два файла весов составляют 6 093 503 148 байт. Revision `00303f1ec75bc736f81e3be0561e151ff0c4ec72`; visual weights исключены. Root проверяет complete receipt, exact bytes/SHA и его связь с успешным ops.
2. **Аудио**: отдельно создать файлы существующими Samantha/Tingting без микрофона, playback или загрузки голосов. Сохранить exact8 source IDs (4EN/4ZH), WAV hashes, PCM16 mono16k, duration и группы ≤8s/>8s. Это локальная синтетика, не human/live corpus.
3. **Minimal model smoke**: первый EN и первый ZH, ASR + перевод каждого, два повтора = **8 model calls:4ASR+4translation,2 уникальных аудио**. Неизменный native loader, BF16 language, checkpoint audio dtype, `load_visual=false`, `load_zh_asr=false`, greedy256, EOS248044/248046, без autocast/fallback.
4. **Полный функциональный screen**: после поддержки совместимости и прочтения результатов minimal smoke — свежий output, `--all-cases --repeats 2`: **32 calls =16ASR+16translation,8 уникальных аудио/примеров перевода**. Сохранять все ответы, ID, остановки, повторы и ошибки; ASR дефекты разбирать отдельно от перевода.

Существующий model-helper не требует exact coverage8/32, допускает пустой `--all-cases` corpus и не отвергает stop=`other`. Поэтому root phase guard должен закрепить fixture hashes/IDs, repeats/tasks, exact tuple count и EOS endings. Это следующий ограниченный acceptance gap; ops-only он не затрагивает.

Даже 32 успешных вызова не заменяют baseline Kat ASR→Bn Index9B MLX0.32.5/MTP2→тот же TTS на тех же WAV. Только перспективный функциональный результат допускает свежие парные сравнения полного closed-file пути. Для точных speed claims нужны три пары и контроль дрейфа≤5%; finalist p95 требует отдельного подтверждения и≥100 завершённых запросов на вариант. First playable phrase, live mic/endpointing, streaming TTS, возврат из фона, combined app memory, реальные устройства и production cancellation остаются самостоятельными gates.

## Выполнено данным ревью

Прочитаны source/receipts, сверены 12 небольших SHA и текущие ссылки Torch; сопоставлены реальные GDN API и разветвление loader. Созданы только файлы этого каталога и собственная запись COORDINATION. Не запускались helpers, ML imports, GPU/model, синтез, скачивание, сборка или большие runtime/weight hashes. Продукт и frozen preparation не изменены.
