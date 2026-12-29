# Указатель документации

[English](README.md) | **Русский**

- [Windows Direct Preview 0.1.4 (51)](publication/windows-preview-0.1.4-2026-12-29.ru.md) · Основной язык, украинский и перевод снимков · 29 декабря 2026
- [Основной язык и перевод подписей на изображении](benchmarks/primary-language-2026-12-29/README.ru.md) · 29.12.2026
- [Mac Direct 1.6.6 (141)](publication/macos-direct-1.6.6-2026-12-29.ru.md) · [Mac App Store 1.6.6 (141)](publication/macos-1.6.6-2026-12-29.ru.md) · 29.12.2026
- [iOS 1.6.6 (155) · Быстрая настройка, диктовка и проверка обновления](publication/ios-1.6.6-2026-12-29.ru.md) · 29 декабря 2026
- [Адаптивный выбор моделей Auto — единое решение для платформ](AUTO_MODEL_SELECTION.ru.md) · 25 декабря 2026
- [Android 0.8.3 (43)](publication/android-0.8.3-2026-12-29.ru.md) · Клавиатура переводит фразы во время диктовки. Готовым переводом можно заменить выделение в редакторе. В коротком окне кнопки быстрой настройки прокручиваются вместе с формой.
- [Apple 1.6.0 / Android 0.7.0](publication/kat-1.6.0-2026-12-23.ru.md) · 23.12.2026

- Озвучка своим голосом на M1 Max ([local evidence summary](publication/kat-1.6.0-2026-12-23.ru.md)) · OmniVoice, Chatterbox, Supertonic 3 и Piper · 21 декабря 2026
- [Новые сборки Kat 1.5.0 для App Review](publication/kat-apple-1.5.0-90-97-2026-12-20.ru.md) · iOS 90, Mac 97 · 20 декабря 2026
- [Android 0.6.1 (29) · Тайские голоса на iPhone и Pixel](benchmarks/thai-voices-2026-12-20/integration.ru.md) · Wayu, MakHam · 20.12.2026
- [Публикация Android 0.6.0 (28) и отправка Apple 1.5.0 на проверку](publication/kat-1.5.0-2026-12-20.ru.md) · iOS и iPadOS 87, Mac 96 · 20 декабря 2026
- [Перевод выделения на Mac](macos/README.ru.md) · ⌥1 в прямой сборке 92 и проверка в Brave · 17 декабря 2026
- [Отправка Kat 1.4.0 на проверку Apple](publication/kat-apple-1.4.0-2026-12-15.ru.md) · iOS и iPadOS 84, Mac 90

