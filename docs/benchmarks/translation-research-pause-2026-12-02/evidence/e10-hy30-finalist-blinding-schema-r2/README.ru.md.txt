# Исправление схемы слепого пакета working80

Первый frozen masker завершился с `Frozen meaning criteria missing` до чтения phase result rows и создания public-каталога. Analyzer уже успешно завершён; его stdout и analysis.json не открывались и повторять его не требуется.

Authoritative working80 и frozen original `e10-hy30-finalist-corpus-v1/working.json` побайтно равны: 38 895 bytes, SHA `d79d568a7625900e0071c297d46c900fb2a78f6beab567b10a21d5b63ccdcfe8`. В них essential_meaning отсутствует у76 из80, reference отсутствует у75, kind — у8. Один существующий reference имеет null. План не требовал обязательных gold/reference для всех случаев.

Root разрешил исправить только ошибочную дополнительную предпосылку masker. Корпус и научные критерии не изменяются; новые gold не создаются. При оценке используется полный неизменённый source. Optional kind/essential_meaning/reference передаются только при их исходном наличии и с точным значением. `criteria_presence` явно сохраняет наличие, `criteria_available` обозначает существующий непустой meaning/reference. Null и отсутствие не становятся пустым gold. Присутствующие поля с пустым/неожиданным типом отвергаются; id/source/target/text/cohort обязательны.

Новый helper расположен только в этом versioned каталоге. Он использует прежние input pins и тот же working80 phase key. Все completion/input SHA/receipt/count/order/full output/identity gates неизменны. Старый helper, plan, исходники модели/runtime, first-failure receipt и успешный analyzer output остаются на месте.

`source-checks.json`: все80 фактических cases сохраняют exact presence/value;17 malformed variants отвергнуты. Проверка выполняет лишь две AST-изолированные pure функции на исходном working80, без adapter imports/build, модельных outputs, private mapping/timing и final100/new20.

Root получает `schema-correction.patch` и новый manifest SHA до повторной extraction. Повторять только blinding в новом operation-каталоге; анализ не повторять. По одобрению root повтор создаёт новый public каталог e10-hy30-finalist-working80-blind-r2 и execution-r2. Первая попытка и отсутствующий у неё public-каталог остаются историческим фактом.