# Hy30: условный working80 → final100

**Подготовка исходников; серия и новый input audit здесь не выполнялись.** Root закрепил отдельный научный допуск `e10-hy30-screen-decision-r1.json` (SHA `47188ea5cc3d33fc99256b7e04ed676ac5dbde4309dfb10ac425281a042a79a5`) только для `native-control` на working80. Это проверка качества отдельного Mac-профиля. Product/Voice/long-document принятие из неё не следует. Final100 остаётся закрыт до завершённой working80 и frozen working-review decision. Новые20 тексты, heldout.json и all.json автор подготовки не читал; working.json тоже не открывался.

## Что переиспользовано

`finalist_schedule.py` клонирует целые argv/env записи из уже закреплённых `hy30_schedule.py` screen schedules. `bench.py`, `hy30_bench.py`, `hy30_profile.py`, `run_series.py`, `analyze_series.py` и runtime не меняются. Full parent plan, обе schedules, native manifest/build receipt, official model manifest, прошлый Bn audit и corpus manifest сохранены целиком в `parent-inputs/`; их original/snapshot pins — в `parent-inputs.json` SHA `d52d7127e345f6c6057b8334ae5d5d8ac9aabbc863e1526df14c6b7bc7699783`. Это сохраняет исходную конфигурацию и доказательства целиком, не заменяет их пересказом выбранных полей.

Адаптер меняет только corpus, label/result path, заранее объявленный order-seed и ссылку на **новый** Bn audit. Python/native/model/metrics/sampler/stop/budget arguments наследуются из полных проверенных parent templates. Все новые outputs создаются в fresh каталогах; существующие серии сохраняются.

Builder SHA: `38a5aafc35f313c466c69768bf5cacb83c67d33f1ffb571c75df55b26d5f2253`.

Primary fingerprint (`native-control`): `27bbd6258e9519e7b3448eba7740e8506659ae965607f17a495ab23d4def9b8a`.

Остальные prospective fingerprints находятся в `profile-descriptions.json`; они не дают допуска к своему исполнению. Scientific decision не содержит обязательного `compute_reserved`: реальное последовательное окно принадлежит root/COORDINATION. Explicit CLI `--verify-large-inputs` отделяет будущий I/O audit от научного решения. Пока соседние model downloads/compute активны, prepare/run не исполняются.

## Закреплённые условия

- Bn: Index9B, MLX/metal0.32.5, MTP2, runtime inventory6574 / `b898fbe3…`, exact retained Index weights and worker. `verify_bn_e10_r2.py` (`25a68e6a…`) запускается заново после created каждого phase admission; при prepare audit должен быть завершён не более часа назад. Старый screen audit не проходит этот guard.
- Hy30: официальный `tencent/Hy-MT3-30B-A3B-GGUF`, revision `f42e8581c94e4d1b2259d6171fa199a7fae56edd`, Q4_K_M19502694048B, SHA `6e301af0e6d374ff16953dd61665c53e2993ef0b439e2d5ee28f1b6f6570bfea`; no_think/template/EOS остаются прежними.
- Context2048, prompt cap1536, выход ограничен оставшимся context. Профиль8192/4096 не допускается этим маршрутом.
- Нужен прежний успешный two-engine native smoke и те же библиотечные SHA. Во время **будущего** prepare `--verify-large-inputs` повторно проверяет SHA Hy30 файла19.5GB и двух native библиотек; это последовательный input audit, не inference. В текущей source-only подготовке такие bytes не читались.
- Каждая фаза: `A B B A A B A`, пары `[1,2], [4,3], [5,6]`, drift `[1,7]`. Один fresh процесс/полный проход на блок. Working order seeds: 10041/10042/10043; final seeds: 10051/10052/10053. Внутри пары порядок одинаков, последний A повторяет order первого.
- Для выбранного greedy sampling seed2301 неактивен. Для потенциального separately admitted `sampled-hf-allseeds` пары1/2/3 заранее используют2301/2302/2303 в обеих фазах; полный review всех ответов без выбора лучшего seed. Это три пары профиля с фиксированным набором seeds, а не три повтора одного seed. Root этот prospective design согласовал; текущий admitted profile остаётся native-control.

## Корпус и границы

