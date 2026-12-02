# Hy30 working80/final100: отдельные пакеты слепой оценки

Статус: подготовлены исходники; helper не импортировался и не исполнялся. Никакие finalist JSONL, модели, runtime inventories или новые heldout20/all100 при этой подготовке не открывались. Проверены Python AST, небольшие source pins и порядок фазовых guards. Это не результат испытаний или семантической приёмки.

## Что переиспользовано

`blind_finalist.py` — узкий адаптер неизменяемого `e10-hy30-blinding-prep-r1/blind_screen.py` (bd2156534771ef9ce71b08467d54617b3032343218beb49116293818a26332be). Он вызывает прежние Inputs, metadata_check, result_population, full_output и mask_cases. Только список групп передаётся существующему masker в памяти. Исходный helper и прежние пакеты не меняются.

Scientific admission, fingerprint, родительские команды и допуск final100 проверяются функциями закреплённого `finalist_schedule.py` (38a5aafc35f313c466c69768bf5cacb83c67d33f1ffb571c75df55b26d5f2253). Его `model_and_smoke` не вызывается: позднее маскирование не повторяет хеширование19.5GB или загрузку модели. Состояние inputs подтверждается сохранёнными фазовыми receipts; masker проверяет source/metadata/raw hashes.

Активный source freeze — `source-manifest-r2.json`, SHA03c2554e6d32657248ca4154a81bd893890a2aaf37d330faee15985292362d09. Helper SHA07bec79a43df16b0a538453ce3d79fd88944f47f8afc6a0c9811c31ea81c7335. Первоначальный source-check и helper до уточнения exposure сохранены в `source-manifest.json`, `source-checks.json`, `revisions/`; они не исполнялись.

## Происхождение групп и границы знакомства

| Публичная группа | Источники | Как трактовать |
| --- | --- | --- |
| known29 |29 прежних известных примеров | Источники знакомы; текущие ответы finalist-серии новые. |
| fresh_screen8 |8 прежних E03 fresh | Это уже знакомые исходники, а не нынешние E10 screen8. |
| new_working43 |43 рабочие примера E09 | Исходники и OPUS-ответы уже раскрывались; новыми являются нынешние ответы Hy30/Bn. |
| new_heldout20 |20 новых E10 примеров, manifest807f25ed6338f44b441320f5a545d70ba0b5bff47c686551be1f3d4c1fbb9d2d | Единственный ещё закрытый текстовый набор; читается только после отдельного final100 admission. |
| supplemental_warm |2 известных прогрева | Все14 ответов сохранены отдельно, не входят в ordinary80/100. |

Нынешние E10 screen8 не входят в80/100, но остаются обязательной частью итогового решения. Эти результаты нельзя исключить из сравнения на основании отсутствия в новом расписании. Имена групп не означают, что все исходники prospective/unseen. Оценщик явно отмечает предыдущее знакомство; preparer, читающий карту и raw, не считается слепым оценщиком.

Поля `essential_meaning`, `kind`, `reference` переносятся из закреплённого корпуса, а не формируются после чтения ответов. При подготовке просмотрены только ключи, типы и cohort counts рабочего JSON; тексты не выводились. Heldout20/all100 не читались и заново не хешировались.

## Условия будущего запуска

Основная сессия сначала выполняет фазу утверждённым builder/runner. Для working80 сейчас существует отдельное root-решение47188ea5… с native-control; masker сам не допускает модель и не меняет профиль. Sampled-профили поддерживаются только при другом явном frozen decision; фиксированный набор2301/2302/2303 целиком сохраняется без выбора seed.

До первого чтения текущего корпуса требуются правильные source/plan SHA, exact profile/corpus fingerprint, семь разных положительных PID, все семь exit0/completed, zero skips, ровно80 либо100 измеренных результатов на процесс, правильные id/variant/result paths и control/candidate порядок. Для final100 дополнительно повторяется цепочка frozen working review→quality evidence→working plan/receipts/analysis и её равенство `working_admission` нового плана. `all.json` не используется без этой проверки.

