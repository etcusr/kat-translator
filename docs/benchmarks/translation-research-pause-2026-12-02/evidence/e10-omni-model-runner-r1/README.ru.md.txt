# Omni: отдельные functional minimal8 и functional32

Статус: **подготовлены только исходники**. Runner, child, immutable smoke, модели и WAV в этой подготовке не запускались. Проверены AST/компиляция исходного Python в памяти и конкретные source assertions; это не runtime-проверка. Единственный результат MPS, используемый как предпосылка, — уже завершённый root ops-only: 3 строки, child PID 39697, exit 0, неизменные входы.

## Исполняемый контракт

[run_model.py](run_model.py) переиспользует неизменный внешний ops guard SHA 0fa4568a… для проверок установленной среды и завершения только собственного процесса. [child_origins.py](child_origins.py) запускает **неизменный** omni_audio_smoke.py SHA 5ba6278e… через runpy.run_path с run_name="__main__"; передаёт точный argv и в finally сохраняет фактические файловые origins модулей. Он не меняет модель, runtime или генерацию.

| Фаза | WAV | Задачи на каждый WAV | Повторы | Всего audio_generate | ASR / translation | Deadline дочернего процесса |
|---|---:|---|---:|---:|---:|---:|
| minimal8 | 2 | ASR + перевод | 2 | 8 | 4 / 4 | 900 с |
| functional32 | 8 | ASR + перевод | 2 | 32 | 16 / 16 | 2700 с |

Minimal8 использует ровно omni-fresh-en-01 и omni-fresh-zh-01; functional32 — все исходные ID omni-fresh-en-01…04, затем omni-fresh-zh-01…04. Порядок: repeat 0/1 → выбранные fixtures → ASR/translation. Две записи одного вызова не заменяют два повтора. Восемь WAV содержат четыре тематические пары EN/ZH; 32 вызова не означают 32 независимых исходных аудио.

## Предпосылки и проверки входов

- Новые root admissions используют прежнюю схему kat.omni.admission.v1, сохраняют лицензирование isolated_local_research_no_redistribution и точные evidence/revision. Разрешены только compatibility smoke и inference; environment setup, download, product integration и redistribution — false. created должен быть свежим (не старше часа), compute_reserved=true; старый ops/download admission не подходит.
- Установленная среда, read-only links, small source pins/METADATA/RECORD, executable metadata и импортируемый frozen guard проверяются до и после. Сам immutable helper проверяет SHA standalone Python перед ML import.
- Exact ops outer run.json SHA 0fba689d… связан с inner report SHA 22092400…, успешным exit и тремя точными операциями; общий чужой pass не принимается.
- Фиксированный manifest SHA eb87c548…: ровно 37 файлов / 6 116 516 678 байт; два файла весов / 6 093 503 148 байт. download-input.json должен совпасть с ним, download-receipt.json — содержать все 37 завершённых путей в заданном порядке и SHA именно ops report и отдельного weight admission. Фактический корень — .build/e10-omni-prep/weights-official2b-audio; никаких symlinks, дополнительных файлов или незавершённых partial.
- Все небольшие model/source/tokenizer файлы проверяются SHA до/после. Для двух больших весов wrapper сохраняет stat до/после, а **полное хеширование выполняет существующий loader с verify_files=True внутри bounded child перед загрузкой**. Его pinned expected digests сверяются с exact download manifest. Дополнительного внешнего хеширования 6 GB нет. Из audio safetensors wrapper читает только ограниченный JSON header для ожидаемых типов 525 tower +4 connector tensors.
- Ожидается .build/e10-omni-prep/fresh-audio-v1/fixtures.json: synthesized=true, все 8 исходных ID/текстов/голосов/семантических checks/рецептов совпадают с frozen fresh-texts/prepared-corpus.json SHA 82f6f64d…. Каждый TXT и WAV проверяется SHA; WAV должен быть mono PCM16 16 kHz, непустой и не молчащий. Длительность/peak/window class проверяются по PCM и сохраняются; <=8s и >8s не смешиваются. Синтез, микрофон, динамик и установка голосов не выполняются wrapper.

## Точные CLI — выполняет root в отдельном M1 окне

