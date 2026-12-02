# E05: свежая изолированная Mac-приёмка

## Статус подготовки

Helper `scripts/research/mac-index-runtime/e05_prepare_app_host.py` завершён; SHA256 `9c328a243ca5e308d9b203cdb141f9f7cbbe85c7113041312c5566366b52c936`. AST и CLI/preflight проверки пройдены. Эта подготовка не запускала freeze/prepare/build/sign/test, не копировала веса и не взаимодействовала с устройствами. Root отдельно запускает следующие действия в согласованное свободное окно.

Текущая исходная Swift-фиксация — `../e05-swift-integration-r2/manifest.json`, SHA256 `c83e8460612ecc6b6e9e1492cea92c91871e2115de5e83c20e5e6338a8f610fe`. R2 исправляет только fixture OfflineCore test; production и Mac acceptance tests совпадают с r1. Root сообщил 128/129 первоначальных PASS и успешный повтор исправленного одного теста. Это не результат app acceptance.

Использовать `template-v2.json`: 21 overlay path, 7 exact Mac filters. Старый `template.json` сохранён как историческая версия.

## Что сохраняется

Источник — прошлый принятый исследовательский host:

`<HOME>/Library/Developer/Xcode/DerivedData/KatMLXAcceptance-20261202-r3`

Новый host — его дочерний путь:

`<HOME>/Library/Developer/Xcode/DerivedData/KatMLXAcceptance-20261202-r3/e05-20261201-r1`

Project, scheme, signing xcconfig, entitlements копируются побайтно. Bundle ID остаётся `app.kattranslator.mlxacceptance.e0120261202.r3`, identity остаётся существующее `-`, command environment сохраняет прежний DEVELOPER_DIR. Аккаунты, ключи, профили, production project и protected iOS project не меняются. Генератор проекта не запускается.

Новый data root — `<newhost>/test-data`. Только литерал прежнего test-data пути в копиях ModelDownloader и KatMacApp перенаправляется сюда; guards bundle и temporary root сохраняются. **Исследовательский bundle/container/defaults/tmp прежние**, это не новая идентичность приложения. Production user data не читаются и не очищаются. Модели должны быть подготовлены root из публичного research model-store под разрешённым старым parent; нельзя подставлять или изменять пользовательские модели из Application Support.

Существующий absolute-path read-write sandbox exception заканчивается `KatMLXAcceptance-20261202-r3/`, поэтому синтаксически покрывает дочерний host. Это source preflight; фактическое разрешение чтения/записи подтверждает только app runtime. Build setting ENABLE_APP_SANDBOX=NO сохраняется как часть ранее принятой упаковки direct Python; явные signing entitlements включают исследовательский sandbox. Не менять эту настройку.

Свежие source, DerivedData, xctestrun и xcresult отделены от старых свидетельств. Старые app/results/model/test-data сохраняются.

## Freeze → prepare → build

Из корня проекта:

```sh
python3 scripts/research/mac-index-runtime/e05_prepare_app_host.py freeze \
  --template .build/translation-continuation-2026-12-01/e05-app-host-prep/template-v2.json \
  --host-root <HOME>/Library/Developer/Xcode/DerivedData/KatMLXAcceptance-20261202-r3/e05-20261201-r1 \
  --opus-framework .build/translation-continuation-2026-12-01/e05-native-production-r2/OpusRuntime.framework \
  --output .build/translation-continuation-2026-12-01/e05-app-host-prep/freeze-r2.json

python3 scripts/research/mac-index-runtime/e05_prepare_app_host.py prepare \
  --freeze .build/translation-continuation-2026-12-01/e05-app-host-prep/freeze-r2.json
```

Freeze проверяет SHA старого source snapshot, финальных overlays, native header/binary/resources, settings и шаблона. Ничего не копирует. Prepare повторно проверяет inputs и создаёт только новый несуществующий дочерний host. Копирует ~40MB source/config, без weights/products/results. При занятом имени отказывается от overwrite.

