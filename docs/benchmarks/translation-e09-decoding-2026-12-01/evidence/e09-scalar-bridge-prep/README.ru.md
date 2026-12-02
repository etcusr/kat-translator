# E09: условный bridge к actual scalar Engine.run

**R2 PREPARED; MODEL EXECUTION NOT STARTED.** Этот helper не принимает профиль и не измеряет выигрыш скорости. Он допускает исполнение только после завершённой confirmation100, самостоятельного raw audit и явного решения root по качеству. Root выполнил r1 `prepare`, затем узкий source review обнаружил недостаточную привязку проверяемого model manifest к фактически загружаемому root. До model execution r1 сохранён неизменным и заменён подготовкой r2. Runtime/model запуск этого bridge пока не выполнялся.

## Заранее закреплённая область

| Вызов | Baseline | Изолированный candidate |
|---|---:|---:|
| Scalar EN→RU, RU→EN | beam5 | beam3 |
| Scalar EN→UK/BE, UK/BE→EN | beam5 | beam5 |
| Ready `run_batch` | beam5 | beam5, AST без изменений |

Candidate создаётся только как новый файл внутри свежего research output. Production worker и прежние frozen helpers не редактируются. Единственное изменение AST — `num_beams` в actual `Engine.run`:

```python
3 if (request["source"], request["target"]) in (("en", "ru"), ("ru", "en")) else 5
```

Все остальные определения, включая count, prefix mapping, EOS/limits, stopping, wire и `run_batch`, должны совпасть. Это условие проверяется при prepare. Никаких ENV/пользовательских sampler-настроек или автоматического расширения на UK/BE.

## Что проверит будущий запуск

Baseline и candidate запускаются разными процессами с точным E09 standalone Python, окружением и установленными runtime/model inputs. Повторный `Engine.__init__` в одном процессе не используется: он устанавливает Torch interop threads.

В каждом процессе actual `Engine.run` получает исходные 100 confirmation inputs. Проверяется полное равенство с соответствующим research profile reference: input count, полная сохранённая строка и generated token IDs. Перед actual generation сравниваются tensors scalar string и singleton list+padding, затем обёртка generate сверяет именно полученные моделью tensors, num_beams, max_new_tokens512, do_sampleFalse и тот же production stopping object. Обёртка не меняет generation kwargs или output; её синхронизации исключают интерпретацию этой серии как speed benchmark.

Дополнительно закреплены шесть route specifications, четыре уникальных новых текста: EN→RU/UK/BE и RU/UK/BE→EN. Проверяются точные направления en-zle/zle-en и префиксы rus/ukr/bel. Для четырёх UK/BE маршрутов final comparison требует тот же beam5, полный ответ и IDs baseline/candidate. Это функциональный regression smoke неизменных маршрутов; качество beam3 для UK/BE им не исследуется.

На одном RU/EN routing input выполняются observed stopping-criteria cancellation на decode step3, пустой public result, exact same-input recovery без reload, input>480 rejection без generation, explicit unload и exact reload recovery. Сохраняются observed cancelled raw IDs отдельно от пустого публичного ответа. Worker wire и actual app cancellation — следующие отдельные gates.

**На вариант:** 110 scalar `Engine.run` requests (100 corpus + 6 route + 4 lifecycle) и отдельно 110 `Engine.count` calls. Ожидаются 108 успешных scalar responses, одна наблюдённая отмена и один input limit. Два варианта — 220 scalar requests и 220 count calls. Эти вызовы не являются новыми независимыми примерами для оценки качества.

## Перед исполнением

Root создаёт admission JSON по `admission-template.json`, закрепляя actual confirmation plan/audit/quality-decision hashes. В template gate установлен в false; без завершённого решения prepare отвергается. Если final100 даёт существенную новую ошибку или недостаточное основание по скорости, ничего запускать не нужно.

Успешные research references должны быть стабильны внутри трёх paired blocks для каждого case/profile. Нестабильность останавливает bridge preparation для отдельного разбора; она не выбирается по удобному ответу.

### Точные команды будущего root window

