# Hy30: возможность узкого Mac Text профиля — только source review

Дата: 2026-12-02. Хост подтверждён: M1 Max (m1-max). Это подготовка условного пути, не принятие модели. Final100, его ответы, analysis и новые 20 примеров не читались. Сборок, модельных импортов, inference, загрузок, изменений production и настроек подписи не было. Точные 26 исходников/manifest закреплены в [source-manifest.json](source-manifest.json).

## Вывод

Принципиального препятствия в C ABI для уже измеренного native-control не обнаружено: существующий Mac runtime использует greedy, native EOG, context 2048, prompt cap 1536 и MTP0. Но приложение сейчас не умеет выбирать Hy30: отсутствуют отдельный model ID, prompt, routing, download descriptor, ограничение RU↔EN и Text-only. Это конкретная работа по адаптеру/интерфейсу, а не повод объявлять runtime непригодным.

Условие начала: отдельное положительное решение root после обоих freeze final100 и раскрытия, без новых major/critical, с сохранением исходных quality/speed критериев. Далее нужен app host gate. До его выполнения модель не включается в общий каталог и не считается доступной пользователю. Working80 admission разрешал лишь final100.

## Неизменяемый профиль

| Параметр | Требование |
|---|---|
| Модель | tencent/Hy-MT3-30B-A3B-GGUF, revision f42e8581c94e4d1b2259d6171fa199a7fae56edd |
| Файл | Hy-MT3-30B-A3B-Q4_K_M.gguf, 19,502,694,048 bytes |
| SHA256 | 6e301af0e6d374ff16953dd61665c53e2993ef0b439e2d5ee28f1b6f6570bfea |
| Выбранная библиотека | WORK/e03-frozen-inputs/libTranslationRuntime.dylib; manifest SHA самой библиотеки 33ffc844a5c26371835c808825d93c9672e15985faa91b313d175c3a75832abe |
| Профиль | native-control; fingerprint 27bbd6258e9519e7b3448eba7740e8506659ae965607f17a495ab23d4def9b8a |
| Native load | ot_mt_load → threads 4, GPU layers 99, flash attention 1; mmap на Mac |
| Генерация | llama_sampler_init_greedy; seed2301 неактивен; stop через llama_vocab_is_eog; не подменять отдельным HF EOS120025 |
| Лимиты | context2048, batch512, ubatch128; prompt cap1536; ответ использует остаток context, без отдельного нового max_new_tokens |
| Токенизация | add_special=false; prefix/suffix controls=true; содержимое controls=false; явный BOS один |
| MTP | Mac build без KAT_IOS_MTP; MTP0. Ни draft, ни MTP2 для Hy не добавлять |
| Языки/режим | Только явный RU↔EN Text; не Auto, Voice, Quick, OCR/document или long-document профиль |

Строки prompt копируются побайтно из scripts/research/mac-index-runtime/hy30_profile.py. PREFIX состоит из BOS, REASONING, `reasoning_effort:no_think`, USER; content = `Translate the following text into {English|Russian}. Note that you should only output the translated result without any additional explanation:\n\n` + исходный текст; SUFFIX = ASSISTANT + `<think></think>`. Спецстроки: `<｜hy_begin▁of▁sentence｜>`, `<｜reasoning_mode｜>`, `<｜hy_User｜>`, `<｜hy_Assistant｜>`. Не заменять Unicode-разделители ASCII, не применять Index/Chinese prompt и не переносить instruction в control-token часть. Full token sequence/count должны совпасть с native smoke. Текущий bench лишь trim-ит whitespace; нового удаления think/role token из результата не добавлять.

## Минимальные точки изменения, если условие выполнено

