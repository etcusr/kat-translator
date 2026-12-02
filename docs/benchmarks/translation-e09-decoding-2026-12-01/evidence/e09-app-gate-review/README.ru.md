# E09: независимая проверка app gate

Статус: **SOURCE_REVIEW_SUPPORTED_FOR_GATED_APP_PREPARATION**. В просмотренных новых Swift/shim/launch/append источниках блокеров не осталось. Фактическая компиляция и четыре app-теста ещё обязательны; этот review не является PASS приложения.

Default worker запускается отдельно от observation shim. Оба пути связываются с одним точным bundled worker SHA. Shim передаёт generate исходные аргументы и возвращает исходный tensor; наблюдаемый проход не используется для оценки скорости. Проверяются шесть scalar-профилей, включая RU↔EN beam3 и неизменённые UK/BE beam5, и отдельный ready batch8 beam5. Ожидаемые ready-ответы происходят из E05, не из scalar3.

Отмена проверяется на уровне запроса с точным последующим ответом и тем же worker PID. Таймер не доказывает конкретную фазу декодирования. Тесты закрывают свои backend/image sessions; trace-файлы сохраняются внутри нового собственного host. UserDefaults, история, пользовательские модели, signing и project settings новым кодом не изменяются.

Guarded append сохраняет старый registered source целиком, требует его точный SHA и пишет before/after snapshots. Существующий E05 builder связывает выбранные методы, source overlay и sealed resources со свежим host. Oracle provenance проверен отдельным независимым reviewer; его receipt закреплён в JSON.

Никаких моделей, runtime imports, Swift frontend, сборок или больших hashes в этой проверке не выполнялось. Полные pins, границы проверки и ограничения находятся в `source-review-final-r3.json`.
