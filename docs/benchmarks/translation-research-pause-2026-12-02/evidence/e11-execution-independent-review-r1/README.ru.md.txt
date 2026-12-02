# Узкий независимый review запуска E11

**Конкретных source blockers не найдено. Статус: подготовка совместима по исходникам; фактическое выполнение и приёмка ещё не доказаны.**

Проверены frozen supervisor `fd899163…`, checklist, pinned compare `42c14b60…`, применимость seal к уже собранным B0-r2/Bn-r3 и unapplied MacMLX adoption. M1 Max подтверждён перед чтением; итоговые [семь проверок](review.json) и [23 малых SHA, равенства метаданных и блоков](pin-checks.json) сохранены отдельно. Reviewed helpers не импортировались и не выполнялись; сборки, frontend, inference, runtime/model inventory hashing и сигналы процессам не выполнялись.

## Что подтверждено чтением

Supervisor сохраняет текущую сессию. При timeout/interrupt он сначала фиксирует дерево потомков ещё живого собственного `Popen`, затем проверяет `lstart` и executable каждого PID перед индивидуальным сигналом. Нет поиска по имени, `killpg` или завершения чужих daemon/GUI. Начальный снимок ограничен 10 секундами, следующая cleanup-попытка — 20 секундами. Если родитель уже завершился, дерево заново не приписывается ему. Процессы вне ancestry остаются нетронутыми; после любого отказа root отдельно подтверждает простой. Это не доказательство завершения всех GUI-процессов.

Functional запуск допускает ровно один runtime target и точный test identifier. Его `xcodebuild test-without-building`, host, input SHA, output и warm count сверяются с sealed launch. Успех требует ровно `[total, passed, failed, skipped] = [1,1,0,0]`, ожидаемый raw report, положительный AppPID и DYLD-подтверждение embedded Opus. Fullchain при warm1 должен сохранить 18 строк, включая 6 warm; interactions дополнительно опирается на конкретные assertions выбранного XCTest.

Frozen compare создаёт `A B B A A B A`; три пары и последний контроль отделены. Он проверяет каждый actual результат, полные строки и новый AppPID. Wrapper требует семь завершённых PASS/exit0 блоков. Warm6 даёт 48 строк на блок и **108 paired warm mixture на вариант, по 36 каждого профиля**. Поэтому общий объём не доказывает per-profile p95 на ста наблюдениях. Wrapper рассчитан на schedule этого закреплённого generator; он не является отдельным валидатором произвольных вручную изменённых schedules.

## Применимость к существующим hosts

Текущие preparation/build/stage/xctestrun SHA B0-r2 и Bn-r3 совпали с зафиксированными observations. Оба build receipts имеют exit0 и `build_passed_not_executed`; исходный xctestrun называется `KatTranslatorMac_macosx27.2-arm64.xctestrun`. Сверены одинаковые четыре configuration pins, command environment, восемь Index model metadata records и 395 staged-file records; model bytes заново не читались.

Для B0/Bn применим current original helper `227424f3…`. B0 не содержит `owned_runtime`; у Bn имеется конкретный APFS-clone/lock/validator receipt. `seal()` корректно различает эти схемы. Архивную копию старого helper из вложенного каталога запускать не следует из-за другого `REPO=parents[3]`. Для selected нужен reviewed versioned adapter `dea15b5b…`, future committed-HEAD host и свой seal; его output schema совместима с supervisor.

Seal остаётся фактическим будущим gate. Он пишет resource receipt до части поздних проверок. Checklist правильно требует сохранить частичную неудачную попытку; один новый output name не даёт основания удалить evidence и повторить seal.

## Adoption и границы

Live source по-прежнему `a0d2d894…`; proposed `510b193c…` не применён. Первые 31 137 байт сохранены; удаляемый separator расположен после них. Полные common/candidate blocks равны ранее reviewed `39ac89bb…` и `f426687e…`. Перед применением нужны actual selected build/functional PASS без пропусков, равенство whole-file SHA фактическому selected host и неизменный live-before SHA.

Command deadline ограничивает дочернюю команду, а не все filesystem pre/postflight операции; чтение xcresult имеет отдельный предел 60 секунд. Результат этого review не означает успешный runtime запуск, перевод без ошибок, audible playback, live microphone, реальную OS pressure delivery, macOS compatibility, физический iPhone или production update/release. Immutable B0 inventory 6587 нельзя подменять compatibility inventory 6561. Exact speed и качество оцениваются только по будущей полной серии.

Точные будущие команды уже находятся в [неизменённом CHECKLIST](../e11-execution-review-r1/CHECKLIST.ru.md); дополнительных запусков или необязательных проверок этот review не требует.
