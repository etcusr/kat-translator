# E09 — параметры OPUS по измеренному узкому месту

[English](README.md)

**ПРИНЯТ УЗКИЙ MAC SCALAR-ПРОФИЛЬ; комбинированная E11 и shipping profile/device gates остаются отдельными.** Scalar EN→RU/RU→EN меняется с beam5 на beam3. Actual `Engine.run` подтвердил около10% улучшения полного запроса при стабильном контроле и лучшем p50/p95; свежий modern Mac app прошёл4/4теста без ошибок и пропусков. Для остальных поддержанных scalar-направлений остаётся beam5, ready Text/OCR сохраняет beam5 и принятую в E05 пакетную политику. Это приёмка ограниченного изменения, не итоговая Voice/Store/Compatible/physical-device приёмка. [Финальное решение](evidence/e09-decision.json), [app acceptance](evidence/e09-app-tests-r1/acceptance.json), [область общего Mac worker](evidence/e09-shared-mac-worker-scope.json).

## Почему запущен E09

Условие E09 выполнено: в принятом E05 PyTorch MPS пути тёплый `run_seconds` занимает примерно 99,9% полного запроса. Это совокупность работы worker — повторная токенизация, encoder, generation/beam search, синхронизация, перенос и декодирование выхода; отдельное время autoregressive decoder не измерялось. Изменён один фактор, beam5→3/1 при batch1. Нового перебора batch, token budget, threads, context или runtime не проводилось: для него не было отдельного установленного узкого места. Результат sampler не перемножается с выигрышем E05 batching. [Обоснование по исходным E05 данным](evidence/e09-prep/bottleneck-evidence.json), [план испытаний](../../research/TRANSLATION_TEST_PLAN.ru.md).

Хост — M1 Max 64 GiB; серии выполнялись последовательно без конкурирующих GPU/build/Simulator задач. OPUS Big, те же 18 исходных файлов FP16 в en-zle/zle-en, PyTorch 2.14.1/MPS, Python 3.11.17, macOS 27.2.1, residency2, batch1, budget960, вход480/выход512, без sampling. Model manifest SHA `34e29185…`; полный runtime receipt SHA `03621ed8…`, 23 303 файла / 818 822 520 B. Веса, precision и runtime не менялись между beam-профилями. [Model pins](provenance/pytorch-model-pins.json), [runtime freeze](evidence/e09-runtime-freeze-r1/runtime-input-receipt.json), [final profile](evidence/e09-final-profile.json).

## Исследовательский маршрут и статистика

Каждая серия использует свежие процессы A1/B1, B2/A2, A3/B3, Aend; парные блоки имеют одинаковый порядок inputs, drift сравнивает первый/последний A с тем же seed. Ниже — изменение суммы полного времени candidate относительно baseline; отрицательное значение быстрее. Warmup, conditioning, lifecycle и отдельный stress не входят в ordinary статистику.

| Серия | Ordinary inputs | Paired n/вариант | Три парных изменения | Дрейф контроля |
|---|---:|---:|---|---:|
| Screen beam3 | 37 | 111 | −10,111 / −10,057 / −10,106% | −0,030% |
| Screen beam1 | 37 | 111 | −34,738 / −35,520 / −35,444% | +0,234% |
| Working beam3 | 80 | 240 | −8,960 / −9,713 / −8,982% | +0,475% |
| Confirmation beam3 | 100 | 300 | −10,238 / −7,638 / −11,770% | −0,516% |
| Actual scalar beam3 | 100 | 300 | −9,508 / −8,943 / −12,517% | −0,395% |

[Исследовательский raw audit](evidence/e09-review/audit-summary-r1.json), [actual scalar audit](evidence/e09-actual-scalar-independent-review/audit-r1.json). Все контрольные drift ниже5%, thermal номинален; исходные ответы и контрольные блоки сохранены целиком. Это описательные результаты данных блоков, не доверительные интервалы и не обещание одинакового эффекта для каждого запроса.

