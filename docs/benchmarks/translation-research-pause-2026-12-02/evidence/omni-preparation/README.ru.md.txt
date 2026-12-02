# E10 — подготовка audio-only Index-Translate-Omni 2B на M1 Max

Статус: подготовлено; веса, установка Python-пакетов, модель, MPS/GPU, синтез звука, сборка/запуск тестового приложения не выполнялись. Хост Commander проверен: host_id=m1-max, Apple Silicon arm64, hostname <HOSTNAME>; macOS 27.2.1 / 26B131. Другие компьютеры не использовались.

EN↔ZH Voice является применимым сценарием Kat: языки и соответствующие голоса есть в каталоге, текущая цепочка использует ASR→перевод→TTS. Это позволяет допустить отдельный E10 gate речи при разрешённых license/environment условиях. Из факта поддержки русского текста нельзя выводить поддержку русского аудио Omni.

## 1. Неизменные официальные входы

HF repo: IndexTeam/Index-Translate-omni-2B.
Revision: 00303f1ec75bc736f81e3be0561e151ff0c4ec72.

| Артефакт | Байты | SHA256 |
|---|---:|---|
| language/model.safetensors | 4 780 810 864 | be79b148b97c00990a973eaa536671c002958e642070e4abb3f137e75666c474 |
| modules/audio529.safetensors | 1 312 692 284 | 1241e5e8710579ad79a3a4cef3a627fe4993ed5f4fffe01a99f9fbe0be6e9d05 |
| language/tokenizer.json | 12 807 196 | fe000e3ed39ed12b8d2481d527d44f93c65d37e87645d2dcc80d1bf9d50d2927 |
| language/merges.txt | 3 353 259 | a9d356d7bdf1ef4949e3e748e95b8e10ad9d4e2e838eddc38a0a7b6b94d1db8d |
| language/vocab.json | 6 722 759 | ce99b4cb2983d118806ce0a8b777a35b093e2000a503ebde25853284c9dfa003 |

Полный audio-only набор: 37 файлов, 6 116 516 678 байт; два файла весов — 6 093 503 148 байт. Downloader сохраняет оригинальную структуру и все небольшие source/config файлы. modules/visual297.safetensors (1 325 699 152 байт) исключён. Наличие vision/talker секций в config.json не означает загрузку vision, talker или speech-to-speech декодера: native loader использует только выделенные language/audio файлы и возвращает текст. TTS остаётся компонентом Kat.

32 небольших файла уже скачаны и проверены по размеру и Git blob из immutable HF API; receipt сохраняет SHA256 каждого. Большие tokenizer файлы и веса ещё не скачаны. Для не-LFS tokenizer файлов SHA взяты из проверенного текущего weights-manifest.json. Исторический raw-weights-manifest.original.json содержит старый README; его несовпадение с современным README не является повреждением весов. Downloader закрепляет текущий snapshot.

Файлы:

- official-2b-api.json и source-download-receipt.json — HF metadata и проверка малых файлов.
- official-2b/ — неизменённые официальные источники/конфиги.
- audio-download-manifest.json — точные 37 URL, SHA, размеры.
- audio-profile.json — prompt/template/EOS/параметры и hashes источников.
- primary-metadata/modelscope-omni2-api.json — официальный mirror подтверждает SHA обоих весовых файлов.

