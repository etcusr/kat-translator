# Hy30: слепые пакеты полного screen

Source-only подготовка выполнена до чтения фактических outputs/state/native smoke. Только исходники, закреплённые план/расписания/корпуса и малые metadata receipts; weights/runtime не хешировались, heldout не открывался. План `1ce8ff01891f4573f80327538fd223f0b6cf2b62639342dda7ae2797be55ee40`: greedy7 + fresh2 + profiles7, 492 measured +32 warm. В текущем bench нет conditioning rows. Все Bn-контроли, repeats и seeds обязательны; выбор лучшего seed отсутствует.

## Будущий запуск после source freeze, peer review и root packets go

Из корня проекта только на M1 Max:

```sh
python3 -B .build/translation-continuation-2026-12-01/e10-hy30-blinding-prep-r1/blind_screen.py \
  --execute-after-completion \
  --output .build/translation-continuation-2026-12-01/e10-hy30-blind-r1
```

Helper проверяет собственный source freeze, 20 малых input pins и completed/exit0 всех16 runs **до открытия измеренных ответов**. Затем проверяет полный корпус, порядок, metadata/model/source pins, полные output SHA, sampler readback, code0 и coverage. Новая папка создаётся после валидации; исходные raw/receipts не изменяются.

## Для семантических reviewers

Читать `known29.json`, `fresh8.json`, `stress1.json`, `supplemental_warm.json`, `coverage.json`, `packet-manifest.json`. Первые три quality cohort раздельны; два warm input — отдельные дополнительные примеры. Каждый case содержит полный source и **все уникальные полные ответы**. Dedup только по точным UTF-8 bytes `raw_output`, когда он сохранён, иначе `output`; whitespace не нормализуется. У Bn отдельного native raw_output нет: используется полный сохранённый output. Все различия начальных/финальных контролей и повторных/seed ответов остаются.

A/B/C назначаются независимой детерминированной HMAC-перестановкой каждого case, с ключом, созданным до outputs. Буквы не имеют глобальной profile identity. Frequencies, origins, sampler, seed и timing не копируются в packet. Identical answers нескольких профилей оцениваются один раз как общий ответ, все origins остаются в mapping.

**До freeze обеих semantic reviews не открывать** `mapping.private-until-review.json`, `audit.private-until-review.json`, `label-key.private-until-review.hex`. Mapping связывает все source/run/profile/seed/строка/SHA с label. Private audit сохраняет source/raw pins, repeat stability и отдельную parity production→research greedy / native→HF stop. Несовпадения не отбираются и не превращаются автоматически в quality/speed решение.

Native smoke читается по SHA из плана только при actual execution; его8 production/research raw pairs и checks проверяются отдельно, smoke-примеры в screen quality cohort не включаются. Препаратор видит identities и не считается слепым semantic reviewer. Reviewers явно отмечают прежнее знакомство с Bn/native smoke и другие ограничения маскировки. Source syntax и synthetic checks не являются actual packet PASS. Helper не считает скорость/drift и не принимает профиль автоматически.
