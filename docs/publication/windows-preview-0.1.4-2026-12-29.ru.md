# Windows Direct Preview 0.1.4 (51)

[English](windows-preview-0.1.4-2026-12-29.md) · **Русский**

[GitHub Release](https://github.com/etcusr/kat-translator/releases/tag/windows-preview-v0.1.4-51) · [bc6e04fa](https://github.com/etcusr/kat-translator/commit/bc6e04fa43c3c51611117951dad9f8e6a5acdb02)

Установщики для Windows 19041 и новее включают .NET Desktop. Модели загружаются отдельно. Установщики не имеют подписи издателя Windows. Сверьте SHA-256 с SHA256SUMS на странице выпуска и оставьте защиту Windows включённой.

Во время проверки исходников на Windows 11 ARM64 локальный Index 9B перевёл текст с украинского на русский и обратно. На ARM64 и x64 проверили автоопределение украинского, распознавание украинского текста на тестовом изображении и выбор языков. Для онлайн-режима проверяли подготовку запроса без обращения к сервису.

В Windows 11 на Arm проверили установку обеих редакций поверх 0.1.3 (50). Версия x64 работала под эмуляцией. На каждой архитектуре сверили по 453 файла до и после обновления. В отдельном тестовом профиле сохранились основной язык и цели перевода, параметры приложения и истории, записи истории, тестовый файл модели и файл VoxNexus. Контрольные суммы этих шести файлов совпали.

В отдельном редакторе WPF выделили часть строки и нажали Alt+1. Окно Kat получило ровно этот фрагмент и показало локальный перевод на русский. Без выделения редактор открылся пустым. Эта проверка не охватывает Telegram и другие приложения, у которых предоставление выделения зависит от реализации UI Automation.

Обе подписи каталогов проверены прежним публичным ключом в Windows и через OpenSSL. Клиент принимает обновление для 50 и исключает повторное предложение той же версии 51. Проверка проводилась с локальными файлами. Физический ПК x64 не использовался.

| Архитектура | Байт | SHA-256 установщика | Каталог обновлений |
| --- | ---: | --- | --- |
| [ARM64](https://github.com/etcusr/kat-translator/releases/download/windows-preview-v0.1.4-51/kat-translator-0.1.4-51-arm64-setup.exe) | 74994903 | `faa332998dcd896959d7894afaafcf6335f92465190277347f4550b22de56eed` | [windows-preview-arm64.json](https://etcusr.github.io/kat-translator/updates/windows-preview-arm64.json) |
| [x64](https://github.com/etcusr/kat-translator/releases/download/windows-preview-v0.1.4-51/kat-translator-0.1.4-51-x64-setup.exe) | 79218914 | `23ec0de9599bda26ba5fcb6edc88d5fea25a0434c7c89ce7dd70dac4cce6403a` | [windows-preview-x64.json](https://etcusr.github.io/kat-translator/updates/windows-preview-x64.json) |