Первичные источники: [HF snapshot](https://huggingface.co/IndexTeam/Index-Translate-omni-2B/tree/00303f1ec75bc736f81e3be0561e151ff0c4ec72), [native guide](https://huggingface.co/IndexTeam/Index-Translate-omni-2B/blob/00303f1ec75bc736f81e3be0561e151ff0c4ec72/NATIVE_INFERENCE.md), [официальный ModelScope](https://modelscope.cn/models/IndexTeam/Index-Translate-omni-2B).

## 2. Лицензии: известное и оставшийся gate

| Компонент | Найденное основание | Граница |
|---|---|---|
| Omni 2B language, tokenizer, audio tower и connector | Главный README Index содержит отдельный раздел Omni и в конце ссылку Apache-2.0 | В самом immutable HF snapshot отсутствуют LICENSE и поле license; ModelScope License/LicenseLink/LicenseName также пусты. Область применения корневой лицензии к точным файлам пакета требует отдельного зафиксированного решения |
| Исходный Index-Translate-2B | HF card на 9bc08445315723eb9b77d1b93505915eb03c3f01 явно apache-2.0 и ссылается на корневую лицензию | Его model.safetensors имеет другой размер/SHA (4 548 216 776; 2f499211fe352913464be69365e2e5724f913051efb3ae2b6fd0fa617a4c0b60). Тождество с language/ Omni не доказано |
| Qwen3.5-2B | Snapshot 15852e8c16360a2fea060d615a32b45270f8a8fc содержит Apache-2.0 LICENSE | Это лицензия этого upstream checkpoint; отдельный grant trained Omni connector не следует только из сходства архитектуры |
| Qwen3-Omni-30B-A3B-Instruct | Card на 26291f793822fb6be9555850f06dfe95f2d7e695 содержит license_name apache-2.0, license other | Класс аудиоэнкодера называется Qwen3OmniMoeAudioEncoder; это не доказывает конкретное происхождение обученных Omni audio529 tensors |
| Native index_omni Python | Сохранены точные исходники из официального HF пакета, корневой проект ссылается на Apache-2.0 | HF пакет не добавляет отдельной лицензии. Учитывать вместе с решением о scope исходного проекта |
| Transformers 5.6.0 | Apache-2.0 LICENSE на pinned release commit; включает классы Qwen и WhisperFeatureExtractor | Feature extractor не содержит Whisper weights. При загрузке аудио не нужно скачивать отдельный Whisper checkpoint |
| Torch и все Python-зависимости | dependency-license-metadata.json содержит 58 точных distributions, metadata/RECORD SHA существующих, URL/SHA wheel новых, license metadata/classifiers | Лицензии зависимостей не заменяют лицензию весов. После явной установки сохранить LICENSE/NOTICE из точных wheel, включая bundled библиотеки |

Корневой Index README и LICENSE сохранены ранее в ../translation-continuation-2026-12-01/e10-prep/ на git commit 5bc437dffea3a7605604e70e6a459c44e6fea19f. [README](https://github.com/bilibili/Index-Translate/blob/5bc437dffea3a7605604e70e6a459c44e6fea19f/README.md), [LICENSE](https://github.com/bilibili/Index-Translate/blob/5bc437dffea3a7605604e70e6a459c44e6fea19f/LICENSE).

Это pending decision, а не утверждение, что Apache заведомо неприменима. Root может оценить официальную ссылку семейства и сохранить обоснование scope; если доказательств недостаточно, следующая независимая работа — environment compatibility без весов. Сторонним лицам сообщения не отправлялись.

admission-template.json по умолчанию ничего не разрешает исполнять/скачивать. Root оформляет admission.decided.json по фактическим результатам E09, license и свободному compute-окну. Это локальная фиксация уже согласованного исследовательского плана, не просьба пользователю об очередном общем разрешении.

## 3. Изолированное окружение

Официальный native guide: Torch 2.11.0+cu129, Transformers 5.6.0, Safetensors 0.7.0. Loader требует именно Transformers 5.6.0.

На M1 найден Torch 2.14.1 в Dependencies/build/opus-gpu/OpusPython. В продуктовых путях Transformers 4.57.6 и 5.17.0 — ни один не соответствует loader gate. Они сохраняются без изменений.

environment-plan.json фиксирует:

- Существующий standalone CPython 3.11; executable SHA f6098a8ffd3ef8717ed80bb256c319a4b1e70ce8f4d50e472b3a80079f1ddc5c.
- 36 существующих distributions через отдельные ссылки на чтение; whole OpusPython/IndexPython не добавляются в sys.path.
- 22 новых wheel только в свежий owned site: Transformers 5.6.0, Safetensors 0.7.0, Accelerate 1.16.0, Librosa 0.11.0, Pillow 13.0.0 и точные CPU audio dependencies.
- Общий объём новых wheel 84 669 370 байт. Ни один wheel пока не скачан/установлен.
- NumPy 2.2.6 выбран в отдельном site для совместимости закреплённого Numba 0.61.2/llvmlite 0.44.0 и SciPy 1.15.3. Production NumPy 2.4.6 не меняется. Librosa latest на момент metadata требует Python ≥3.12; поэтому взят явный 0.11.0.
- 82 active dependency constraints для CPython3.11/Darwin/arm64 проверены по metadata: отсутствующих или конфликтующих зависимостей нет. Это проверка метаданных, не ABI/import/исполнение.
- FlashAttention/FLA/causal-conv1d/mamba-ssm/Triton/torchvision/torchaudio не входят в этот рецепт. Их не ставят «для ускорения»: optional CUDA paths могли бы изменить исполнимый граф.

Transformers release tag v5.6.0 разрешён до commit 3e80155a968c1080f11b2710e8b31741ac5ab0ed. Wheel transformers-5.6.0-py3-none-any.whl SHA def5aac47b28e2f1386fa64f2f458a5474ba7733ab74c1765e7c67a79d1f1cbd. [Release source](https://github.com/huggingface/transformers/tree/3e80155a968c1080f11b2710e8b31741ac5ab0ed), [PyPI metadata](https://pypi.org/pypi/transformers/5.6.0/json). Рецепт является новой Mac portability-конфигурацией; его нельзя назвать повторением CUDA-окружения издателя.

omni_environment.py делает dry plan по умолчанию. При --execute он требует локальный admission, создаёт только новый .build каталог, проверяет существующие package METADATA/RECORD и Python SHA, ставит pinned URL с --no-deps --require-hashes --only-binary=:all: --target. Источники Torch и остальные продуктовые каталоги не переписывает. Python bytecode и runtime caches ограничены owned путями/отключены. Факт установки не выставляет MPS compatibility pass.

## 4. Что source audit говорит о MPS

| Область | Факт из закреплённого кода | Что проверить будущим smoke |
|---|---|---|
| Device | Native default использует device_map={'':0}; public API принимает override | Только device_map={'':'mps'}, фактическое размещение LLM/audio/connector на MPS |
| LLM dtype | Loader фиксирует bfloat16 и canonical 321 параметр | BF16 load, conv1d, full attention, GDN prefill/decode, finite outputs |
| Audio dtype | 525 tensor tower + 4 connector; strict assign=True, затем to(device), dtype сохраняется | Записать реальный dtype checkpoint; не подменять тихо FP16/FP32 |
| Decode/resample/features | Librosa на CPU → 16 kHz; WhisperFeatureExtractor 128 mel, hop160, n_fft400; затем mel переносится на device/dtype audio tower | Finite feature lengths и embeddings, пустое/битое аудио отдельно; CPU preprocessing не является MPS fallback |
| Audio attention | Qwen3OmniMoeAudioEncoder поддерживает SDPA/eager; Python код не требует CUDA для этого пути | Записать actual _attn_implementation и работу Conv2d/SDPA на MPS |
| GDN | При отсутствии FLA/causal-conv используется torch fallback; его recurrent state вычисляется FP32 | Скорость fallback неизвестна; не обещать преимущество 2B заранее |
| Autocast | torch.autocast('cuda', bfloat16) находится в image_generate | Audio-only задаёт load_visual=False и autocast не добавляет; этот image участок не основание отвергнуть speech gate |
| Разбиение audio windows | В исходнике 5.6.0 существует _prepare_attention_mask, но audio encoder forward передаёт encoder_layer только hidden_states/cu_seqlens; mask helper здесь не вызван | SDPA/eager и FA2 varlen не считать автоматически эквивалентными на длинном аудио. Начальный короткий smoke, >8s выделить; исходник не патчить без нового runtime experiment |
| Выход | Native greedy, max_new_tokens=256, EOS248044/248046, без streaming API | Сохранять token IDs/EOS/limit; лимит или пустой ответ остаётся отказом, а не вырезается из статистики |
| Отмена | Public audio_generate синхронный, loader сериализует вызовы; отмены Kat в этом интерфейсе нет | Процесс/таймаут возможен для research; product cancellation/reuse потребует отдельной реализации и E11 |

Источники: official-2b/index_omni/{loader,audio_encoding_2b35b,audio_generation,audio_frontends}.py; transformers-5.6.0-source/src/transformers/models/{qwen3_5,qwen3_omni_moe}/. Официальные файлы оставлены неизменными.

omni_audio_smoke.py:

1. --ops-only: сначала exact imports/version/origin, затем небольшие FP32/BF16 Conv1d/Conv2d/SDPA и native Torch GDN prefill+recurrent на MPS. CPU fallback запрещён. Это необходимая, но недостаточная проверка без весов.
2. Полный smoke: неизменный native loader, audio-only, exact SHA, один EN и один ZH fixture; ASR и перевод для каждого, два повтора = 8 вызовов. Обёртки наблюдают generate/encode_audio, не меняют параметры или веса.
3. --all-cases: 8 новых текстов × ASR/translation × 2 повтора = 32 вызова, из них 16 переводов и 8 независимых примеров качества.
4. report.json сохраняется после каждого ответа и при исключении. В нём полные тексты, token IDs, native max/EOS, dtype/device/attention, encoding/generation/total times, output flags. MPS counters after-call не названы peak; TTFT не измеряется этим wrapper.
5. Native assert-fixed защищает язык от изменения parameters; output limit и empty вызывают fail. Семантический разбор остаётся обязательным даже при functional pass.

## 5. Audio fixtures и честный baseline

Выбрана воспроизводимая собственная синтетика, поэтому публичный human-speech dataset/его лицензия не нужны для первого compatibility gate. Уже установленными системными голосами являются Samantha (English (US)) и Tingting (zh_CN); сохранён только voice inventory, звук не генерировался.

fresh-texts/prepared-corpus.json содержит 4 EN и 4 ZH текста: время/место, запрет перезапуска, два вместо трёх дней, изменение 15→50 с сохранением цены. Истинный transcript и semantic checks используются только при разборе; в Omni prompt даётся только task instruction и audio placeholder. Тексты свежие и отделены от старых исследований/fixture audio-import.m4a.

omni_fixtures.py без --synthesize подготовил только тексты. Явный --synthesize позже делает файл через say -o, затем WAV mono PCM16/16k через afconvert; ничего не проигрывает и не включает микрофон. Фиксирует voice/rate/argv, SHA AIFF/WAV, duration, peak и категорию ≤8s/>8s. Если голос отсутствует, остановится без загрузки. Локальная синтетика не заявлена как human-speech quality benchmark и не получает здесь новую лицензию на распространение OS voice audio. Human/live recordings добавляются только отдельно с собственной provenance.

Baseline weights уже лежат в public cache M1; фактические размеры совпадают с каталогом:

| Компонент | Кеш | Ожидаемый SHA256 |
|---|---|---|
| Whisper large-v3-turbo F16, 1 624 555 275 B | model-store/downloads/whisper-large-v3-turbo-f16.bin | 1fc70f774d38eb169993ac391eea357ef47c88757ef72ee5943879b7e8e2bc69 |
| English Lessac, 67 230 653 B | model-store/downloads/vits-piper-en_US-lessac-medium.tar.bz2 | 9e3febfacf0abf4270172d2958bcec246032b7e88efc2720840cc80c93de334e |
| Chinese Huayan, 67 255 926 B | model-store/downloads/vits-piper-zh_CN-huayan-medium.tar.bz2 | dbdfec42b91d9cee31cce9ff4b3e9c305eb6fbf60546d071f7e46273554cce6b |

Текущие полные SHA больших кешей во время чужой измерительной серии не считались. Перед использованием проверить их и каждый unpacked voice file по baseline-voice-manifests.json; клонировать/распаковать в owned host, не в пользовательское хранилище.

Перевод: Bn Index9B, MLX/MLX-metal0.32.5, собственные проверенные расширения и MTP2. Путь модели model-store/research/index9b-mlx-60fdfb; действующие runtime/worker и ссылки на исходный accepted manifest — в baseline-inputs.json. Не заменять на llama.cpp только ради удобства baseline.

Подготовлен отдельный source omni_AppBaseline.swift, будущий тест:
MacRuntimeTests/OmniAudioBaselineTests/testFileClosedTurnBaselineAndSharedTTS.

Он использует реальные RoutedASRBackend → RoutedTranslationBackend(.index9B) → SherpaSpeechBackend. Source/target заданы явно EN/ZH; whisper translate=false, no_context=true, greedy temperature0 — штатный путь. Для candidate-tts берёт полные Omni translations и синтезирует тем же Sherpa backend/голосом: Huayan при target zh, Lessac при target en. Сохраняет ASR transcript, translation, время каждого этапа и whole closed-turn chain, реальные WAV и SHA. Не использует фиктивный transcript или pretranslated baseline.

Этот source пока НЕ компилировался. Его нужно добавить только в owned Mac acceptance project, используя существующие настройки подписи/identity; в production project он не зарегистрирован. Уже готовый старый test host не может доказать исполнение нового XCTest без соответствующей сборки.

Env будущего host:

- KAT_OMNI_AUDIO_BASELINE=1.
- KAT_OMNI_RUN_KIND=baseline либо candidate-tts.
- KAT_OMNI_FIXTURES — frozen fixtures.json с SHA настоящих WAV.
- KAT_OMNI_ASR_PATH, KAT_MLX_MODEL_PATH, KAT_HUAYAN_PATH, KAT_LESSAC_PATH — проверенные public clones в доступном sandbox host.
- KAT_OMNI_INPUT_RECEIPT — файл с точными входами/runtime/source hashes.
- KAT_OMNI_OUTPUT — свежий owned каталог.
- Для candidate-tts: KAT_OMNI_RESULTS — полный --all-cases Omni report; coverage каждого fixture проверяется.

Тест не меняет defaults, history, ModelStore и не записывает звук. TTS выполняется после целиком готового перевода: это намеренно ограниченное closed-file comparison. Штатный потоковый TTS Kat, first playable phrase, endpointing, live mic, слышимый speaker и возврат из фона остаются отдельными проверками. Нет заявления, что этот новый source уже прошёл приложение или физический iPhone.

## 6. Последовательность после реального допуска

Все команды ниже — будущий рецепт. В этой подготовке не исполнялись. Перед каждой тяжёлой фазой root проверяет Commander host_id и освобождённое M1 compute-окно по COORDINATION.md.

~~~sh
OMNI="$PWD/.build/e10-omni-prep"
PYHOME_OMNI="$PWD/Dependencies/build/macos15/StandalonePython/python"

python3 -B scripts/research/mac-index-runtime/omni_environment.py \
  --plan "$OMNI/environment-plan.json" --out "$OMNI/env-native-mps" \
  --admission "$OMNI/admission.decided.json" --execute

env PYTHONHOME="$PYHOME_OMNI" PYTHONNOUSERSITE=1 PYTHONDONTWRITEBYTECODE=1 PYTHONPATH="" \
  "$PYHOME_OMNI/bin/python3.11" -S scripts/research/mac-index-runtime/omni_audio_smoke.py \
  --environment "$OMNI/env-native-mps/environment-install.json" \
  --admission "$OMNI/admission.decided.json" --out "$OMNI/ops-mps-v1" --ops-only --execute
~~~

Только после license decision и успешного ops receipt:

~~~sh
python3 -B scripts/research/mac-index-runtime/omni_download.py \
  --manifest "$OMNI/audio-download-manifest.json" --out "$OMNI/weights-official2b-audio" \
  --admission "$OMNI/admission.decided.json" --compatibility "$OMNI/ops-mps-v1/report.json" --execute

python3 -B scripts/research/mac-index-runtime/omni_fixtures.py \
  --out "$OMNI/fresh-audio-v1" --synthesize

env PYTHONHOME="$PYHOME_OMNI" PYTHONNOUSERSITE=1 PYTHONDONTWRITEBYTECODE=1 PYTHONPATH="" \
  "$PYHOME_OMNI/bin/python3.11" -S scripts/research/mac-index-runtime/omni_audio_smoke.py \
  --environment "$OMNI/env-native-mps/environment-install.json" \
  --admission "$OMNI/admission.decided.json" --out "$OMNI/audio-smoke-v1" \
  --model "$OMNI/weights-official2b-audio" --fixtures "$OMNI/fresh-audio-v1/fixtures.json" --repeats 2 --execute
~~~

При прошедшем minimal smoke — отдельный output audio-screen-v1 и --all-cases; затем build/run baseline source в изолированном host. Не перезаписывать smoke artifact.

Для сравнения полного времени нужны свежие контрольные Bn серии вокруг Omni и отдельные TTS результаты, одинаковые WAV и целевые голоса. До старта закрепить расписание Bn→Omni→Bn с AB/BA перестановкой на следующем проходе, одинаковые cold/warm категории и измерить system/thermal/process footprint. Начальный screen не претендует на финальный p95; по плану финалисту нужны около100 завершённых запросов на вариант и отдельная сессия подтверждения. При control drift >5% точный speedup не объявлять. Порог ускорения около10–15% для значимой смены backend; скорость/память не компенсируют существенное ухудшение качества или first voice phrase.

Для первой функциональной проверки точный сравнительный график ещё не запускается: только совместимость и отсутствие очевидных провалов допускают расход на парное измерение. Нельзя считать новый runtime/model единым доказательством улучшения самой языковой модели, когда меняются и архитектура, и backend.

## 7. Что выполнено и что нет

Выполнены: pinned official metadata/source, cross-mirror hashes, license evidence matrix, 58-package isolated recipe с82 constraint checks, source audit MPS, prepared fixture texts, baseline source/expected cache pins, четыре Python helpers, AST/help/dry-run/closed-gate проверки. preparation-checks.json — 19/19 PASS, включая финальный AST четырёх helpers, CPython constraints существующих пакетов и наличие standalone pip. Swift проверен только по исходным API; компиляции не было.

Не выполнены: pip/wheel install, Omni weights/tokenizer download, Torch/Transformers imports в новом окружении, GPU primitives, inference, synthesis/playback/microphone, Swift compilation, XCTest, ModelStore mutation, iPhone/Xcode scans, подпись, публикация или push. Root определяет applicable E10 outcome после license/environment решения; кандидата нельзя отклонять только из-за image CUDA autocast.