Screen состоит из 29 известных ordinary +8 свежих ordinary и одного прежнего synthetic stress, вынесенного отдельно. Working80 добавляет43 новых inputs. После обоих working blind reviews профиль beam3 заморожен, затем один confirmation100 открывает прежние20heldout; итог по50RU→EN и EN→RU. Никакого ретюнинга после этих20 и повторной серии для выбора удачного drift не было. Stress screen имеет только3 paired наблюдения на вариант и не считается quality100. Последующий functional/actual scalar повторяет те же100; они не превращаются в новый независимый корпус. [Корпус и исходная фиксация](provenance/quality-corpus-v1/freeze.json), [working решение](evidence/e09-working-decision.json), [confirmation решение](evidence/e09-confirmation-decision.json).

Ориентир плана — устойчивое улучшение основной задержки около10% и более. Working был пограничным и допущен только к одному неизменному confirmation. В confirmation pooled изменение −9,8995%; в actual scalar −10,3476%. Строгий диагностический признак «каждая из трёх пар ≤−10%» **false** в обоих финальных сравнениях; это явно сохранено, а не округлено до PASS. Root обосновал ограниченное принятие после app gate сочетанием улучшения во всех трёх парах, стабильного контроля, p50/p95 и отсутствия новой подтверждённой major/critical ошибки. Скорость не заменяет проверку качества.

## Качество: beam1 отвергнут, beam3 имеет явные границы

Два model-assisted review читали слепые A/B packets, фиксировали решения до раскрытия mapping и timing. Для ранее разобранных exact ответов использовались сохранённые оценки; все новые/изменённые ответы прочитаны. Это не независимая человеческая экспертиза. В публикацию входят оба исходных набора оценок, notes, freeze и впоследствии раскрытые mappings. [Screen root](evidence/e09-blind-review-root/semantic-review.json), [screen второй review](evidence/e09-blind-review-independent/root-independent-review.json), [working root](evidence/e09-working-blind-review-root/semantic-review.json), [working второй review](evidence/e09-working-blind-review-independent/root-independent-review.json), [confirmation root](evidence/e09-confirmation-blind-review-root/semantic-review.json), [confirmation второй review](evidence/e09-confirmation-blind-review-independent/root-independent-review.json).

В итоговом разборе root уже знал обозначения предыдущей рабочей части: 80 оценок перенесены по точному совпадению исходника и обоих ответов, а не прочитаны заново вслепую. Новые 20 случаев оценены до раскрытия текущего mapping и timing. Контекст предыдущих решений был известен обоим reviewers; ограничения процедуры сохранены в исходных notes.

Beam1 ускорил ordinary примерно на35%, но добавил major перестановку условия standby «while»→«until», одновременно исправив major отрицание cache-return в другом известном ответе. Эти ошибки находятся внутри уже проблемных длинных ответов; баланс одной исправленной и одной новой существенной ошибки не доказывает приемлемость скоростной замены. Beam1 не допущен к working/heldout расширению. [Screen decision](evidence/e09-screen-decision.json).

Beam3 в final100 сохраняет **24 общих major случая на профиль у каждого reviewer:11EN→RU и13RU→EN; critical0, новых подтверждённых asymmetric major/critical0**. Изменились23из100ответов, но это не23исправления. Minor tradeoffs сохранены:

- «донос» добавляет нежелательную отрицательную коннотацию к нейтральному report; оба reviewer предпочитают baseline.
- Формулировка completion-status у кандидата ближе, но общие грамматические/backorder недостатки остаются; оценка преимущества ограничена.
- Кандидат опускает явное «separate» для доставки; второй reviewer относит это к minor преимуществу baseline, root отмечает неопределённость.
- Root предпочёл склонение Alex и аспект события с лампой как minor улучшения; второй reviewer не счёл допустимую неоднозначность подтверждённым семантическим выигрышем.

Общие ошибки времени, действий, документа и неполнота длинных OPUS-ответов остаются. Не делается утверждения об общем улучшении качества. Исследование переводит whole inputs; реальный app planner разбивает длинный текст, поэтому эти scores нельзя выдавать за качество готового приложения. [Полное решение с двумя оценками](evidence/e09-confirmation-decision.json).

Проверка coverage по всем conditioning/final-control данным не нашла новых вариантов ответов для corpus case/profile вне трёх paired блоков. Warm/lifecycle synthetic inputs учитываются отдельно и не расширяют quality corpus. [Screen/working coverage](evidence/e09-review/screen-working-output-coverage-r1.json), [confirmation coverage](evidence/e09-review/confirmation-output-coverage-r1.json).