Corpus manifest SHA `9f5e801f0eff733f0af1f41ddebde9d18c51dab99f5ef6471b707aa4bb9e3f3f`:

| Фаза | Corpus SHA | Охват |
|---|---|---|
| working80 | `d79d568a7625900e0071c297d46c900fb2a78f6beab567b10a21d5b63ccdcfe8` | 80, по40 в каждом направлении; known29 + fresh-screen8 + new-working43 |
| final100 | `5f675988214b32d41b6c2a2e5c08aca427d7948def34845526864ee5df19c834` | те же80 + prospective20, по50 в каждом направлении |
| new heldout20 | `807f25ed6338f44b441320f5a545d70ba0b5bff47c686551be1f3d4c1fbb9d2d` | новые20, по10 в каждом направлении; здесь не открыты |

Прежние exposed E09 heldout20 не называются новыми и не используются как unseen. После первого разрешённого чтения final100 новые20 уже раскрыты для этой линии исследования; любые неудачные попытки сохраняются, а повтор не объявляется новым unseen испытанием. Corpus amendment или profile change требуют новой версии/решения.

Working80 — следующий заранее предусмотренный quality gate на другом полном корпусе, не повтор screen ради благоприятного drift. Screen speed-inconclusive остаётся прежним результатом. Stress `mtp-synthetic_long_ru` отсутствует в этих ordinary cohorts и не превращается в успех long-document режима.

## Точный будущий CLI: working80

Запускать последовательно на M1 Max после завершения конкурирующего compute/download окна. Директории ниже fresh, текущие source-only файлы readonly.

~~~sh
cd <REPO>
KAT_HY30_BASE=<REPO>/.build/translation-continuation-2026-12-01
KAT_HY30_PREP="$KAT_HY30_BASE/e10-hy30-finalist-prep-r1"
KAT_HY30_WORK="$KAT_HY30_BASE/e10-hy30-finalist-working80-r1"
KAT_HY30_PYHOME=<REPO>/Dependencies/build/macos15/StandalonePython/python
KAT_HY30_PY="$KAT_HY30_PYHOME/bin/python3.11"

python3 -B "$KAT_HY30_BASE/verify_bn_e10_r2.py" \
  --output "$KAT_HY30_BASE/e10-hy30-finalist-working80-bn-r1.json"
python3 -B "$KAT_HY30_PREP/finalist_schedule.py" prepare \
  --phase working80 --decision "$KAT_HY30_BASE/e10-hy30-screen-decision-r1.json" \
  --bn-verification "$KAT_HY30_BASE/e10-hy30-finalist-working80-bn-r1.json" \
  --output "$KAT_HY30_WORK" --verify-large-inputs

env PYTHONHOME="$KAT_HY30_PYHOME" PYTHONPATH= PYTHONNOUSERSITE=1 PYTHONDONTWRITEBYTECODE=1 \
  "$KAT_HY30_PY" -S -B scripts/research/mac-index-runtime/run_series.py \
  --config "$KAT_HY30_WORK/schedule.json" --output-dir "$KAT_HY30_WORK/receipts"
env PYTHONHOME="$KAT_HY30_PYHOME" PYTHONPATH= PYTHONNOUSERSITE=1 PYTHONDONTWRITEBYTECODE=1 \
  "$KAT_HY30_PY" -S -B scripts/research/mac-index-runtime/analyze_series.py \
  --config "$KAT_HY30_WORK/schedule.json" --receipts "$KAT_HY30_WORK/receipts/state.json" \
  --output "$KAT_HY30_WORK/analysis.json" \
  --drift e10-hy30-working80-01-bn:e10-hy30-working80-07-bn \
  --pair e10-hy30-working80-01-bn:e10-hy30-working80-02-candidate \
  --pair e10-hy30-working80-04-bn:e10-hy30-working80-03-candidate \
  --pair e10-hy30-working80-05-bn:e10-hy30-working80-06-candidate
~~~

`plan.json.commands` содержит те же точные argv/env/cwd. Existing run_series сохраняет process PID/exit/log/resultSHA, требует все80 IDs/проход и **ноль skips**, все returncode0/непустые full outputs, допустимую thermal-серию. Он использует собственные bounded process groups; это console bench, не E11 hosted XCTest. Deadline каждого блока остаётся1800s из parent recipe. При ошибке сохраняется весь partial raw/receipt, автоматического resume/переписывания нет.

