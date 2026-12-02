# Воспроизведение интеграции MLX

Команды выполняются из корня проекта на M1 Max. Во время сборки и inference запускайте только одну тяжёлую задачу; закрывайте другие тестовые Kat и симуляторы. Данные прежней приёмки не перезаписываются. Проверенный здесь профиль — modern direct на macOS 27.2.1, не Store и не macOS 15.

## Закреплённые входы

Для полной сборки нужны существующие native dependencies, standalone Python, Wayu frontend, проверенные Index-веса и frozen runtimes. Это не bootstrap пустой машины. Точные три команды подготовки modern/compatible_base/macos15 находятся в [Mac README](../../macos/README.md#verified-index-runtime-inputs).

- B0: `.build/translation-experiments-2026-12-01/baseline/IndexPython`.
- B1: `.build/translation-experiments-2026-12-01/candidate/IndexPython`.
- Modern build input: `Dependencies/build/index-mlx/IndexPython`, теперь 0.32.5.
- Независимая совместимая основа: `Dependencies/build/index-mlx-base-0.32.2/IndexPython`.
- Производный macOS 15 input: `Dependencies/build/index-mlx-macos15/IndexPython`.
- Веса: `model-store/research/index9b-mlx-60fdfb`, восемь файлов прежнего каталога.

Полные inventory SHA перечислены в [отчёте](README.md). Не используйте активный modern-каталог как B0. Повтор исследовательской подготовки E01 и создание новых копий schedule описаны в [обновлённой инструкции E00/E01](../translation-e00-e01-2026-12-01/REPRODUCE.md); исторические raw results и receipts сохранены.

## Быстрые CPU-проверки

```bash
python3 -B -m unittest discover -s scripts/validation -p test_index_runtime_profiles.py
python3 -O -B -m unittest discover -s scripts/validation -p test_index_runtime_profiles.py
python3 -B -m unittest discover -s scripts/validation -p test_mac_runtime_pins.py
python3 -B -m unittest discover -s scripts/validation -p test_mac_app_acceptance.py
python3 -B -m unittest discover -s scripts/validation -p test_docs_app_parity.py
```

Profile tests используют небольшие фиктивные файлы и проверяют отказ при смешанных версиях/ABI, подмене зависимостей/manifest, а также staged promotion. Они не заменяют реальный app test.

## Новая изолированная Mac-приёмка

Все три имени ниже должны быть новыми. Helper отклоняет существующие work/host/container, поэтому для последующего повторения выберите другой суффикс.

```bash
python3 -B scripts/research/mac-index-runtime/prepare_app_acceptance.py prepare \
  --work .build/apple-mlx-integration-recheck-20261202a \
  --host-root "$HOME/Library/Developer/Xcode/DerivedData/KatMLXAcceptance-recheck-20261202a" \
  --model model-store/research/index9b-mlx-60fdfb \
  --bundle-id app.kattranslator.mlxacceptance.recheck20261202a \
  --expected-mlx-version 0.32.5
```

В готовом checkout новые файлы уже tracked. Если работа ещё не закоммичена, передайте нужные новые source-файлы отдельными `--include <relative-path>`; helper не копирует произвольные untracked данные.

Helper создаёт snapshot текущих исходников, отдельные данные и проверенный APFS-клон модели. Обычный catalog receipt позволяет PackageStore проверить файлы штатно; verification cache не подставляется. Копия имеет уникальный bundle ID и собственный sandbox temp. Build setting остаётся modern direct; sandbox включён только entitlements одноразового test host. Схема задаёт опции fixture, не перекрывая две проверяемые настройки glossary/chunks.

Точные build/test аргументы и окружение сохраняются в `acceptance.json`. Следующий код выполняет их по порядку, проверяя source/model/native-input и упакованные non-Mach-O ресурсы до и после теста. Настоящие signing settings проекта не меняются.

```python
import json
import os
from pathlib import Path
import plistlib
import subprocess
import sys

receipt_path = Path(".build/apple-mlx-integration-recheck-20261202a/acceptance.json").resolve()
receipt = json.loads(receipt_path.read_text())
env = dict(os.environ, **receipt["command_environment"])
helper = "scripts/research/mac-index-runtime/prepare_app_acceptance.py"
verify = [sys.executable, "-B", helper, "verify", "--receipt", str(receipt_path)]
subprocess.run(verify, env=env, check=True)
subprocess.run(receipt["commands"]["build"], env=env, check=True)

products = Path(receipt["host_root"]) / "DerivedData/Build/Products/Release"
matches = []
for app in products.glob("*.app"):
    info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
    if info.get("CFBundleIdentifier") == receipt["bundle_id"]:
        matches.append(app)
if len(matches) != 1:
    raise RuntimeError("Expected exactly one owned acceptance app")
app = matches[0]
subprocess.run(verify + ["--app", str(app)], env=env, check=True)
subprocess.run(["codesign", "--verify", "--deep", "--strict", str(app)], check=True)
subprocess.run(receipt["commands"]["test"], env=env, check=True)
subprocess.run(verify + ["--app", str(app)], env=env, check=True)
```

Ожидаются ровно шесть выбранных тестов, 0 failures и 0 skipped. Подтвердите это в xcresult; один exit code не заменяет проверку покрытия. Первая зафиксированная r3-серия потребовала копию xctestrun без двух NSArgumentDomain overrides; нынешний helper сразу создаёт соответствующую схему. Frozen receipts первоначального запуска не изменены.

Приёмка проверяет AppModel/ConversationPipeline, реальный переводчик, отмену, последующий запрос, unload/reload/shutdown и defaults. ASR/TTS заменены fail-if-used doubles, поэтому этот сценарий не подтверждает полную голосовую цепочку. Существующий routing test также проверяет совместное использование embedded Python с Thai frontend. Отдельный app dladdr/import-origin dump не снимался; native-origin evidence относится к совместимой C-host проверке.

## iOS Simulator

На M1 используйте arm64 явно: generic simulator build пытался также линковать x86_64, для которого в имеющихся Whisper inputs не оказалось нужных symbols.

```bash
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
xcodebuild -project apps/ios/OfflineTranslator.xcodeproj \
  -scheme OfflineTranslator -configuration Release \
  -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath .build/apple-mlx-ios-simulator-recheck \
  ARCHS=arm64 ONLY_ACTIVE_ARCH=YES build
```

Зафиксированный arm64 build прошёл. В отдельном пустом iOS 27.2 Simulator проверены install/launch/обычный экран Voice/terminate/shutdown; затем только этот временный simulator удалён. Ни модель inference, ни микрофон, ни физический iPhone этим не проверены. Index в iOS остаётся на llama.cpp/Metal/MTP2, Python MLX там не используется.

## Подпись и сохранность

Ad-hoc разрешён только для отдельного acceptance host. В этой работе нет нового подписанного production package, замены установленного приложения или публикации. Во время CLI-проверок подпись не завершилась; отдельный аудит обнаружил локальный development key/profile, но доступ к ключу в используемом контексте оставался заблокирован. Ключи или системные настройки не менялись.

После повторения проверьте исходные пользовательские изменения и source/model hashes; не удаляйте пользовательский контейнер ради теста. Проверка обновления поверх установленной версии, macOS 15, другой архитектуры и Store-профиля остаётся отдельной.