После допуска проверяются точные команды/environment и неизменённые поля родительских recipes; metadata, corpus и manifest hashes; runtime/source/model identity в записанных metadata; полная упорядоченная raw популяция, два прогрева, реальные коды ответов, thermal validity и исследовательские sampler diagnostics, если профиль их использует. Завершение с пропуском, незавершённым raw или ошибкой проверки означает отказ от создания полного пакета; исходные результаты остаются на месте.

Пакет содержит560 либо700 измеренных occurrences и14 прогревочных. В каждой исходной задаче сохранены все семь ответов, включая четыре Bn (контроль дрейфа) и три candidate. Дедупликация действует только для byte-identical полных UTF-8 ответов одного case, с точной картой всех occurrences. Там, где raw_output присутствует, сохраняется именно полный raw; whitespace/текст не нормализуется. Секреты HMAC отдельно для двух фаз созданы до чтения finalist outputs; сами ключи не печатались. Порядок A/B/… независим для каждого case, seed/profile/frequency/timing остаются только в private map.

## Точный будущий CLI

Команды выполнять только на проверенном M1 Max после завершения всех семи процессов. `WORKING_PLAN_SHA256` и `FINAL_PLAN_SHA256` — SHA фактически созданных и закреплённых root plan.json; их значения нельзя выдумать до подготовки фаз. `source-manifest-r2` ниже уже закреплён. Используется обычный Python3 со стандартной библиотекой; моделевые окружения не импортируются.

```sh
python3 -B .build/translation-continuation-2026-12-01/e10-hy30-finalist-blinding-prep-r1/blind_finalist.py \
  --phase working80 \
  --plan .build/translation-continuation-2026-12-01/e10-hy30-finalist-working80-r1/plan.json \
  --plan-sha256 "$WORKING_PLAN_SHA256" \
  --source-manifest-sha256 03c2554e6d32657248ca4154a81bd893890a2aaf37d330faee15985292362d09 \
  --output .build/translation-continuation-2026-12-01/e10-hy30-finalist-working80-blind-r1 \
  --execute-after-completion
```

После отдельного final admission, неизменного профиля и полной final100 серии:

```sh
python3 -B .build/translation-continuation-2026-12-01/e10-hy30-finalist-blinding-prep-r1/blind_finalist.py \
  --phase final100 \
  --plan .build/translation-continuation-2026-12-01/e10-hy30-finalist-final100-r1/plan.json \
  --plan-sha256 "$FINAL_PLAN_SHA256" \
  --source-manifest-sha256 03c2554e6d32657248ca4154a81bd893890a2aaf37d330faee15985292362d09 \
  --output .build/translation-continuation-2026-12-01/e10-hy30-finalist-final100-blind-r1 \
  --execute-after-completion
```

Рабочий каталог обеих команд — `<REPO>`. Новая попытка требует нового output-имени; прежние пакеты не перезаписываются. Существующий analyze_series остаётся отдельной операцией; masker не считает скорость и не превращает структуру пакета в приёмку.

## Передача оценщикам

Передавать только перечисленные в packet-manifest `public_files`: непустые группы и coverage. Каждая группа содержит явное source_exposure. Не передавать ключ, mapping.private-until-review.json и audit.private-until-review.json до замораживания семантических оценок. Даже общий ответ обеих моделей нужно оценивать; отсутствие разницы не означает отсутствие существенной ошибки. Оценить все уникальные ответы каждого case по смыслу, отрицаниям, числам, участникам, условиям и последней инструкции; не выбирать лучший seed или удобный повтор. Существенные разногласия оценщиков сохраняются.

Точная скорость допустима только по отдельному анализу трёх пар и контроля дрейфа; превышение5% означает неопределённую точную разницу скорости. Сохранённые screen8/stress результаты, ограничения бюджета2048/1536 и разрешение только отдельного Mac-профиля остаются частью научного решения.
