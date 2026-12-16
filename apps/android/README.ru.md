# Kat translator для Android

[English](README.md) | **Русский**

[Скачать 0.5.0 (24) для Android 12+ ARM64](https://github.com/etcusr/kat-translator/releases/tag/android-v0.5.0) · [Установка](../../docs/android/INSTALL.ru.md) · [Документация Android](../../docs/android/README.ru.md)

В приложении на Kotlin и Jetpack Compose три вкладки «Голос», «Текст» и «Камера». История и настройки находятся на верхней панели. В разделе «Настройки → Модели» можно выбрать языки и модель перевода, управлять загрузками. В подписанный APK входит VoxNexus MT 0.6B Q4_0. Пакеты распознавания речи и голоса загружаются отдельно.

## Сборка и проверка

Используйте версии Android SDK, NDK, JDK и библиотек из [сценариев сборки](../../scripts/android/). Заранее подготовьте библиотеки для медиа и OPUS. Для примера ниже нужны настроенная машина сборки, лицензионные файлы VoxNexus и локальная копия движка нужной версии.

```sh
source scripts/android/env.sh
python3 scripts/generate-model-catalog.py --check
python3 scripts/generate-android-ui-strings.py --check
python3 scripts/build-tinyasr.py --android
bash scripts/android/setup-vox.sh
cd apps/android
./gradlew -PkatVox=true testDebugUnitTest :app:lintRelease :app:assembleRelease :app:assembleDebugAndroidTest
```

Для сборки без VoxNexus пропустите её подготовку и уберите параметр Gradle. Готовый APK подпишите за пределами репозитория. Для обновлений нужна прежняя подпись. Проверьте подписанный файл командой `python3 scripts/validation/android_readiness.py --apk ПУТЬ`.

Состав загружаемых пакетов описан в [каталоге](../../assets/catalogs). Если сохранённая модель больше не поддерживается, Kat вернётся в «Авто». Отдельно проверяйте обновление, смену направления и работу без сети. [Оставшиеся проверки](../../docs/android/DEFERRED_PARITY.ru.md).

**Powered by VoxNexus.** «Настройки → О приложении → Условия использования модели» содержит лицензию, NOTICE, условия Gemma и лицензию движка. На использование и распространение модели распространяются ограничения раздела 3.2 [условий Gemma](https://gemma.ai/resources/terms/).
