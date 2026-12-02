# E10 Hy-MT3 30B-A3B: подготовка, без запуска

На M1 Max подготовлены изолированные инструменты. Условие E10 оценивает основной исследователь после E09: у принятых моделей должны оставаться важные ошибки качества и должен быть нужен отдельный Mac-профиль. Наличие этого каталога не означает допуска, загрузки, компиляции или испытания.

## Закреплённые входы

- База: tencent/Hy-MT3-30B-A3B, revision e49cfa2853de9219845c81d3e96cb1010cacf133.
- Официальный GGUF: tencent/Hy-MT3-30B-A3B-GGUF, revision f42e8581c94e4d1b2259d6171fa199a7fae56edd.
- Hy-MT3-30B-A3B-Q4_K_M.gguf: 19 502 694 048 байт, SHA256 6e301af0e6d374ff16953dd61665c53e2993ef0b439e2d5ee28f1b6f6570bfea.
- Лицензия Apache-2.0; локальный LICENSE SHA256 974b62424d5627567283a4808181293e3ea53894cea7e75341d8e9f5f1b874cc.
- Standalone chat_template.jinja SHA256 53e11a67caa40e918de4930d836829024973da39b357cec4f4bf5aa2da96717f.
- Сохранённые API/card/config/tokenizer/template/license — рядом в e10-prep. Исторический hy30-tokenizer-facts.json оставлен неизменным; фактически выполненный Jinja render отражён новым preparation receipt.

Все известные native inputs llama d81235049384534c167caea52b85a694f6103d14 сохранены отдельными копиями в ../frozen-llama-d812-inputs/. Manifest SHA256 0cee9082232871a4b2342c26594e07ca21f1ff4c33c22465fc0f3d2ed2abca33. Там 37 файлов, 14 355 101 байт; исходники и E03 не менялись. Контрольный libTranslationRuntime.dylib взят из ../e03-frozen-inputs/; SHA256 33ffc844a5c26371835c808825d93c9672e15985faa91b313d175c3a75832abe. E07 не должен подменять эти входы.

Старый CMake cache указывает на уже отсутствующий SDK27.0. Для новой обёртки явно записан имеющийся MacOSX.sdk (SDK27.2); это видно в manifest. До любой атрибуции требуется побайтовое сравнение native greedy с сохранённой production-библиотекой на тех же Hy30 весах.

## Шаблон и независимые профили

Единственный plain user message; no_think; без tools/history/custom system:

```text
<｜hy_begin▁of▁sentence｜><｜reasoning_mode｜>reasoning_effort:no_think<｜hy_User｜>{instruction+source}<｜hy_Assistant｜><think></think>
```

BOS120000, User120006, Assistant120007, EOS120025. think120029, /think120030 и reasoning_mode120044 — added tokens с special=false в официальном tokenizer_config. Они могут встречаться в обычном source; настоящие role/EOS controls в source интерпретироваться не должны. EOS в prompt не добавляется. Реальные GGUF ID/EOG ещё не проверены.

Параметры README: temperature0.7, top_k=-1 (выключен), top_p1.0, repetition1.0. Фиксированные seed2301/2302/2303; новый sampler на каждом запросе. Проверяются все seed; лучший seed не выбирается. HF RNG и численное совпадение не заявляются.

- product2048: context2048, prompt1536, выход до остатка контекста. Основной screen.
- readme4096: context8192, prompt4096, max_generated4096. Только отдельный gate и корпус. Его исходники подготовлены отдельно, но это не замена продуктового сравнения.
- Факторы sampler и stop разделены: production greedy/native → research greedy/native → research greedy/HF120025 → README sampled/HF120025.

## Что уже проверено

hy30-preparation-final-checks.json: AST, --help, официальный Jinja render для RU и EN, точные added-token flags, лицензия/template SHA, маршрутизация wrapper без native load. Source-check receipts подтверждают оба набора исходников и ABI exports. Библиотеки не скомпилированы; build-receipt.json отсутствуют. Это не native smoke и не оценка качества.

hy30-fresh-corpus.json содержит 8 новых синтетических примеров E10 (4 RU→EN и 4 EN→RU), созданных до просмотра Hy30 ответов. Они отделены от старых 30, прежних E03 fresh и отложенного finalist-корпуса. hy30-smoke-counts-corpus.json объединяет известные30 + новые8 только для preflight counts. Отложенные20 не открывались.