## Перенос в actual scalar и сохранение r1

Первый `prepare` functional bridge успешно завершил подготовку, затем был заменён r2 до model execution по результатам source review: manifest мог проверять иной root, чем фактически загружал Engine. Исходная подготовка r1 сохранена неизменной. R2 закрепляет exact18 файлов actual root, config/receipts/beam slots, отсутствие aliases и pre/post hashes; отдельный reviewer проверил узкий diff. Это исправление harness provenance, не повтор измерения для благоприятного результата. [R1 архив](evidence/e09-scalar-bridge-prep/revisions/r1-before-model-root-binding/snapshot-manifest.json), [r2 source review](evidence/e09-scalar-bridge-independent-review/review-final-r2.json).

R2 завершил два процесса, **220 `Engine.run` вызовов и отдельно220 `Engine.count`**, с фактическими exit0. На каждом варианте100confirmation +6route +4lifecycle;108code0, одна ожидаемая decode-отмена и один input limit. Все100/profile input counts, tensors, полные строки и generated IDs совпали с research reference. Реальная остановка наблюдалась на третьем decode step; public result пуст, same-input recovery и logical unload/reload точны. Шесть route specifications проверяют actual RU/UK/BE prefix routing; четыре UK/BE маршрута остаются beam5 и совпадают baseline/candidate. Это технический regression smoke, не допуск beam3 для UK/BE. Ready batch в functional bridge не исполнялся; его AST остаётся неизменным. [Фактические operations](evidence/e09-scalar-bridge-execution-r2/operations.json), [functional decision](evidence/e09-scalar-bridge-execution-r2/comparison/decision.json), [root raw check](evidence/e09-scalar-functional-root-check.json).

После functional gate новая серия измеряет actual `Engine.run` без generate instrumentation. Baseline/candidate содержат ровно одно условное различие sampler:

`3 if (source, target) in {(en, ru), (ru, en)} else 5`.

| Actual scalar, 300 paired observations/вариант | Baseline5 | CandidateRUEN3 | Изменение |
|---|---:|---:|---:|
| Сумма полных запросов | 92,221823с | 82,679068с | −10,347610% |
| P50 полного запроса | 222,339708мс | 203,924041мс | −8,282671% |
| P95 полного запроса | 817,947292мс | 646,189000мс | −20,998699% |
| Sampled process footprint, max | 1465,376350MiB | 1471,860748MiB | +0,442507% |
| Sampled process RSS, max | 561,328125MiB | 559,812500MiB | −0,270007% |
| Metal allocation, max | 1075,765625MiB | 1083,765625MiB | +0,743656% |

Таймер включает count, prepare и complete actual run. First completed scalar почти совпадает с завершением ответа; это не first token, streaming или TTS. P95 nearest-rank описателен;300наблюдений достаточно по численному gate, но это100повторённых inputs. Память относится к отдельному Python worker, поля не суммируются; sampling100ms. После close Metal≈3,63MiB, но process footprint остаётся≈1,48–1,50GB: полного возврата RAM не заявляем. Это не whole-app/Voice память. Все1400measured/conditioning corpus responses точно совпали со своим functional профилем, новых output variants0. [Подробный actual audit](evidence/e09-actual-scalar-independent-review/README.ru.md), [полные1442ответа](evidence/e09-actual-scalar-independent-review/full-responses.jsonl).

## Объём доказательств

| Группа | Завершённые вызовы | Как считать |
|---|---:|---|
| Research screen + working + confirmation | 3752API requests | 28процессов;1792measured +1792conditioning +56warmup +112lifecycle;84validation records |
| Functional actual scalar | 220run +220count | Два процесса;216code0 +2cancel +2limit; count не является переводом |
| Actual scalar timing | 1442harness requests | Семь процессов;700measured +700conditioning +14warmup +28lifecycle;1435code0 +7cancel |
| Новый actual app gate | 4 PASS / 0 FAIL / 0 SKIP | Отдельная hosted application приёмка; не прибавляется к количеству corpus requests |

