# E09: свежая серия actual Engine.run после functional bridge

**SOURCE PREPARED ONLY.** Root запускает после успешного exact r2 functional bridge в отдельном свободном M1 window. Production не изменяется. Новый узкий runner переиспользует существующие Stage/schedule/run_series/analyze_series, ProductionPool и измерители E05/E09. Старые helpers и raw не редактируются.

## Закреплённое сравнение

Baseline — сохранённый actual scalar `Engine.run` с beam5. Candidate — тот же worker с единственным conditional beam3 только для EN→RU/RU→EN; UK/BE и ready `run_batch` остаются beam5. Корпус — прежние 100 confirmation inputs; новых примеров качества здесь нет. Generate observer из functional bridge не устанавливается. Actual kwargs/token-ID equivalence опирается на обязательный успешный functional receipt и exact worker pins; timing сохраняет полные ответы и сверяет их с соответствующим профилем.

Фиксированы seed6900 и семь свежих процессов A1/B1, B2/A2, A3/B3, Aend; три пары и begin/end drift. Каждый процесс: два route warmups → 100 conditioning requests → 100 measured requests → четыре lifecycle requests. Итого 700 measured, 700 conditioning, 14 warmups и 28 lifecycle = 1442 harness requests; в трёх парах по 300 measured на вариант. Запрос включает count/prepare/actual run; прогретая measured часть требует отсутствие новых model loads. First completed batch в этом scalar adapter — окончание готового scalar ответа, не first token и не задержка TTS.

Legacy ProductionAdapter принимает validation-only `beam=5`; он не передаёт этот аргумент в `Engine.run`. Истинный профиль в worker source и metadata — baseline5/candidateRUEN3, подтверждён actual functional generation. Эти два значения записываются отдельно, чтобы не выдавать legacy guard за sampler кандидата.

## Команды будущего root window

Рабочий каталог `<REPO>`. Fresh output обязателен.

```sh
/usr/bin/python3 -B .build/translation-continuation-2026-12-01/e09-scalar-bridge-prep/scalar_series.py prepare \
  --prepared .build/translation-continuation-2026-12-01/e09-scalar-bridge-inputs-r2/prepared.json \
  --functional .build/translation-continuation-2026-12-01/e09-scalar-bridge-execution-r2/comparison/decision.json \
  --output .build/translation-continuation-2026-12-01/e09-actual-scalar-r1

/usr/bin/python3 -B .build/translation-continuation-2026-12-01/e09-scalar-bridge-prep/scalar_series.py execute \
  --stage .build/translation-continuation-2026-12-01/e09-actual-scalar-r1
```

Prepare читает только малые pinned inputs/источники и закрепляет schedule. Execute до и после timed процессов использует существующие полные runtime/model verification, затем строгий generic analysis: семь completed blocks по100, отсутствие skipped rows, paired ratios, drift. Helper/source/functional/model bindings фиксируются до исполнения и повторно проверяются. При ошибке стадия failed сохраняется; продолжение требует конкретной причины и нового каталога.

## Интерпретация

Это прямое новое сравнение actual scalar5 с actual scalarRUEN3, без умножения выигрышей из research sampler или E05 batching. Root отдельно оценивает paired totals, p50/p95 на300 наблюдениях, дрейф контроля, full-output parity и thermal. Порог дрейфа5% остаётся обязательным для точных speed claims. Helper не принимает профиль автоматически и не компенсирует слабый результат новым подбором seed/windows.

Замеры footprint/RSS/Metal относятся к отдельному Python worker process и не суммируются; они не описывают whole-app/Voice память. Swift splitting, queue/wire, UI progress, ASR/TTS, iOS и физическое устройство остаются отдельными app gates. Ready beam3+batch8 этим сравнением не исследуется. Сохранённые 100 inputs уже использовались в confirmation и не становятся новым heldout corpus.

На момент freeze выполнены только AST/compile новых timing helpers; никакой prepare/execute/import Torch/model здесь не выполнялся.
