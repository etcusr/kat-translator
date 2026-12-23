#!/bin/bash
# Seeds synthetic history on a NEW simulator. Never accepts a device UDID.
set -euo pipefail
cd "$(dirname "$0")/../.."
mkdir -p .build
D=$(mktemp -d "$PWD/.build/history-preview.XXXXXXXX")
echo "Results in $D"
export CLANG_MODULE_CACHE_PATH="$D/modules" SWIFTPM_MODULECACHE_OVERRIDE="$D/swift" XDG_CACHE_HOME="$D/cache"
KAT_IOS_PROJECT_DIR="$D" python3 scripts/generate-project.py
sim=$(xcrun simctl create "Kat history ${D##*/}" "${KAT_HISTORY_DEVICE:-com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro}" \
    "${KAT_HISTORY_RUNTIME:-com.apple.CoreSimulator.SimRuntime.iOS-27-2}")
trap 'xcrun simctl shutdown "$sim" || true' EXIT
xcrun simctl boot "$sim"
xcrun simctl bootstatus "$sim" -b
xcodebuild -project "$D/OfflineTranslator.xcodeproj" -scheme OfflineTranslator \
    -destination "id=$sim" -configuration Debug -derivedDataPath "$D/dd" \
    -clonedSourcePackagesDirPath "$D/spm" -packageCachePath "$D/packages" \
    -jobs 3 -parallel-testing-enabled NO ARCHS=arm64 ENABLE_ON_DEMAND_RESOURCES=NO \
    'SWIFT_ACTIVE_COMPILATION_CONDITIONS=$(inherited) KAT_HISTORY_FIXTURE' build-for-testing
xcrun simctl install "$sim" "$D/dd/Build/Products/Debug-iphonesimulator/OfflineTranslator.app"
history_root() {
    local data
    data=$(xcrun simctl get_app_container "$sim" app.kattranslator data) || exit 1
    test -n "$data" || exit 1
    printf '%s/Library/Application Support/OfflineTranslator/History' "$data"
}
root=$(history_root)
python3 - "$root" "$D" <<'PYTHON'
from pathlib import Path
import json
import struct
import subprocess
import sys
import time
import wave
import zlib

root = Path(sys.argv[1])
root.mkdir(parents=True, exist_ok=True)
now = time.time() - 978307200
samples = [
    ("Station. " * 30 + "ORIGINAL-END", "Platform. " * 28 + "TRANSLATION-END"),
    ("Line one\nLine two\nLine three\nLine four", "Four lines"),
    ("Hello", "Good morning"),
    ("Short original", "A different translation. " * 12 + "SECOND-END"),
]
records = [
    dict(id=f"00000000-0000-4000-8000-{i:012d}", createdAt=now-i,
         source="en", storedTarget="ru", hasAudio=False, text=dict(original=a, translation=b))
    for i, (a, b) in enumerate(samples, 1)
]
records[-1].update(storedKind="imageTranslation", storedHasImage=True, hasAudio=True)
with (root / "history.json").open("x") as f:
    json.dump(records, f)
# One synthetic PNG and one second of silence. Tests never play or share media.
media = records[-1]["id"]

def chunk(tag, data):
    return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data))

png = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", 180, 60, 8, 2, 0, 0, 0))
png += chunk(b"IDAT", zlib.compress((b"\0" + b"\x70\x86\xbd" * 180) * 60)) + chunk(b"IEND", b"")
(root / (media + ".png")).write_bytes(png)
wavefile = Path(sys.argv[2]) / "silence.wav"
with wave.open(str(wavefile), "wb") as f:
    f.setparams((1, 2, 16000, 0, "NONE", "NONE"))
    f.writeframes(bytes(32000))
subprocess.run(["afconvert", "-f", "m4af", "-d", "aac", str(wavefile),
                str(root / (media + ".m4a"))], check=True)
PYTHON

test_history() {
    local method=$1 field=$2 size=$3
    xcrun simctl ui "$sim" content_size "$size"
    xcodebuild test-without-building -xctestrun "$D"/dd/Build/Products/*.xctestrun \
        -destination "id=$sim" -parallel-testing-enabled NO -test-timeouts-enabled YES \
        -maximum-test-execution-time-allowance 175 -default-test-execution-time-allowance 155 \
        -only-testing:"TranslatorUITests/TranslatorUITests/$method" -resultBundlePath "$D/$field.xcresult"
    # The last action in each successful test copied one known synthetic field.
    root=$(history_root)
    python3 - "$root" "$sim" "$field" <<'PYTHON'
import json
from pathlib import Path
import subprocess
import sys

root = Path(sys.argv[1])
entry = json.loads((root / "history.json").read_text())[0]
assert entry["id"] == "00000000-0000-4000-8000-000000000001"
field = sys.argv[3]
expected = entry["text"][field]
assert len(expected) > 240 and expected.endswith("-END")
actual = subprocess.check_output(["xcrun", "simctl", "pbpaste", sys.argv[2]])
if actual != expected.encode():
    raise SystemExit(f"Full {field} copy mismatch, byte count {len(actual)} vs {len(expected.encode())}")
print(f"Full {field} matches all {len(actual)} bytes")
PYTHON
}
test_history testHistoryPreviewAndOriginalCopy original large
test_history testHistoryAccessibilityAndTranslationCopy translation accessibility-extra-extra-extra-large