1. **OfflineCore/TranslationModel.swift**: отдельный устойчивый raw ID (например `hyMT3_30B_A3B_Q4KM`, окончательный ID закрепить до сохранения истории), title/revision/modelCardURL/request. Не переиспользовать Index9B ID: иначе history/benchmark будут ложно атрибутированы. Case должен декодироваться на обеих платформах, но selectable только на macOS; iOS не должен разрешать загрузку или выбор. **LanguageSelection.swift**: connected только ru/en. **AutoTranslation.resolve и autoPlan** сохраняют существующие решения; новый ID не включать в их кандидаты.
2. **LlamaTranslationBackend.swift**: расширить load guard только для macOS Hy. Использовать существующие ot_mt_* load/run/cancel/free без альтернативного sampler wrapper. Для Hy нужен отдельный ограниченный single-request путь: native count 1...1536, без автоматического TextSegments.split, TranslateWork split/retry или document batching. Return code1 должен стать явным отказом «текст/ответ не помещается», а не скрытой сменой профиля. Code2 сохраняет cancellation. Остальные модели сохраняют старый путь. Текущий sourceCount считает request.text; у Hy туда входит инструкция. Не трактовать его как чистый source и не переносить текущий консервативный split на Hy без отдельного основания.
3. **RoutedTranslationBackend.swift**: явный Mac case → native retained backend (можно переиспользовать компактный native backend, поскольку load сначала unload всех). Default сейчас ведёт в MLX, поэтому новый case нельзя оставить в default. Не менять существующие Bn/Index2B/OPUS маршруты.
4. **PackageDownloadCoordinator.swift** и **assets/catalogs/models.json** → generator → **SharedModelAssets.swift**: отдельный ModelDescriptor/ModelDownloader с закреплёнными URL/revision/bytes/SHA; включить в restore/translationFiles/URL/bytes только Mac. ModelStore уже отделяет файлы по descriptor ID и проверяет digest; новый ID не должен совпасть с существующим. Не переносить research model в пользовательский store автоматически и не удалять прежние пакеты.
5. **AppModel.swift / ModelsView.swift / pipeline boundary**: явный выбор, понятный текст «Mac, RU↔EN, ограниченный текст», 19.5GB загрузка, высокая память. При переключении в Voice/Quick/OCR/document запретить вызов Hy или явно предложить пользователю сменить модель; не выполнять скрытый Auto/fallback и не менять пользовательскую настройку. Проверка должна быть и в pipeline/backend entry point, а не только скрытая кнопка. AppModel.load сейчас принимает .text/.voice, pipeline.run принимает audio/resultMode и общего ограничения модели по режиму нет. Text speakResult отдельно: первые host-пробы без TTS; доступное пользователю Text TTS требует проверки совместной памяти/отмены в одном AppPID. Не объявлять новый RAM threshold по standalone RSS.
6. **Лицензия/происхождение**: сохранённый официальный LICENSE проверен по SHA 974b62424d5627567283a4808181293e3ea53894cea7e75341d8e9f5f1b874cc (Apache-2.0). model-manifest закрепляет base revision e49cfa2853de9219845c81d3e96cb1010cacf133 и template SHA53e11a67caa40e918de4930d836829024973da39b357cec4f4bf5aa2da96717f. Для продукта добавить существующим способом attribution/ссылку на pinned model card/license; проверить дополнительные upstream NOTICE до распространения. Наличие Apache записи не заменяет проверку конкретно упакованных файлов. Во время этой задачи никакого распространения нет.

Указанные пути с OfflineCore относятся к shared/packages/OfflineCore/Sources/OfflineCore; Apple backend/model/UI пути — shared/apple. Список полных относительных путей и SHA дан в manifest. scripts/build-macos-runtimes.sh не задаёт ревизию vendor сам: будущий host seal обязан привязать реальную библиотеку к frozen identity, а не просто полагаться на название файла. Пересборка с иным runtime потребует отдельного transfer gate, даже если API совпало.

## Малый тестовый host путь без product default

**Шаг A — AppPID C ABI transfer** после разрешения root и свободного тяжёлого окна. В отдельном research host использовать уже существующий native dylib с тем же SHA и готовый GGUF, собственные synthetic known-working RU/EN строки. Тест в target app процессе вызывает ot_mt_load/count/run/cancel/free с exact prompt; сохраняет library/model/source hashes, actual counts, полные UTF-8 ответы, codes, TTFT/end-to-end, resource identity и AppPID memory. Сначала parity с фиксированными working ответами, затем pre-cancel, in-flight cancel/recovery, unload/reload, unsupported language, NUL/empty, over-budget. Никакого подбора sampler/seed. Это проверяет native путь внутри приложения; отдельно не доказывает routing/UI/download.

**Шаг B — isolated source-copy hosted route**: в owned копии committed source применить перечисленный минимальный candidate-ID/request/routing/Text-only patch. Test fixture с внешним readonly model path, отдельная suite UserDefaults/archive; не писать в реальные пользовательские модели/историю. В том же host проверить выбор/восстановление ID, реально вызванный native backend, отказ режимов, отмену и последующий успешный перевод. Включение только под отдельным test opt-in до решения. Ресурсы и signing settings — как у разрешённого host, без переопределения account/profile. AppModel init уже принимает ConversationPipeline, а pipeline init принимает TranslationBackend: это позволяет тестовый контролируемый маршрут. Нельзя маскировать Hy под .index9B ради этой инъекции.

**Шаг C — до production promotion**: одобрить точный source diff и identity; проверить реальный product UI/catalog/download install-resume-hash behavior, Text optional TTS/совместную память/lifecycle/pressure на Mac, сохранность пользовательских данных при update/rollback. В E11 не подменять все эти пункты прямым C ABI probe. Direct/Store/Compatible проверяются по фактически применимому маршруту; отсутствие проверки не объявлять отсутствием устройства/подписи.

## Открытые фактические границы

- Final100 качество ещё не раскрыто этому review; gate pending. Это достаточная причина не делать интеграцию сейчас.
- Текущий UI/backend/catalog не содержат Hy model ID и не ограничивают модель по режиму; compile/functional proof нового пути отсутствует, поскольку patch не применялся.
- Runtime и модель прошли исследовательский native-control, но конкретный будущий app bundle ещё не sealed/измерен; неизвестны whole-app память и пользовательские взаимодействия.
- Source-only просмотр не устанавливает совместимость на иных Mac/iPhone. Здесь не найдено основания считать отсутствие account/signing/device blocker.
- Ни license hash, ни отсутствие технического blocker не означают, что кандидат обязан быть принят. Окончательное решение следует final100 и фактическим app gates.