Рабочий каталог: `<REPO>`.

```sh
/usr/bin/python3 -B .build/translation-continuation-2026-12-01/e09-scalar-bridge-prep/scalar_bridge.py prepare \
  --confirmation .build/translation-continuation-2026-12-01/e09-confirmation-r1 \
  --audit .build/translation-continuation-2026-12-01/e09-review/confirmation-r1-independent.json \
  --admission .build/translation-continuation-2026-12-01/e09-scalar-bridge-admission-r2.json \
  --output .build/translation-continuation-2026-12-01/e09-scalar-bridge-inputs-r2

/usr/bin/python3 -B .build/translation-continuation-2026-12-01/e09-scalar-bridge-prep/scalar_bridge.py execute \
  --prepared .build/translation-continuation-2026-12-01/e09-scalar-bridge-inputs-r2/prepared.json \
  --output .build/translation-continuation-2026-12-01/e09-scalar-bridge-execution-r2
```

Первая команда выполняет только подготовку малых pinned inputs и copies; это всё равно условно после качества, поскольку читает final100 references. Вторая требует отдельного свободного M1 window. Она последовательно выполняет live runtime/model rehash и version import preflight через существующие проверенные функции E09, два child probes с полными stdout/stderr и фактическими exit receipts, такой же postflight, затем функциональное сравнение. Source/native metrics/production worker должны остаться в исходном beam5 состоянии до завершения bridge. Никаких параллельных builds/Simulator/GPU.

Fresh output обязателен для каждой попытки. При nonzero/timeout второй child не запускается; launch logs, started/operation receipts и partial JSONL сохраняются. Собственный зависший child имеет ограниченное завершение; чужие процессы helper не трогает.

## Границы интерпретации

Успех означает связь research batch1 и actual scalar реализации для закреплённых inputs/profile. Он не подтверждает выигрыш скорости в приложении, ready beam3+batch8, Voice ASR/TTS, full-app RAM, iOS, OS pressure, установку/подпись/Store или физический iPhone.

Следующие применимые app checks должны сохранить RU/EN scalar3, остальные scalar5 и ready5, проверить реальное sentence splitting/progress/limit retry/cancel/unload и актуальные профили в provenance. Старые scalar==ready expectations требуют отдельных pinned expected outputs, если beam различается; проверку нельзя заменять на nonempty.

R1 root `prepare` выполнен без модели; r1 inputs и операция сохранены как superseded-before-execution. R2 `prepare`, `verify`, `probe` и `execute` ещё не выполнялись на момент freeze. Отдельное разрешённое root window обязательно; этот файл его не заменяет.

## Привязка входов r2

Prepared schema — `kat.e09.scalar-bridge-prepared.v2`. Сохранены exact r1 helper, подготовленные inputs и manifest в `revisions/r1-before-model-root-binding/`; исходная попытка не переписывается. `model-root-binding-r2.patch` содержит только адресное изменение входных guards. Пины config/receipts/state/plan сверяются с completed independent audit; каждый runtime argv связывается с actual model root, manifest, corpus и заранее установленными beam slots.

Manifest должен покрывать ровно 18 файлов: по девять внутри `en-zle` и `zle-en`, с абсолютными путями именно под actual model root. До `Engine` init проверяются точный состав, размеры, отсутствие symlinks/alias. Существующая проверка SHA всех model/runtime inputs выполняется до и после child probes; её 18 model records обязаны в точности совпасть с этой привязкой. R1 prepared schema с новым helper не принимается.

Source checks r2 выполняли только AST/compile и выделенную чистую проверку метаданных: exact18 принят; неверный root, пропущенная и дублированная запись отвергнуты. Это не заменяет actual filesystem/runtime preflight. Existing profile transformation, cancellation и generation code AST не изменены.

Обёртка functional generate удерживает bound method; clear/reload доказывает пустой dictionary и новое получение моделей, но не полный возврат памяти процессом. Такой memory claim не делается. Для следующего независимого timing gate используется новый `scalar_series.py` без generate instrumentation: команды и границы в `SERIES.ru.md`.