Эти количества не являются числом уникальных качественных примеров. Исходные JSONL сохранены полностью; публикуемые копии могут нормализовать локальные пути, но source/translation strings и generated IDs должны сохраняться точно, с отдельными source/public SHA. Runtime binaries, веса, signing secrets и E10 новый heldout не включаются.

## Интеграция и оставшаяся приёмка

Trial source меняет shared Python worker и нейтральный readiness log; старые источники сохранены, настройки подписи и проекта не менялись. Этот worker пакуется **во все три Mac профиля: Direct modern, Store modern с no-TLS CPython, Compatible с отдельным Index0.32.2**. Modern research измерение не ограничивает область изменения только modern-профилем. E11 обязан отдельно проверить фактические bundle/runtime/signature/dependency свойства каждого применимого профиля. Запуск на macOS27.2.1 не доказывает исполнение на macOS15. iOS/Android и CPU direction beam этим опытом не меняются. [Trial receipt](evidence/e09-product-trial-r1/receipt.json), [полная область и E11 gates](evidence/e09-shared-mac-worker-scope.json).

Новый short app gate завершён: **4PASS/0FAIL/0SKIP, actual app PID35422, xcodebuild exit0**. Default packaged worker35439 дал шесть точных scalar route outputs. Отдельный observer35448 загрузил тот же packaged worker и зафиксировал шесть exact scalar kwargs/token sequences плюс готовую группу8: beams[3,5,5,3,5,5,5], последний вызов batch8/beam5. Ready worker35457 подтвердил Text/OCR точные outputs и request-level cancellation с exact next output в том же worker. Активная decode-отмена отдельно доказана direct functional bridge; app cancellation не выдаётся за наблюдение внутренней decode-фазы. [App outputs](evidence/e09-app-tests-r1/app-outputs.json), [observer trace](evidence/e09-app-tests-r1/host-evidence/observer/trace.jsonl), [xcresult summary](evidence/e09-app-tests-r1/xcresult-summary.json).

Scalar3 и ready5 используют собственные точные oracles: шесть scalar route cards из functional r2 и прежние **actual E05 ready8/beam5** outputs. Приёмка не основана на nonempty или предположении scalar5==batch5. Сохранены28retained model files,1413source files,4settings,10resource pins; actual packaged inventory25511files (24179вResources/OpusPython +1332вResources/python) совпал до/после. DYLD подтвердил embedded native; strict signature verification завершилась0 без изменения signing settings. Отдельные существующие Python worker contract checks:15PASS. [App acceptance](evidence/e09-app-tests-r1/acceptance.json), [полный packaged inventory до](evidence/e09-app-tests-r1/packaged-runtime-before.json), [после](evidence/e09-app-tests-r1/packaged-runtime-after.json), [signature read](evidence/e09-app-tests-r1/strict-signature-read.json), [15worker checks](evidence/e09-worker-contracts-r1.json).

Retained native RU→DE проверка сохранила прежние ответы, включая известные ошибки locks→Burgen и package opening→Autopsie. Это доказательство неизменности применимого native пути, не улучшения качества. OCR использует готовые blocks, без новой image-recognition приёмки. [Native outputs](evidence/e09-app-tests-r1/native-outputs.json), [подготовка app](evidence/e09-app-gate-prep/README.ru.md), [Swift/shim review](evidence/e09-app-gate-review/source-review-final-r3.json), [oracle provenance review](evidence/e09-app-oracle-review/source-review-final-r2.json).

Отдельный [raw app review](evidence/e09-app-independent-review/README.ru.md) подтвердил32/32consistency checks без blockers по сохранённым receipts/outputs; модели/runtime повторно не загружались и не хешировались. Root принял это узкое изменение в [финальном решении](evidence/e09-decision.json). Полная Voice ASR→MT→TTS, все target profiles/devices, physical iPhone, production update/installation и release остаются E11. Новый профиль затрагивает общий Mac worker, поэтому Store/Compatible требуют своей проверки. Эта стадия не выполняет App Store публикаций, push или изменения аккаунтов/ключей. Для rollback сохранён прежний worker aa7b10c4…; откат изменения runtime/config не требует удаления моделей, настроек или истории.