Native r2 — CMake versioned framework: Info.plist берётся из Resources/Info.plist. Standalone framework обёрнут только в новом source/.build/e05-native-wrapper/OpusRuntime.xcframework; старая xcframework metadata копируется без изменения, прежние не-Mac slices остаются read-only symlinks, Mac framework указывает на явно заданный r2. Production Dependencies не заменяются. После freeze native/framework и source inputs должны оставаться неизменными.

Prepare печатает build_argv/env и пишет `<newhost>/preparation.json`. Для будущего выполнения root может применить ровно этот argv:

```sh
python3 - <<'PY'
import json, os, subprocess
from pathlib import Path
p=Path('<HOME>/Library/Developer/Xcode/DerivedData/KatMLXAcceptance-20261202-r3/e05-20261201-r1/preparation.json')
r=json.loads(p.read_text())
env=dict(os.environ); env.update(r['command_environment'])
raise SystemExit(subprocess.run(r['build_argv'],env=env,check=False).returncode)
PY
```

Это build-for-testing с 7 filters, arm64, jobs4, parallel testing off и свежим DerivedData. Helper сам сборку не вызывает. Команда использует прежние настройки подписи, ничего не регенерирует. Root сохраняет полный build log/exit code.

## Public model fixtures

Big fixture — каталог с `zle-en` и `en-zle`, содержащими закреплённые float16 Big artifacts. Directions fixture — отдельный **TranslationPackages root** с package-ID directories, receipt.json и RU↔DE `zle-de/de-zle` layout. Оба находятся под старым разрешённым host parent. Freeze/prepare/seal не копируют веса; root отдельно готовит owned copies и сохраняет SHA до/после. Не использовать production user-data symlinks.

Seal проверяет размещение Big и наличие обоих direction dirs. Выбранный `testRealDirectionsReadyBatchAndScalarParity` требует directions path; пропуск opt-in не считается успешной приёмкой.

## Postbuild seal → real tests

После сборки root сохраняет фактические signed entitlements из нового app отдельным plist, применяя только inspection, например:

```sh
codesign -d --entitlements :- \
  '<HOME>/Library/Developer/Xcode/DerivedData/KatMLXAcceptance-20261202-r3/e05-20261201-r1/DerivedData/Build/Products/Release/Kat translator.app' \
  > .build/translation-continuation-2026-12-01/e05-app-host-prep/signed-entitlements-r2.plist
```

Это просмотр существующей подписи, не codesign mutation. Путь свежего xctestrun надо взять из нового DerivedData/Build/Products, не из старого host. Пример seal с явно выбранными путями моделей:

```sh
python3 scripts/research/mac-index-runtime/e05_prepare_app_host.py seal \
  --prepared <HOME>/Library/Developer/Xcode/DerivedData/KatMLXAcceptance-20261202-r3/e05-20261201-r1/preparation.json \
  --app '<HOME>/Library/Developer/Xcode/DerivedData/KatMLXAcceptance-20261202-r3/e05-20261201-r1/DerivedData/Build/Products/Release/Kat translator.app' \
  --xctestrun /ABSOLUTE/NEW/DerivedData/Build/Products/FRESH.xctestrun \
  --signed-entitlements .build/translation-continuation-2026-12-01/e05-app-host-prep/signed-entitlements-r2.plist \
  --opus-path /ABSOLUTE/ALLOWED/PARENT/PUBLIC/BIG \
  --directions-path /ABSOLUTE/ALLOWED/PARENT/PUBLIC/TranslationPackages \
  --output <HOME>/Library/Developer/Xcode/DerivedData/KatMLXAcceptance-20261202-r3/e05-20261201-r1/e05-run \
  --result-name E05Acceptance.xcresult
```

`/ABSOLUTE/...` — обязательные заменяемые параметры; не готовые существующие fixture paths.

