# Как сняты демо Kat для сайта и GitHub

29 декабря 2026 г. · [English](readme-media-2026-12-29.md) · [README](../../README.ru.md) · [Медиа](../../site/assets/readme)

В каждом README есть 13 снимков интерфейса и девять коротких роликов без звука. Каждый снимок открывается в полном размере. В демонстрациях использованы тестовые фразы. По длительности сцен нельзя оценить скорость работы моделей.

| Сюжет | Русский | English | Формат |
|---|---|---|---|
| Mac Direct — выделение, область и диктовка | [18 с](https://etcusr.github.io/kat-translator/assets/readme/kat-mac-ru.mp4?v=2) | [18s](https://etcusr.github.io/kat-translator/assets/readme/kat-mac-en.mp4?v=2) | 1920 × 1080, 60 fps |
| Диктовка в чате на Mac | [11 с](https://etcusr.github.io/kat-translator/assets/readme/kat-mac-chat-ru.mp4) | [11s](https://etcusr.github.io/kat-translator/assets/readme/kat-mac-chat-en.mp4) | 1920 × 1080, 60 fps |
| Диктовка в чате на Android | [9 с](https://etcusr.github.io/kat-translator/assets/readme/kat-android-dictation-ru.mp4) | [9s](https://etcusr.github.io/kat-translator/assets/readme/kat-android-dictation-en.mp4) | 1080 × 1728, 60 fps |
| Билет, платформа и ответ в чате | [16 с](https://etcusr.github.io/kat-translator/assets/readme/kat-tour-ru.mp4) | [16 s](https://etcusr.github.io/kat-translator/assets/readme/kat-tour-en.mp4) | 1600 × 900, 30 fps |
| Перевод черновика в клавиатуре | [8 с](https://etcusr.github.io/kat-translator/assets/readme/kat-keyboard-ru.mp4) | [8 s](https://etcusr.github.io/kat-translator/assets/readme/kat-keyboard.mp4) | 1080 × 2400, 30 fps |
| Выделение в Windows | [8 с](https://etcusr.github.io/kat-translator/assets/demos/kat-windows-ru.mp4) | [8s](https://etcusr.github.io/kat-translator/assets/demos/kat-windows-en.mp4) | 1280 × 1080, 60 fps |
| Голос на iPhone | [8 с](https://etcusr.github.io/kat-translator/assets/demos/kat-iphone-ru.mp4) | [8s](https://etcusr.github.io/kat-translator/assets/demos/kat-iphone-en.mp4) | 960 × 1840, 30 fps |
| Голос на iPhone Duo | [8 с](https://etcusr.github.io/kat-translator/assets/demos/kat-iphone-duo-ru.mp4) | [8s](https://etcusr.github.io/kat-translator/assets/demos/kat-iphone-duo-en.mp4) | 1440 × 1080, 30 fps |
| Сообщение на iPad | [8 с](https://etcusr.github.io/kat-translator/assets/demos/kat-ipad-ru.mp4) | [8s](https://etcusr.github.io/kat-translator/assets/demos/kat-ipad-en.mp4) | 1200 × 1600, 30 fps |

## Как сделаны ролики

- **Windows.** В демонстрационной заметке выделяют вопрос о билете. После Alt+1 появляется снимок быстрого окна с готовым переводом. Выделение, нажатие клавиш и копирование показаны анимацией.
- **iPhone и iPhone Duo.** Касания микрофона и индикатор записи смоделированы. В конце видны расшифровка и перевод из галереи Kat. На iPhone Duo показан внутренний экран.
- **iPad.** Вставку сообщения о встрече и нажатие «Перевести» показывает анимация на основе снимка текстового режима.
- **Mac Direct.** В заметке курсор выделяет вопрос о билете. После ⌥1 появляется окно с переводом. Затем ⌥2 включает прицел, рамка охватывает вывеску библиотеки, а в Kat открываются оригинал и перевод. В последней сцене ⌥1 без выделения открывает ввод с микрофоном.
- **Чат на Mac.** В отдельном ролике собеседник спрашивает о прибытии поезда. В быстром окне видны диктовка и перевод. Кнопка копирования и ⌘V переносят ответ в черновик. Kat также копирует результат автоматически, если за время записи буфер обмена не изменился.
- **Чат на Android.** Кадры тестового чата и клавиатуры Kat 0.8.3 дополнены анимацией записи. После остановки можно выбрать строку оригинала или перевода. Касание перевода вставляет его в пустое поле сообщения. Кнопка «Заменить» относится к отдельному сценарию перевода набранного текста.
- **Исходные материалы для Mac.** Быстрое окно снято в тестовой копии Kat 1.6.6 (141). Обработчик выделения получил тестовый вопрос. Для диктовки через тестовый аудиовход воспроизвели синтезированную речь. Whisper распознал её, VoxNexus перевёл. Использован также прежний снимок перевода вывески из файла. Движения указателя, сочетания клавиш, нажатия, промежуточные слова и индикатор речи смоделированы. Рабочий стол и звук из помещения не записывались. Эти ролики не проверяют системные разрешения, сочетания клавиш или физический микрофон.

## Снимки интерфейса

- **Windows Direct 0.1.3 (50).** Основное и быстрое окна WPF сняты в Windows 11 ARM64 с отдельным профилем. Использованы [исходники сборки 50](https://github.com/etcusr/kat-translator/commit/152079c9b9505dc6c75921ece858333f198f0b1c) и нативные модули установленной версии. В каждом окне выполнен локальный перевод на английский и на русский.
- **Android 0.8.3 (43).** На копии AOSP API 36 ARM64 без сети сняты ввод, проверка и замена ответа штатной клавиатурой Kat в тестовом поле. Сообщения не отправлялись. Для камеры сняты оригинал и результат перевода одного изображения с номером платформы и временем. Использованы PP-OCR и VoxNexus.
- **Mac.** В основном окне видны оригинал вывески и перевод, в быстром окне — результат диктовки.
- **iPhone, iPhone Duo и iPad.** Снимки голосового и текстового режимов взяты из [галереи сайта](../../site/assets/tour), опубликованной 26 декабря. Номер сборки для этих кадров не установлен.

## Сайт и проверка

[Главная](https://etcusr.github.io/kat-translator/?language=ru#demo) и [галерея](https://etcusr.github.io/kat-translator/screenshots/index.html?language=ru&platform=windows) используют общий список [медиа](../../site/media.js). Выбранная платформа сохраняется при смене языка. Для iPhone, iPhone Duo и iPad ролики доступны на четырёх языках. Для Mac, Windows и Android при выборе испанского и турецкого открываются английские ролики с пометкой EN. Общий видеогид на 44 секунды доступен в [инструкции](https://etcusr.github.io/kat-translator/guide/ru.html).

В README видео и снимки свёрнуты отдельно. Проверено декодирование всех 24 MP4, включая локализованные варианты. На сайте плеер загружает ролик только после нажатия. Для проверки обеих версий README, вкладок, размеров снимков и воспроизведения запустите `python3 scripts/validation/check_site_media.py` с Playwright и Chromium.