Из корня <REPO> после завершения загрузки и синтеза. Root сначала создаёт отдельный admission на основе [admission.minimal8.template.json](admission.minimal8.template.json), заменяет явно незаполненные pins/даты/reservation/reason и сохраняет всю исходную область допуска.

~~~sh
/usr/bin/python3 -S -B .build/translation-continuation-2026-12-01/e10-omni-model-runner-r1/run_model.py \
  --phase minimal8 \
  --admission .build/translation-continuation-2026-12-01/e10-omni-minimal8-admission-r1.json \
  --out .build/translation-continuation-2026-12-01/e10-omni-minimal8-r1 \
  --execute
~~~

Дочерний процесс использует существующий standalone Dependencies/build/macos15/StandalonePython/python/bin/python3.11 -S -B, точный allowlist окружения, пустой PYTHONPATH, отключённый MPS fallback и offline HF/Transformers. Env родительской сессии не наследуется. Сохраняются argv/env/PID/deadline/exit, полные stdout/stderr и отчёты. При timeout завершается только принадлежащая runner группа; grace TERM/KILL до 10 секунд. Это прекращение процесса, **не проверка cancellation API продукта**.

## Приёмка технического результата

Нужны exit 0, полный report и точные 8/32 уникальных tuple (fixture_id, task, repeat) в заданном порядке, неизменные source/WAV/prompt pins, непустой полный текст, все generated token IDs и terminal EOS [248044,248046]. stop="other" или "limit", неполный/пустой corpus либо дубликат tuple не дают pass. EOS на последнем разрешённом токене допускается, если это фактический terminal EOS; остальные ограничения остаются max_new_tokens=256, do_sample=false, temperature=null.

Проверяются фактические MPS/BF16 language, сохранённый checkpoint dtype audio и наблюдённого выхода connector, embedding shape, encoder/generation stages, варианты attention, версия всех 58 зависимостей и фактические импортированные index_omni/Torch/Transformers origins. Python synthetic namespaces без реального файла записываются отдельно и не объявляются файловыми origins. Для каждой пары повторов сохраняется text/token equality; нестабильность не скрывается выбором удачного повтора.

**Технический pass не утверждает качество.** Отдельно прочитать все ASR и translation ответы, правильность языка, числа/отрицания, пропуски/добавления и расхождения повторов. Прочитанный source transcript служит основанием для ASR и перевода; ошибка распознавания не должна автоматически приписываться только переводчику.

## Условие functional32

Root сохраняет отдельное решение по [minimal-review.template.json](minimal-review.template.json). Требуются pins точного actual8 outer/inner результата, покрытие всех 8 tuple, чтение обеих задач и отсутствие неразрешённых грубых дефектов. Шаблон сам не допускает продолжение.

Затем создаётся новый admission [admission.functional32.template.json](admission.functional32.template.json). Wrapper повторно проверяет actual8 технические evidence, origins и exact current input identity; автоматического перехода нет.

~~~sh
/usr/bin/python3 -S -B .build/translation-continuation-2026-12-01/e10-omni-model-runner-r1/run_model.py \
  --phase functional32 \
  --admission .build/translation-continuation-2026-12-01/e10-omni-functional32-admission-r1.json \
  --out .build/translation-continuation-2026-12-01/e10-omni-functional32-r1 \
  --execute
~~~

Старые каталоги никогда не перезаписываются. Любая реальная ошибка сохраняется с failed receipt и полными частичными ответами; последующая правка требует отдельной версии и нового output.

## Границы доказательства

- Два/восемь синтетических WAV — функциональная проверка локальных файлов; не человеческая речь, микрофон, ASR endpointing, первый воспроизводимый звук, streaming или TTS.
- Report наблюдает первый параметр audio tower и encoded connector output. Он не доказывает размещение каждого параметра или полного состояния.
- Время включает функциональные наблюдения и loader verify/load. Нет парных скоростных контролей и оснований объявлять ускорение.
- MPS allocations после вызова и lifetime maxRSS относятся к отдельному model process, не ко всему приложению и не к совмещённой Voice-памяти.
- Не проверены product cancellation/recovery, фон/возврат, физический iPhone, Store/compatible profiles, публикация или право распространения. Product/runtime/каталог/подпись не меняются.