Seal требует:
- все frozen source/settings SHA прежние;
- app и xctestrun из нового DerivedData, TestHostPath выбранного target совпадает с проверенным app;
- bundle ID прежний и полный parsed signed-entitlements plist равен прошлому принятому;
- packaged worker SHA равен замороженному E05 source;
- native Mach-O loadable section bytes равны frozen r2 (подпись/install_name меняют whole-file SHA);
- 8 ранее принятых MLX resource pins сохранены; повторного MLX inference нет.

Результат — свежий `e05-run/e05-resources.json`, `E05.xctestrun`, `launch.json`. Output обязательно дочерний e05-* каталог нового host, чтобы прежний sandbox exception покрывал receipt. Повторный запуск требует нового output/result basename, например e05-run-r2 и E05Acceptance-r2.xcresult; предыдущие свидетельства не перезаписываются.

Receipt schema1 содержит files relative to app Contents, обязательные Resources/OpusPython/opus_gpu.py и Frameworks/OpusRuntime.framework/OpusRuntime плюс прежние8 MLX pins. Фактический packaged native SHA сохраняется после подписи. Свежие tests требуют KAT_E05_RESOURCE_RECEIPT + его SHA и проверяют все ресурсы до inference.

Для исполнения уже sealed launch:

```sh
python3 - <<'PY'
import json, os, subprocess
from pathlib import Path
p=Path('<HOME>/Library/Developer/Xcode/DerivedData/KatMLXAcceptance-20261202-r3/e05-20261201-r1/e05-run/launch.json')
r=json.loads(p.read_text())
env=dict(os.environ); env.update(r['environment'])
raise SystemExit(subprocess.run(r['argv'],env=env,check=False).returncode)
PY
```

## Выбранная функциональная проверка

| Exact filter после MacRuntimeTests/ | Проверяемая граница |
|---|---|
| OpusRoutingTests/testSwitchingRoutesTranslationAndUnloadsPreviousEngine | Переключение маршрутов, ready forwarding, unload |
| MacIntegrationTests/testOpusReadyBatchWireRetryCancellationAndReuse | Фактический worker protocol с fake engine: batch wire, retry, cancellation/reuse |
| MacIntegrationTests/testOpusDirectionRoutingOnQueue | Очередь направлений, fallback/unsupported |
| MacIntegrationTests/testOpusCancellationKeepsWarmWorker | Отмена и сохранение тёплого worker |
| OpusGPUIntegrationTests/testRealReadyBatchesTextOCRAndScalarVoiceParity | Реальные Big scalar, ready Text, ImageTranslationSession OCR, scalar после batch, PID/resource unload |
| OpusGPUIntegrationTests/testRealDirectionsReadyBatchAndScalarParity | RU↔DE scalar/ready2 parity, cancel/reuse на реальных пакетах |
| OpusGPUIntegrationTests/testRealMetalDirectionsCancellationAndReuse | Существующая реальная Metal cancellation/reuse граница направлений |

Big real test использует8 известных закреплённых E05 segments en-maintenance/en-travel. Directions использует4 RU→DE delivery +1 DE→RU museum. Полные ответы печатаются E05_APP_OUTPUT; resource proof — E05_APP_RESOURCE_PINS_OK. Успех требует всех selected tests PASS, **zero skipped**, фактических markers/outputs, проверки новых ресурсов, полного xcresult/log и сохранения source/fixture SHA до/после.

Voice здесь проверяется на scalar MT API и mode-routing unit tests. Это не live mic/ASR/TTS/audio-session acceptance. Отмена через100ms доказывает request-level поведение; без дополнительного наблюдения нельзя объявлять её отменой на конкретной стадии decode. OCR здесь проверяет готовые распознанные блоки, их порядок/геометрию и MT routing; camera/Vision recognition не проверяется. Background audio, физический iPhone и user-facing install относятся к E11 и остаются отдельными.

Старые MLX integration tests не выбраны: принятые MLX ресурсы закреплены, а old model-root guard требует прямого дочернего host под DerivedData. Его нельзя ослаблять ради E05. Подписанный production release/install и публикация в App Store не являются частью этого helper.
