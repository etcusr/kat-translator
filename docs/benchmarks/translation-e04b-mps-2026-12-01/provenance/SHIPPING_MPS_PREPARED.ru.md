# Shipping INT8 MPS и exact-decode probe: подготовлено

Статус на 2026-12-01: исходники подготовлены, **сборка, inference и скачивания не выполнялись**. Ни один новый профиль не принят. Хост подготовки проверен: m1-max / <HOSTNAME>.

Текущий допуск root: потенциально только directions после результатов обычного E04b. Big shipping-запуск не планируется: законченная соседняя серия E04b показала CT2 MPS медленнее действующего PyTorch MPS. Поддержка scope=big/both сохранена для воспроизводимости будущих отдельных решений.

## Новые helpers

- `ct2_e04b_shipping.py`: обязательные scope и eligibility reason/evidence; новые output directories; строгие source/revision/patch/runtime pins; повторное подтверждение CPU/MPS binary pins в конце. Smoke предшествует отдельным 3 pairs + drift внутри CT2 4.9.1 на одинаковых shipping INT8 weights и соседнему выбранному CPU4.6. Для Big предусмотрен отдельный текущий PyTorch MPS контроль. Ошибка одного route сохраняется и не выдаётся за отказ всех MPS моделей.
- `ct2_mps_trace_build.py`: отдельная копия pinned MPS research bridge с trace RAII вокруг двух точных вызовов replica->translate (single и batch). Link использует неизменённые уже собранные CT2 archives и те же flags/frameworks. Основной timing binary не заменяется; его SHA проверяется до/после. `--prepare-only` создаёт только recipe/source, но он сейчас также не запускался.
- `ct2_mps_decode_probe.py`: сначала полный untraced MPS reference, затем traced MPS reference, совпадающий с ним, cancellation на точном decode step N и повтор того же input без reload. Реальный backend/compute проверяются через ResearchCpu telemetry: mps/float16. Требуются code2, пустой ответ, ровно N steps и закрытый trace scope; следующий ответ должен совпасть побайтово с reference.

Trace использует обычный atomic cancellation flag и существующий patched decode hook. Это доказательство отмены внутри реальной MPS decode-фазы, если будущий запуск пройдёт. Оно отдельно от external cross-thread latency, Swift dispatch и полной приёмки приложения. Совпадение с MPS reference не доказывает смысловую правильность самого перевода.

## Лёгкая проверка подготовки

`shipping-mps-preparation.json`: 16/16 PASS — AST/CLI help трёх новых helpers; source revision/patch guards; выбранный CPU4.6 binary по completed E04a receipt (чтение SHA без native load); точная instrumentation обоих translate anchors, fail-closed при изменённом anchor; coverage directional smoke; ранние отрицательные guards admission/output/case IDs/cancel step. Generated C++ проверен только как текст; он ещё не скомпилирован.

Новые helper SHA записаны в receipt. Существующие ct2_e04b.py, ct2_series.py, ct2_bench.py, generated research bridge и running inputs не менялись.

## Будущие последовательные команды

Ниже — рецепты для root после решения о допуске, не журнал выполненных действий. Выполнять из корня проекта только на проверенном M1 Max; новая сборка/probe не должны конкурировать с timed GPU/CPU series. Все output paths должны быть свободны.

### Shipping directions

Evidence должен существовать и отражать действительное решение о перспективности directions. Порог скорости, дрейф и качество не принимаются автоматически.

```bash
python3 -B scripts/research/mac-index-runtime/ct2_e04b_shipping.py \
  --output-root .build/translation-continuation-2026-12-01/e04b-shipping-directions \
  --scope directions \
  --int8-library .build/translation-continuation-2026-12-01/e04a-cpu/build-4.6.0/OpusRuntime.framework/Versions/A/OpusRuntime \
  --eligibility-evidence .build/translation-continuation-2026-12-01/e04b-mps/e04b-directions-fp16-summary.json \
  --eligibility-reason "Проверка применимого Mac directions на тех же установленных INT8-весах после отдельного решения по E04b"
```

### Диагностическая сборка и реальные MPS decode checks

```bash
python3 -B scripts/research/mac-index-runtime/ct2_mps_trace_build.py \
  --output-root .build/translation-continuation-2026-12-01/e04b-mps-decode-trace
```

```bash
python3 -B scripts/research/mac-index-runtime/ct2_mps_decode_probe.py \
  --output-root .build/translation-continuation-2026-12-01/e04b-mps-decode-probe-directions \
  --trace-library .build/translation-continuation-2026-12-01/e04b-mps-decode-trace/libOpusMPSTrace.dylib \
  --model .build/translation-experiments-2026-12-01/models/opus-directions \
  --manifest .build/translation-continuation-2026-12-01/e04a-cpu/model-pins.json \
  --direction-map .build/translation-experiments-2026-12-01/direction-map.json \
  --corpus .build/translation-experiments-2026-12-01/e00-opus-directions-corpus.json \
  --case-id en-es-parts --case-id es-en-condition \
  --case-id ru-de-pressure --case-id de-ru-replacement \
  --cancel-step 3
```

Probe выбирает по одному явному input для каждой из четырёх направленных моделей. Если нужен другой input, выбрать ID и закрепить выбор до запуска; из-за ошибки не менять исходные результаты. Будущая ошибка компиляции или native probe остаётся реальным блокером, а не поводом считать проверку выполненной.

## Подготовленные E05/E06 directions

Исходники ct2_e05.py и ct2_e06.py получили optional --direction-map с покрытием маршрутов, frozen copy и pins; native_argv использует именно копию stage/direction-map.json. PyTorch явно отвергает native direction-map. Defaults legacy RU↔EN остались прежними.

- ct2_e05_directions_corpus.json: 8 новых документов × 4 сегмента; по два документа EN→ES, ES→EN, RU→DE, DE→RU. SHA `31590001f92ade2673f89b98b33c8756ab98268e17c1a5f363a4a67b631fba0a`.
- ct2_e06_directions_corpus.json: 4 новых строго чередующихся EN↔ES turn, включая границу повторов. SHA `2688770bf149a312e84ccb6de3826ab0ae54565c8c44ac02b5d46be8de647ee1`.
- e05-e06-directions-preparation.json: 11/11 статических/CLI/schema checks, 36 уникальных новых текстов без совпадений с проверенными известными/legacy inputs. Native token counts пока не измерялись.

Для CPU4.6 E05 нужен research ABI: использовать --native-source Dependencies/vendor/CTranslate2 --runtime-version 4.6.0 в отдельном последовательном build window, затем передать полученную research library в E06. Обычный production binary E04a не экспортирует новый research batch/info API. Mac Big остаётся на PyTorch с уже resident2; его batch может исследоваться отдельно на неизменённом текущем runtime. CPU/MPS directions в E05 выбираются только после route-specific E04b решения.

Whole-text native E04b cases не заменяют реальный sentence-split путь приложения. Перед интеграцией перспективного backend нужны реальные сегменты и все обнаруженные condition/terminology cases, затем E11 app/lifecycle acceptance.