## Final100: отдельное решение после working80

Root сохраняет `kat.hy30.working-review-decision.v1` по `working-review.template.json`: status=`ADMIT_FINAL100`, exact fingerprint, profile_unchanged=true, new_heldout20_not_read=true, содержательный reason, pins полных quality reviews и фактических working `plan.json`, `receipts/state.json`, `analysis.json`.

Затем отдельный root decision по `decision-final100.template.json`: eligible=true/status=`ADMIT_FINAL100`, та же profile/fingerprint/parent/corpus/builder identity, screen evidence и pin working-review. Templates сами не являются admission и намеренно имеют PENDING/eligible=false.

Перед открытием all100 адаптер требует actual completed7/7 working processes, все80 results/0skip, точные rawSHA, exact runner/analyzer linkage, именно три предусмотренные пары+drift, frozen semantic review и неизменный fingerprint. Ни одного all100/heldout byte до этих guards он не читает.

~~~sh
KAT_HY30_FINAL="$KAT_HY30_BASE/e10-hy30-finalist-final100-r1"
python3 -B "$KAT_HY30_BASE/verify_bn_e10_r2.py" \
  --output "$KAT_HY30_BASE/e10-hy30-finalist-final100-bn-r1.json"
python3 -B "$KAT_HY30_PREP/finalist_schedule.py" prepare \
  --phase final100 --decision "$KAT_HY30_BASE/e10-hy30-final100-decision-r1.json" \
  --bn-verification "$KAT_HY30_BASE/e10-hy30-finalist-final100-bn-r1.json" \
  --output "$KAT_HY30_FINAL" --verify-large-inputs

env PYTHONHOME="$KAT_HY30_PYHOME" PYTHONPATH= PYTHONNOUSERSITE=1 PYTHONDONTWRITEBYTECODE=1 \
  "$KAT_HY30_PY" -S -B scripts/research/mac-index-runtime/run_series.py \
  --config "$KAT_HY30_FINAL/schedule.json" --output-dir "$KAT_HY30_FINAL/receipts"
env PYTHONHOME="$KAT_HY30_PYHOME" PYTHONPATH= PYTHONNOUSERSITE=1 PYTHONDONTWRITEBYTECODE=1 \
  "$KAT_HY30_PY" -S -B scripts/research/mac-index-runtime/analyze_series.py \
  --config "$KAT_HY30_FINAL/schedule.json" --receipts "$KAT_HY30_FINAL/receipts/state.json" \
  --output "$KAT_HY30_FINAL/analysis.json" \
  --drift e10-hy30-final100-01-bn:e10-hy30-final100-07-bn \
  --pair e10-hy30-final100-01-bn:e10-hy30-final100-02-candidate \
  --pair e10-hy30-final100-04-bn:e10-hy30-final100-03-candidate \
  --pair e10-hy30-final100-05-bn:e10-hy30-final100-06-candidate
~~~

## Что ещё проверяется при интерпретации

Семь raw JSONL остаются полными: metadata, load, два warmups, все80/100 output/raw_output и completion. Новые blinded packets должны сохранять provenance всех семи blocks и каждого ответа; качество known/working/new20 анализируется отдельно. Повторы не добавляют новых unique quality cases. Working даёт240 paired requests/arm и ещё80 drift-control; final —300 paired/arm и ещё100 drift-control.

`total_seconds` включает token count; load/первое использование выделены отдельно. Existing nearest-rank p50/p95 и sampled process memory сохраняют свой смысл; это не E11 interpolated p95, whole-app memory или Voice latency. Actual MLX versions/import origins, native library/model/manifest hashes, sampler readback и inherited GGML environment сверяются по metadata. При drift>5% или эффекте в пределах разброса точный speed gain не объявляется. Native greedy versus Bn — модель с её поддержанным runtime; чистое влияние модели или runtime этим не выделяется.

Builder не принимает продукт автоматически, не меняет каталог/Auto/Voice/iOS и не запускает download/build/inference. Здесь выполнены только чтение малых source/metadata, копии полных parent JSON, AST/static source checks и подготовка рецепта.