- Android 0.5.1 (25) · [Русский ↔ вьетнамский на Pixel 9 Pro](benchmarks/android-vox-after-2026-12-16/README.ru.md) · VoxNexus, TinyASR, GigaAM, Whisper
- Русский ↔ вьетнамский на Pixel 9 Pro ([local evidence summary](publication/kat-1.6.0-2026-12-23.ru.md)) · 25 ситуаций в поездке и 50 синтетических записей · 16 декабря 2026
- [Android 0.5.0 и кандидаты Apple 1.4.0](publication/kat-2026-12-16.ru.md) · 16 декабря 2026
- Android 0.8.3 (43) · [Релиз и контрольная сумма](https://github.com/etcusr/kat-translator/releases/tag/android-v0.8.3) · [Снимки экрана](https://etcusr.github.io/kat-translator/screenshots/?language=ru&platform=android)

[Незавершённые проверки и дальнейшие шаги](open-experiments-2026-12-16.ru.md) · 16.12.2026

- [Условное качество Index, 7 декабря](benchmarks/index-quality-integration-2026-12-07/README.md) — интеграция исходников и проверки бэкендов.

- [Локальная подготовка Apple 1.1.0](publication/2026-10-22/README.ru.md) — тексты, галерея, артефакты и остаток.

- [Отложенный Android](android/DEFERRED_PARITY.ru.md) — срез различий и условия возврата.

Живая документация ведётся на двух языках: `NAME.md` — английская версия по умолчанию, `NAME.ru.md` — русская. Обе версии содержат одинаковые факты и обновляются вместе ([правило](GIT_WORKFLOW.ru.md#языки-документации)). Датированные отчёты, замеры и исследования — доказательства конкретного прогона; они остаются на исходном языке и не являются текущей спецификацией.

## С чего начать

| Документ | Назначение |
|---|---|
| [README](../README.ru.md) | Обзор проекта, выпуски, быстрые ссылки |
| [CURRENT_STATE](CURRENT_STATE.ru.md) | Текущие выпуски, подтверждённые результаты, ограничения и эксперименты |
| [Задачи на будущее](BACKLOG.ru.md) | Отложенные задачи продукта и условия проверки |
| [План испытаний перевода](research/TRANSLATION_TEST_PLAN.ru.md) | Последовательные тесты моделей/runtime, контрольные серии, критерии принятия и статус |
| [Контрольная точка перевода](research/TRANSLATION_CHECKPOINT.ru.md) | Актуальная точка продолжения, принятый baseline, доказательства и оставшийся маршрут до E11 |
| План продолжения перевода ([local evidence summary](publication/kat-1.6.0-2026-12-23.ru.md)) | Завершённые решения E10 и актуальный маршрут E11, точные входы и фактические блокеры |
| План интеграции оптимизаций Index ([local evidence summary](publication/kat-1.6.0-2026-12-23.ru.md)) | Запланированные условный instTrans и нормализация времени; дальнейшие исследования компактных Index 2B/9B |
| [Итог E10](benchmarks/translation-e10-conditional-2026-12-02/README.ru.md) | Hy30 final100, NativeLong, Omni sidecar: полные решения и ограничения |
| Промпт продолжения перевода ([local evidence summary](publication/kat-1.6.0-2026-12-23.ru.md)) | Готовая инструкция для новой сессии после остановки по указанию пользователя |
| [ARCHITECTURE](ARCHITECTURE.ru.md) | Карта кода, общие и платформенные слои, команды сборки |
| [Очередь публикации](publication/OPEN_QUESTIONS.ru.md) | Что осталось до публикации в App Store / Google Play |
| [Описание проекта](../PROJECT_DESCRIPTION.ru.md) | Описание продукта и идентификаторы |

[Проверки iPhone Simulator](../scripts/simulator/README.ru.md) — повторяемые проверки настроек и переходов без физического телефона.

## Платформы

| Документ | Назначение |
|---|---|
| [Mac](macos/README.ru.md) | Перевод выделения по ⌥1, первый доступ, различия прямой сборки и Mac App Store, сборка и тестирование |
| [Приложение Android](../apps/android/README.ru.md) · [Установка и сборка Android](android/INSTALL.ru.md) · [Архитектура Android](android/README.ru.md) | Выпуск Android, сборка и история переноса |
| [Карта каталогов](android/PLATFORM_LAYOUT.ru.md) | Структура каталогов для всех платформ |
| [Хранилище пакетов Android](android/PACKAGE-STORAGE.ru.md) · [Медиа-runtime Android](android/MEDIA.ru.md) | Технические справки |
| [OPUS Big](IMPLEMENTATION-opus-big.ru.md) | Движок OPUS и пакеты направлений |
| [Общее хранилище моделей](../model-store/README.ru.md) | Локальный кэш весов для разработки |

## Правила и лицензии

| Документ | Назначение |
|---|---|
| [Лицензия](LICENSING.ru.md) | GPL-3.0-or-later для кода Kat; условия сторонних компонентов; комплект исходников |
| [Состав репозитория](REPOSITORY_PRIVACY.ru.md) | Что можно и нельзя коммитить |
| [Работа с Git](GIT_WORKFLOW.ru.md) | Коммиты, выпуски, публичная история, языки документации |
| [Участие в разработке](../CONTRIBUTING.ru.md) | Как предлагать изменения и сообщать об ошибках |
| [Бренд](branding/README.ru.md) · [Анимации обработки](branding/loading-animations/README.ru.md) | Значок, тема, анимации |

## Датированные доказательства (на исходном языке)

- [Проверка Hy-MT3 1.8B / Index 2B, 2 декабря](benchmarks/translation-e02-hymt3-2026-12-02/README.md) — семь блоков M1 Max, полные ответы и два слепых разбора; greedy-профиль не продвинут, численная оценка скорости неопределённа из-за дрейфа контроля.

- [Интеграция MLX в Apple-сборки, 2 декабря](benchmarks/apple-mlx-integration-2026-12-02/README.md) — modern 0.32.5, независимый compatible 0.32.2, шесть Mac hosted-проверок и iOS Simulator; без установки или обновления Store.

- [Модели перевода и оптимизации, 1 декабря](research/translation-models-2026-12-01.md) — Hy-MT3, неизменившиеся веса Index, CTranslate2 MPS, обновления MLX и план сравнения; исследование исходников, без новых замеров.
- [Контроль M1 Max и MLX 0.32.5, 1 декабря](benchmarks/translation-e00-e01-2026-12-01/README.md) — замеры E00/E01, слепая оценка качества и native bridge; исторический стендовый этап; последующая интеграция 2 декабря описана отдельно.
- `publication/*-2026-10-*.md` — отчёты о магазинных сборках, конфиденциальности, лицензиях и runtime-приёмке. Основные: [сборки Mac App Store](publication/macos-appstore-build-2026-10-14.md), [runtime-приёмка 50/69](publication/runtime-acceptance-2026-10-14.md), [конфиденциальность загрузок моделей](publication/model-download-privacy-2026-10-14.md), [локализации](publication/2026-10-14/LOCALIZATIONS.md).
- `licensing/2026-10-*/` — проверки лицензий, уведомления и комплект исходников зависимостей.
- `benchmarks/`, `android/benchmarks/` — замеры и прогоны на устройствах.
- `research/`, `android/ASR-OPTIONS.md`, `android/OCR-OPTIONS.md` — исследования и записи решений.
- `maintenance/` — очистки, переносы, подпись и аудит исходников. Последняя: [очистка проекта, 21 октября](maintenance/cleanup-2026-10-21.md).
- Исторические журналы реализации: [IMPLEMENTATION](IMPLEMENTATION.md) (RU), [кэш проверки при запуске](IMPLEMENTATION-startup-verification-cache.md) (RU), [загрузки языков](IMPLEMENTATION-language-downloads.md) (EN), [протокол испытаний на устройстве](../DEVICE_TESTING.md) (RU), [паритет функций Android](android/FEATURE_PARITY.md) (EN), [паритет интерфейса Android](android/IOS_INTERFACE_PARITY.md) (EN), `macos/2026-10-10-shortcuts.md`, `macos/diagnostics/`, `branding/round-*`, `history/`.