## Явная последовательность после допуска

Все команды выполняются из <REPO> только основным исследователем, по одной тяжёлой задаче на M1. Сначала сохранить отдельный admission JSON с eligible=true, reason и ссылками на обнаруженные ошибки/нужду Mac-профиля. Ложное условие не позволяет запускать downloader/schedule.

1. Веса: явная загрузка либо полная проверка уже существующего файла. Инструмент сохраняет частичный файл при неудаче и не перезаписывает готовый файл.

```sh
python3 -B scripts/research/mac-index-runtime/hy30_download.py \
  --admission-json .build/translation-continuation-2026-12-01/e10-hy30-admission.json \
  --receipt-dir .build/translation-continuation-2026-12-01/e10-hy30-download
```

2. Явная сборка только подготовленной research-библиотеки. build.py проверяет SHA исходников/static inputs; существующий output не перезаписывается.

```sh
python3 -B .build/translation-continuation-2026-12-01/e10-prep/hy30-product-source/build.py
```

3. Функциональный native smoke, включая полный SHA модели, token/EOG inventory, limits, greedy parity, seeded repeat, независимость двух engine, отмену/отсутствие нового partial, reuse, input/output limits и reload. Все полные ответы сохраняются. Модельная загрузка не имеет API отмены; внешнее наблюдение за процессом обязательно. Сохранённый last partial после отмены допускается только без последующих публикаций.

```sh
python3 -B scripts/research/mac-index-runtime/hy30_native_smoke.py \
  --prepared-root .build/translation-continuation-2026-12-01/e10-prep/hy30-product-source \
  --model model-store/research/hy-mt3-30b-a3b/Hy-MT3-30B-A3B-Q4_K_M.gguf \
  --corpus .build/translation-continuation-2026-12-01/e10-prep/hy30-smoke-counts-corpus.json \
  --output .build/translation-continuation-2026-12-01/e10-hy30-native-smoke.jsonl
```

--skip-two-engine-check допустим только как явно неполный исследовательский smoke; стандартный schedule такой receipt не принимает. В этом тесте два engine одновременно занимают память, но inference последовательный.

4. После успешного smoke обновить проверку Bn в НОВЫЙ e10-hy30-bn-verification.json. Нельзя переименовать старую E03 проверку в свежую: нужны актуальные runtime/model/worker/lock/harness pins. Bn — Index9B MLX/MLX-metal0.32.5 с прежними проверенными расширениями и MTP2. Старые E03 manifests неизменны.

```sh
python3 -B scripts/research/mac-index-runtime/hy30_schedule.py \
  --output-root .build/translation-continuation-2026-12-01/e10-hy30-screen \
  --admission-json .build/translation-continuation-2026-12-01/e10-hy30-admission.json \
  --model model-store/research/hy-mt3-30b-a3b/Hy-MT3-30B-A3B-Q4_K_M.gguf \
  --model-manifest .build/translation-continuation-2026-12-01/e10-hy30-download/model-manifest.json \
  --prepared-root .build/translation-continuation-2026-12-01/e10-prep/hy30-product-source \
  --native-smoke .build/translation-continuation-2026-12-01/e10-hy30-native-smoke.jsonl \
  --bn-manifest .build/translation-continuation-2026-12-01/e10-hy30-bn-verification.json
```

Это только подготовит три JSON-расписания. predeclared-plan.json содержит точные argv для run_series и анализатора; последовательно выполнять greedy, fresh, profiles. Greedy — три чередующиеся пары с Bn в начале/конце. Fresh — отдельные Bn/Hy результаты. Profiles — research greedy/native, greedy/HF и три sampled seed на38 случаях, с Bn до/после. Все harness/corpus hashes сохранены.

Дрейф >5% запрещает точный выигрыш скорости. Profile screen оценивает отдельные изменения sampler/stop; для утверждения точного ускорения нового профиля нужен самостоятельный парный цикл. Нельзя смешивать native prefill clock GGUF с callback first useful text MLX и TTFA. RSS/footprint разных runtime нужно интерпретировать отдельно; память приложения проверяется при приёмке.

Если новый профиль перспективен, root проводит ранее зафиксированное подтверждение100 уникальных50/50 и20 отложенных, затем соответствующую app/voice/lifecycle приёмку. Исходные30 и stress должны оставаться отдельными. Скрипты ничего автоматически не принимают и не интегрируют в каталог/Auto/iOS.
