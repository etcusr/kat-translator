# Установка Kat на Android

[English](INSTALL.md) | **Русский**

[Скачать Kat 0.7.1 (31)](https://github.com/etcusr/kat-translator/releases/download/android-v0.7.1/kat-translator-0.7.1-arm64.apk) · [Контрольная сумма и описание](https://github.com/etcusr/kat-translator/releases/tag/android-v0.7.1)

Установите APK поверх официальной версии 0.7.0. Модели, голоса и история останутся на устройстве. В режиме «Авто» Kat выбирает встроенную VoxNexus для поддерживаемых пар. Для остальных доступных офлайн-направлений требуется Index 9B. При переходе с 0.5.1 Kat удалит устаревшие пакеты OPUS и заменит выбор OPUS на «Авто».

Wayu остаётся основным тайским голосом. Kat старается произносить названия вроде Suski слитно. Коды по-прежнему читаются по буквам. Женский голос MakHam можно скачать отдельно (82,72 МБ). На Android откройте «Настройки → Голоса и образцы → Тайский». [Тайские голоса на iPhone и Pixel](../benchmarks/thai-voices-2026-12-20/integration.ru.md).

Нужны Android 12 или новее и 64-разрядный процессор ARM. Размер APK около 548 МБ. Для загружаемых языков и голосов понадобится дополнительное место.

1. Откройте скачанный APK. Если Android спросит разрешение на установку, дайте его приложению, из которого открыли файл. После установки его можно отозвать.
2. Если установлена тестовая версия с другой подписью, Android может отклонить обновление. Сохраните важные переводы перед сменой сборки. Удаление приложения может стереть историю и загруженные модели.
3. Выберите языки. Kat проверит возможности телефона и покажет, что нужно загрузить. Для поддерживаемых пар VoxNexus уже внутри. Ручной выбор сохраняется в «Настройки → Модели».
4. Переведите текст в режиме «Офлайн». Для голоса скачайте предложенные пакеты распознавания и озвучки. Включите «Перевод в обе стороны» для диалога. С Whisper язык определяется автоматически, с TinyASR у каждого собеседника своя кнопка.
5. Для сетевого перевода выберите «Авто» или «Онлайн», войдите в ChatGPT и разрешите передачу данных. Разрешение запоминается. Его можно отозвать без выхода из аккаунта.

В «Авто» для текста и изображений доступен локальный резерв. При сетевом переводе передаётся текст или всё выбранное изображение. Для микрофона в «Онлайн» требуется отдельное согласие на отправку готовой расшифровки. Звук и импортированные аудиофайлы остаются на устройстве.

[Условия модели и сборка](../../apps/android/README.ru.md) · [Конфиденциальность](https://etcusr.github.io/kat-translator/privacy/#ru)

SHA-256

`41598d8be086ee4c9ad3738209eab502f15b806519fcdf0cedad76c2d00e1ff9`

## Воспроизведение на Apple Silicon

```bash
python3 scripts/android/setup-tools.py
python3 scripts/android/setup-vulkan-tools.py
rustup target add --toolchain stable aarch64-linux-android
bash scripts/android/setup-media.sh
bash scripts/android/setup-opus.sh
bash scripts/android/setup-omnivoice.sh
python3 scripts/android/setup-wayu.py
scripts/android/build.sh
source scripts/android/env.sh
export ANDROID_SERIAL=<serial-from-adb-devices>
scripts/android/test-parity.sh ui
scripts/android/test-parity.sh opus
```

Инструменты хранятся локально в `.build/android-tools`. Версии закреплены
в `Dependencies/android-runtime.lock.json`; shaderc/headers проверяются по
SHA-256 в setup-скрипте, Maven — в `gradle/verification-metadata.xml`.
Vulkan собирается NDK с локальным современным host shader compiler.
Патч применяется к копии исходника в build-каталоге; общий vendor не меняется.

Device-тесты требуют авторизованный телефон и реальную модель; отсутствие
модели считается ошибкой. Они проверяют токенизатор/Unicode, направления,
повторные GPU-запросы, лимиты, отмену с новым запросом, перезагрузку движка,
экраны, поворот и сохранение истории. Не запускай одновременно с ручным
переводом: instrumentation управляет процессом Kat.

Профилировка: `bash scripts/android/profile-index.sh <новая-метка> -e profile gpu`.
Для обычного замера времени убери `profile gpu`: GPU timestamps добавляют
синхронизацию и искажают задержку. `-e corpus true` включает пять разных
текстов. Для отдельного текста: `-e corpus true -e corpusOnly true -e corpusCase medium-en-ru`.
`-e stockPrefill true` возвращает обработку входа0.2.1; `-e stockMmvq true` восстанавливает прежнее ядро для A/B-сравнения.

Это тестовая Debug-сборка. Публичный подписанный release ещё не подготовлен;
Debug signing key не является ключом будущего выпуска.
