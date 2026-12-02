# Независимое source-only ревью E11, freeze r2

**Результат: исходники готовы к последовательной сборке и запуску root; блокеров в проверенном freeze r2 не найдено. Это не PASS выполнения E11.** Проверен manifest `e11-combined-prep-r1/source-manifest-r2.json` (SHA `d62c9b53547d9e337e8fd133185160855146a232f067015c4141580f4d598212`), совпадение всех девяти source pins и Python AST. Первые 31 137 байт зарегистрированного XCTest совпадают с HEAD; common и candidate включены точно. Модели, runtime, сборка и системные события не запускались.

## Проверенные существенные условия

- ASR проходит через реальный RoutedASRBackend/Whisper turbo по закреплённому WAV. Эталонный текст служит метаданными, а не заменяет распознавание. MT и Sherpa TTS — реальные пути; capture-player записывает PCM.
- B0/Bn получают исторические исходники, соответствующий MLX и старый native runtime. Это новые реконструкции с одинаковой тестовой обвязкой, а не старые бинарные приложения. Проверен существующий в обоих historical commits initializer MLX с явными glossary=false/chunking=true; настройки пользователя не меняются.
- Selected directions использует capacity2; historical router остаётся с прежним single-context backend. После каждой voice-пары в selected diagnostics до/после отдельного memory sample требуют live/prepared2, normal pressure, listener и неизменные prepare/free. Это подтверждает удержание подготовленных объектов, а не объём физически резидентных страниц каждого веса.
- TASK_VM_INFO приложения и отдельный RSS Python worker снимаются периодически и на границах ASR/MT/TTS. Важно, что child PID становится известен после prepare: самые ранние startup allocations worker не покрыты. Значения не суммируются как уникальная RAM; sampled maximum не равен непрерывному пику.
- В seal входят standalone stdlib/os.py, WayuPython, app executable, ASR/TTS/native dylibs и worker. `index_mlx.py` — явный overlay из закреплённой версии исходника; immutable runtime inventory проверяется отдельно. Полные проверки тяжёлых входов отложены root.
- Раннее исключение при создании sentinel теперь попадает под defer восстановления defaults; sampler стартует после setup. Sentinel UUID допускает независимые повторы. Все данные/модели/результаты принадлежат новому research host; production root и параметры подписи не меняются.

## Сравнительный launcher

`e11_compare_app.py` закрепляет две отдельные схемы B0/C и Bn/C по семь новых app процессов: A,B,B,A,A,B,A; пары 1:2, 4:3, 5:6 и контроль дрейфа 1:7. Рецепт повторно использует sealed build/receipts, меняет только method/output/warm-pass параметры новых xctestrun и сохраняет первую неуспешную попытку. Требуются ровно один PASS, ноль skipped, новый PID и доказательство загрузки embedded Opus через фактический DYLD trace. Полные ASR/MT ответы и различия остаются в raw audit; автоматического принятия продукта нет.

При `warm_passes=6` — 108 измеренных тёплых завершений на вариант в смеси трёх профилей, но 36 на отдельный профиль. Поэтому p95 отдельного профиля остаётся предварительным. Повторы четырёх синтетических audio fixtures не увеличивают число независимых примеров качества. First-after-prepare и after-explicit-unload сохраняются отдельно от warm timing.

## Границы приёмки

PCM callback/scheduling не доказывает слышимый звук, микрофон или endpointing. Injected memoryWarning не доказывает OS delivery и реальную нехватку RAM. Research sentinel не заменяет production update, физический iPhone, установку release или публикацию. Любые изменённые ASR/MT ответы требуют отдельной семантической проверки; дрейф и разброс ограничивают точные заявления скорости. Сборка, фактические runtime результаты и доступность OS/device acceptance остаются незавершёнными до root-run.
