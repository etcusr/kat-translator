# E09: граница переноса на скалярный OPUS Big

**Source-only записка. Не решение об интеграции.** Проверенный сейчас worker сохраняет beam5 и в `Engine.run`, и в `Engine.run_batch`. Положительный итог research screen/working/confirmation сам по себе не подтверждает batch8 с beam3.

## Что именно совпадает с текущим shipping scalar

| Участок | Проверенная связь |
|---|---|
| Модель, tokenizer, runtime | `TorchBatch` наследует `Mps`, который загружает именно production `opus_gpu.py` и создаёт его `Engine`. Это те же два Marian-направления, FP16/MPS, offline, seed0, threads4/interop1, без MPS CPU fallback. Runtime/model receipts закрепляются серией. |
| Вход и count | Обе стороны вызывают production `request_input`: en→ru/uk/be получает соответствующий `>>rus/ukr/bel<< ` prefix; обратные направления — исходный текст. `Mps.count` делегирует `Engine.count`, то есть `tokenizer(text, truncation=False).input_ids`. Предел480 включает этот prefix и специальные токены tokenizer. |
| Профиль generation | Shipping scalar: `num_beams=5, max_new_tokens=512, do_sample=False, stopping_criteria=self.stopping`. Research baseline: те же значения и тот же объект stopping; единственная исследуемая настройка — аргумент beam. В обеих ветках `torch.inference_mode()`, вход на MPS и последующий `mps.synchronize()`. |
| Представление singleton | Scalar tokenizes строку; adapter — одноэлементный список с `padding=True`. Для единственного непустого элемента padding до собственного максимума не добавляет позиции; ожидаются те же input IDs/mask. **Сохранённые E09 rows не являются отдельной проверкой фактического равенства scalar/list tensors или вызова shipping `Engine.run`.** Это нужно связать при подтверждении actual production. |
| Завершение и текст | Scalar требует len(ids)<513 и последнюю EOS; adapter берёт первую generated EOS после decoder-start и требует её позицию+1<513, затем удаляет batch padding. Для успешного singleton без хвостового padding это одинаковый EOS/limit контракт. Оба decode(skip_special_tokens=True).strip(). Полные строки и IDs E09 сохранены. |
| Residency | Обе модели остаются в `Engine.models`; измеренные E09 requests имеют zero actual loads/cache hits. Это сравнение тёплого generation, не ускорение cold model load. |

Источники: `scripts/research/mac-index-runtime/opus_bench.py:148–189`, `ct2_torch_batch.py:7–62`, `ct2_bench.py:131–188`, `shared/native/OpusGPU/opus_gpu.py:10–102`. SHA этих малых исходников и AST facts — в соседнем `scalar-production-bridge-source.json`.

## Где эквивалентность ограничена

E09 обходит `Engine.run` и JSON wire, вызывая `model.generate` через adapter. Перед generation есть дополнительный подсчёт длин, проверка всех model parameters, explicit prepare/synchronize и Python grouping/accounting. Research request включает count + prepare + complete batch. Это не время Swift segmentation, очереди, pipe, ASR или TTS.

Отличаются ошибки: adapter имеет capacity65536 и per-item code1 для пустого результата; scalar возвращает пустой ответ через exception/code−1. При batch1 budget960 не ограничивает уже допустимые ≤480 входы. Research pre-prepare cancel не доказывает отмену активного decode или соблюдение request-ID watermark в worker. Позитивные совпадения обычных завершённых ответов нельзя распространять на все эти границы без адресной функциональной проверки.

Кроме того, приложение всегда планирует OPUS сегменты. Research E09 whole-case текст может включать несколько предложений; `OpusGPUTranslationBackend.translate` применяет `OpusTextSegments.split`, а готовые Text/OCR используют `translateReady→run_batch`. Даже ready group из **одного** элемента остаётся `run_batch`, не scalar.

## Минимальный путь после положительного качества и confirmation100

1. **Закрепить actual scalar bridge.** В новой отдельной подготовке сохранить текущий принятый worker целиком и runtime/model/tokenizer/corpus pins. Для подтверждённого 100-case набора сопоставить research batch1 beam5 с фактическим baseline `Engine.run`: input tensors/count, EOS/полный текст; token IDs можно наблюдать тонкой исследовательской обёрткой generate, не менять product API. Если появляется расхождение, сначала объяснить его; scalar baseline не объявлять доказанным по сходству исходников.
2. **Только разрешённая scalar-кандидатная правка.** При положительном gate изменить beam лишь в `Engine.run` 5→3. `run_batch` остаётся5 с принятым batch8/budget960. Не вводить пользовательский/ENV sampler или менять routing. Проверить AST/diff: один generation factor; count/prefix/limits/stopping/wire/residency прежние. Исправить фактически неверный будущий ready log `Metal FP16 beam5` на точное описание раздельных scalar/ready профилей.
3. **Свежая прямая production серия.** Новый helper по проверенному E05 шаблону вызывает actual old/new `Engine.run`, затем worker wire. Три пары + заключительный baseline, отдельные fresh processes, тот же standalone/runtime и фиксированный corpus, warm resident directions, совпадающий порядок. Не переиспользовать hard-pinned E05 confirmation как будто scalar contract остался прежним. При 100 cases/block получится 300 paired observations/variant; все ответы, first-completed-request, p50/p95, drift/thermal/process memory сохраняются. Связать each-profile output с подтверждёнными research references и рассмотреть все новые расхождения до принятия. Активную отмену наблюдать в stopping criteria, сохранять пустой public result и exact same-input recovery; отдельно wire request-ID/late-cancel/reuse/unload.
4. **Actual Mac app и E11.** В свежем hosted app применить `OpusGPUTranslationBackend.translate` и routed scalar Voice/Quick, настоящее splitting/limit retry, progress/cancel/unload. Повторить prepared-ready Text/OCR на неизменном beam5 и проверить их собственные baseline outputs. Sample AppPID и worker отдельно; один MT fixture не доказывает комбинированную Voice RAM. Затем существующий E11 проверяет ASR→scalar MT→TTS и combined memory. Никаких выводов о native CT2, iOS или других моделях из этого scalar PyTorch результата.

### Конкретные зависимые утверждения в тестах

`apps/macos/tests/runtime/OpusGPUIntegrationTests.swift:106–125` сейчас сравнивает ready Text/OCR с scalar exact strings. E11 common также содержит scalar/ready parity и provenance «beam5». При раздельных beam3/beam5 это больше не универсальный инвариант: сохранить отдельные pinned expected outputs для каждого профиля и проверить тот же порядок/полноту/cancellation. Не ослаблять проверку до nonempty и не объявлять ожидаемыми любые расхождения. Исторические B0/Bn host/source/evidence остаются неизменными; selected E11 provenance должна явно называть scalar3/ready5.

**Batch8 + beam3 требует самостоятельного совместного доказательства** на actual production `run_batch`: качество всех сегментов и порядок, padded EOS/limits/cancel/reuse, paired end-to-end gain против принятого beam5 batch8 и app acceptance. E09 batch1 этого не предоставляет. Самый узкий допустимый будущий scope — scalar Mac OPUS Big; это пока только план.
