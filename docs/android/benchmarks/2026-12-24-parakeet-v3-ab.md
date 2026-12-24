# Kat Android: Parakeet TDT v3 INT8 old/new, 24.12.2026

**Результат:** новый экспорт улучшил точность во всех восьми языках открытого корпуса, ускорил распознавание в данном эмуляторе, но увеличил выборочный пик PSS на 195 МиБ. Не менять production pin по одному измерению эмулятора; рекомендовать кандидат для устройства с физически подтверждённым запасом памяти, отдельно проверить v2 и sherpa/ORT.

## Точное происхождение

App acceptance 0.7.1 (31), source d1d4f76f; APK SHA-256 `f58d57611cc9505bb204f444c2db52db0cff4168f2850e32b62d9e200146b469`. Изолированный AndroidTest APK SHA-256 `47e6c77742b4b0ce65faf78d6e33eed676032a43bfe2b5987026cb2602609941`. Production APK не менялся, тестовый раннер не вошёл в штатное приложение.

- Baseline: [sherpa ONNX export](https://huggingface.co/csukuangfj/sherpa-onnx-nemo-parakeet-tdt-0.6b-v3-int8/tree/2bda32ec70b097a55adaa07d9a7173915b43cc78).
- Candidate: [sherpa ONNX export](https://huggingface.co/csukuangfj/sherpa-onnx-nemo-parakeet-tdt-0.6b-v3-int8/tree/47ae16ffe8296c615b38407145d645adf5f9e8c0), [upstream #4510](https://github.com/k2-fsa/sherpa-onnx/pull/4510), 24 depthwise + 5 subsampling convolutions оставлены FP32. Остальные 48 quantized; base [NVIDIA Parakeet TDT v3](https://huggingface.co/nvidia/parakeet-tdt-0.6b-v3); exact HF candidate API подтверждает CC-BY-4.0, base_model NVIDIA v3, те же 25 языков. Это не новый checkpoint производителя.
- Runtime неизменен: sherpa-onnx 1.13.8 (lock commit 11afbd009a7f8c08f4bcf2fc1b265d0df4670fbf; APK SHA `c85e2382e2ca12b0513826be926eaccfea896b4cbf568182e287671ba526f80d`), bundled ORT 1.28.2, APK SHA `7a2fb92eb67037837c3f0e428bd732fd0d05ced0546d9e740090c07573d8249a` (version string checked). ORT upstream input SHA `33847ad43bffe204699fd4a27f7f3603452a8cdaf2f9a44983a0bc31ffcf2da1`; APK differs by packaged bytes. [#3999](https://github.com/k2-fsa/sherpa-onnx/pull/3999) additive log guard is a later frontend change, not present in the unchanged official 1.13.8 C-API library. Both weights worked with old engine; new engine is not required for this export. Silero VAD unchanged, SHA `9e2449e1087496d8d4caba907f23e0bd3f78d91fa552479bb9c23ac09cbb1fd6`, native CPU greedy, 2 threads, 16kHz mono PCM, production `OfflineMedia.preloadNemo` / `transcribeParakeet` with same `RecordedSpeechSegments` (>30s, VAD boundary, forced overlap 0.5s).

| Part | Bytes old → new | SHA256 old | SHA256 new |
|---|---:|---|---|
| encoder.int8.onnx | 652184281 → 653312901 | acfc2b4456377e15d04f0243af540b7fe7c992f8d898d751cf134c3a55fd2247 | 269c3819b33395c9a85b68afa6378d76cb52ccb2f38cb9e657285c23e0a1ebe8 |
| decoder.int8.onnx | 11845275 → 11845274 | 179e50c43d1a9de79c8a24149a2f9bac6eb5981823f2a2ed88d655b24248db4e | 0222a86147299d4dee90edf95b6d13827edb42ad8b7c9cf0b2582f030937c0b5 |
| joiner.int8.onnx | 6355277 → 6355277 | 3164c13fc2821009440d20fcb5fdc78bff28b4db2f8d0f0b329101719c0948b3 | cbd02f3696e9944970111fb439d9c3fd365a80374565f13f2b9c7007d253fc98 |
| tokens.txt | 93939 (same) | d58544679ea4bc6ac563d1f545eb7d474bd6cfa467f0a6e2c1dc1c7d37e3c35d | same |

Хеши всех файлов проверены на хосте и в AVD. Общий размер +1 128 619 B (~1.08 МиБ). Сохранённые модели не должны принудительно перезагружаться/становиться невалидными до атомарной проверки полного нового пакета.

## Условия и результаты

AOSP36 arm64 emulator, 4 vCPU, 6 ГиБ, без внешнего network, camera, microphone. Mac M1 Max; не физический Android. Два прохода (детерминированная случайная последовательность 24.12.2026 и обратная) на каждую руку, отдельные процессы, warm-up; smoke old then new, full new then old; памяти отдельные процессы с sampling PSS 500ms, 8 одинаковых longest cases. Хеши всех исходных WAV и 202 PCM в AVD проверены. Thermal status 0 throughout. Нет использования личных записей, аккаунтов или пользовательской истории. Corpus FLEURS CC-BY-4.0 [exact revision](https://huggingface.co/datasets/google/fleurs/tree/70bb2e84b976b7e960aa89f1c648e09c59f894dd), LibriSpeech CC-BY-4.0 [OpenSLR](https://openslr.org/12); только public FLEURS+LibriSpeech (не MINDS, не user audio), ранее frozen synthetic EN/RU + зависимые шумовые варианты, отдельно derived long. Normalized WER (reg/punct, NFKC, apostrophe, ё/е) на первом проходе, не удваиваем n по повторам.

### Полная открытая речь: 136 записей, 2918 слов

| Group | Cases | Words | Errors old→new | WER old→new |
|---|---:|---:|---:|---:|
| FLEURS DE | 12 | 294 | 15→10 | 5.10→3.40% |
| FLEURS EN | 12 | 264 | 23→15 | 8.71→5.68% |
| FLEURS ES | 12 | 291 | 12→10 | 4.12→3.44% |
| FLEURS FR | 12 | 357 | 38→27 | 10.64→7.56% |
| FLEURS IT | 12 | 265 | 10→7 | 3.77→2.64% |
| FLEURS PL | 12 | 215 | 18→13 | 8.37→6.05% |
| FLEURS RU | 40 | 838 | 68→45 | 8.12→5.37% |
| FLEURS UK | 12 | 198 | 27→12 | 13.64→6.06% |
| LibriSpeech EN | 12 | 196 | 8→5 | 4.08→2.55% |
| Public aggregate | 136 | 2918 | 219→144 | 7.51→4.93% |

Дополнительно:
- Синтетическая короткая речь (зависимые 40 вариантов 8 фраз, 120 words): 25→7 ошибок (20.83→5.83%), EN 14.29→2.86%, RU 30→10%.
- Шум/цифровая тишина: 4→4 из 22 вызовов с выдуманными словами (EN2/11, RU2/11 оба), не решает hallucination; новые quiet frontend engine tests separately.
- 4 derived long samples (склейка публичных фраз, зависимые; EN/RU с паузой и без добавленной паузы): 127→26/454 errors (27.97→5.73%), EN 42.81→7.91%, RU 4.55→2.27%. Это stress control, не independent public WER.
- Full 202 cases, 1878.5 seconds audio, 404 calls each + warm-up. 0 empty speech, 0 unexpected error, second pass 202/202 deterministic. Full all RTF 0.04707→0.03938 (~16% faster); p50 377.4→314.3ms; p95 908.8→760.5ms. FLEURS RTF 0.04592→0.03838; Libri 0.04649→0.03839. Load 1.127→1.103s (warm OS caches, not a cold storage claim); instrument wall 179.52→150.60s.
- Smoke 36 cases ×2, 445.8 sec audio: public FLEURS 19→7/246 words; all 153→38/718 with dependent long and synthetic included; noise 4→2/10 (not sustained in full), RTF 0.0506→0.0425. Both arms PASS, both memory phases PASS. PSS baseline 69,025→69,047 KiB, after load 817,059→819,045 KiB, peak sampled 1,177,344→1,376,813 KiB (+194.8 MiB, +16.94%), final loaded 1,130,809→1,330,304 KiB. Sampled peak is lower bound, not physical device RSS, no simultaneous translation/TTS model. Full two time-phase instrumentation tests PASS; all six tests PASS.

## Интеграция для следующей сборки и границы

1. Preserve existing recognition routing (automatic with compact/Vox prefers TinyASR; EN classic/noncompact Auto -> Parakeet v2, RU -> GigaAM v3, others -> Whisper). v3 is explicit selection; do not make new v3 global Auto default based on this study.
2. Stage versioned candidate catalog identity with same languages and precise SHA/size/immutable URLs. Update recognition NOTICE attribution NVIDIA + csukuangfj, exact revised exporter commit and mixed precision encoder. Validate CC-BY-4.0 notices, migration old model not invalidated before verified complete candidate, download resume, checksum failure, offline fallback, upgrade history/selection preserved. Existing package remains usable. Принят компромисс скорости/качества и памяти: новый экспорт добавляется отдельным опциональным пакетом в разработке, не меняет Auto и не заменяет старый пакет автоматически. Публикации пока нет.
3. Before replacing old v3 for a device, test the actual supported device families under memory pressure (4/6/8GiB examples; not a preapproved RAM threshold), Android low-RAM flags and available RAM before/after model preload, 30s and >60s audio with VAD + forced cuts, simultaneous selected translation model and TTS, switching/cancellation, process survival and LMK, PSS and actual time. Keep old v3 or compact route if candidate does not fit memory budget. No claim low-memory physical safety from 6GiB AVD. Test v2 ordinary/quiet/noise/long EN control independently. New sherpa frontend/ORT CPU memory improvements require their own A/B with frozen old weights first; do not combine runtime/export change.
4. Scope: actual production recognition entrypoint tested via opt-in instrumentation, not model-selection UI/real mic/audio import, no physical phones or all 25 languages, no App Store/website rollout, no production pins changed.

### Проверка интеграции версии пакета (24.12.2026)

- В development catalog добавлен `parakeet-v3-int8-20261214`, старый `parakeet-v3-int8` сохранил точные прежние URL, SHA, размер и ID; только отображаемое имя уточнено датой `2025-08` (дата экспорта проверена). Все остальные записи каталога совпадают. Новый пакет не загружается автоматически; старый скрыт у новых пользователей, но виден при существующем выборе/состоянии загрузки или установки. Выбор сохраняется, пока пользователь сам не нажмёт «Использовать для распознавания» у нового проверенного пакета.
- JVM: 188 tests, 0 failures/errors, 1 прежний skip; `RecognitionRoutingTest` 7/7. Проверка pin/hashes/languages, отсутствие нового Auto-маршрута, модельный список для свежих/старых установок, названия RU/EN/ES/TR. Acceptance APK и AndroidTest собраны, каталог в APK совпал с source SHA.
- Изолированный Android instrumentation, настоящий `PackageRepository`: маленькие multipart пакеты с теми же двумя ID; предыдущий пакет и receipt неизменны после восстановления, старый lease доступен во время новой загрузки, неверный SHA последнего компонента не публикуется, retry устанавливает полный пакет, оба остаются при повторном открытии. PASS (0.228s). Никаких внешних обращений или пользовательских данных.
- На том же offline AOSP36 ARM64 AVD обе реальные модели перенесены в отдельные package paths и весь SHA проверен; обычное восстановление пакетов в приложении верифицировало обе; Settings → Models → ручной выбор нового `Parakeet TDT v3` после предыдущего. Обе модели и receipts остались на диске, encoder SHA обеих совпал после выбора. PASS (5.655s). Это проверка выбора и lifecycle, не новая физическая оценка RAM.
- Integration acceptance APK SHA-256 `41f348350f904322146e8c047d8ebd2e9605de55808cbf4ffe003695c6645485`; test APK SHA-256 `d61efe33ee0ef3b6fc669a8663256646430ef80a2da4dde86c25cc6339a87cef`; catalog SHA-256 `9b73c76526c7b76ce83a70728b2e2013b05bd556c104602beeef475bd665d4e7`. AVD остановлен. Production Kat/модели на устройствах не изменялись, релиз не опубликован.

## Compact evidence checksums (SHA-256)

- smoke-results.json: 94fc5dd68f1998d5eba161d3c55028fa52ffdb2b8b6b638555825bccc3d1b778
- full-results.json: 4d8a8830f267cd7c5c473bd1ecf96f6cb1f44226c3dea5e3f9c03d04678c91be
- full manifest: 76008b73730c6d800ac304876c41d3912ca907624b2c67ea883e5f8ea0685e94
- smoke manifest: 554a369980d15c8e7c3d58fc8e7faff1669032f76057d938338e982f99b58abf
- smoke/base timing JSONL: e3dd1e54b28f72d4d385e6601f6e108ef2d366d8161b4b904c9082b6c83eb925
- smoke/candidate timing JSONL: 59213e5378b079c8d5a984b644806d02b931677ef3d388a387388af2bd429101
- full/base timing JSONL: 753de1d5b710f9406b1898c57b8094043c1f29309deede77c576d9cca4fefd7f
- full/candidate timing JSONL: b7d6efbbc3df9b2a0034f76103c3cb26b03ae059ea36b9053d3010622eb11bb1
- smoke/base memory JSONL: 12484a1d3203b53ebe9628a3c90451a4141ceef3a4f591515350eca0b63f1bcb
- smoke/candidate memory JSONL: 72817f914433e3d2bd920e1e0790b69294c991b48edd0f3dbc7025912818f71a

Raw audio, transcripts, device identifiers, model weights, test APKs and local paths excluded from public artifacts. Only summary data shown here.

План продолжения: после завершения отдельных проверок зависимостей выполнить полный пересмотр Auto по языкам/режимам/уровням памяти и только затем обсуждать изменение маршрута.
