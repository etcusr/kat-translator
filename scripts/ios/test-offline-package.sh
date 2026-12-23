#!/bin/bash
# Use a fresh simulator and the bundled Vox package. Do not accept a device identifier.
set -euo pipefail
cd "$(dirname "$0")/../.."
test -s Dependencies/build/voxnexus/iphonesimulator/KatVoxRuntime
test -s Dependencies/build/compact-translation/VoxNexus-MT-0.6B-Q4_0.gguf
mkdir -p .build
D=$(mktemp -d "$PWD/.build/offline-package.XXXXXXXX")
echo "Results in $D"
export CLANG_MODULE_CACHE_PATH="$D/modules" SWIFTPM_MODULECACHE_OVERRIDE="$D/swift" XDG_CACHE_HOME="$D/cache"
KAT_IOS_PROJECT_DIR="$D" python3 scripts/generate-project.py
sim=$(xcrun simctl create "Kat package ${D##*/}" "${KAT_PACKAGE_DEVICE:-com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro}" \
    "${KAT_PACKAGE_RUNTIME:-com.apple.CoreSimulator.SimRuntime.iOS-27-2}")
trap 'xcrun simctl shutdown "$sim" || true' EXIT
xcrun simctl boot "$sim"
xcrun simctl bootstatus "$sim" -b
xcrun simctl ui "$sim" content_size accessibility-extra-extra-extra-large
xcodebuild -project "$D/OfflineTranslator.xcodeproj" -scheme OfflineTranslator \
    -destination "id=$sim" -configuration Debug -derivedDataPath "$D/dd" \
    -clonedSourcePackagesDirPath "$D/spm" -packageCachePath "$D/packages" \
    -jobs 3 -parallel-testing-enabled NO ARCHS=arm64 ENABLE_ON_DEMAND_RESOURCES=NO \
    'SWIFT_ACTIVE_COMPILATION_CONDITIONS=$(inherited) KAT_CAMERA_FIXTURE KAT_DOWNLOAD_ACCESS_TEST' build-for-testing
test_package() {
    local method=$1 state=$2 data
    xcodebuild test-without-building -xctestrun "$D"/dd/Build/Products/*.xctestrun \
        -destination "id=$sim" -parallel-testing-enabled NO -test-timeouts-enabled YES \
        -maximum-test-execution-time-allowance 175 -default-test-execution-time-allowance 155 \
        -only-testing:"TranslatorUITests/TranslatorUITests/$method" -resultBundlePath "$D/$state.xcresult"
    data=$(xcrun simctl get_app_container "$sim" app.kattranslator data)
    test -n "$data"
    python3 - "$data" "$state" "$D/$state.xcresult" <<'PYTHON'
import hashlib
import json
from pathlib import Path
import subprocess
import sys

result = json.loads(subprocess.check_output(["xcrun", "xcresulttool", "get", "test-results", "summary", "--path", sys.argv[3]]))
if result["passedTests"] != 1 or result["totalTestCount"] != 1:
    raise SystemExit("Expected one passing package test")
root = Path(sys.argv[1]) / "Library/Application Support/OfflineTranslator"
installed = list(root.rglob("voxnexus-mt-06b-q4-0.bin"))
if not root.is_dir():
    raise SystemExit("Missing Kat data directory")
if sys.argv[2] == "missing":
    if installed:
        raise SystemExit("Vox appeared after cancelling its download")
else:
    if len(installed) != 1:
        raise SystemExit("Expected one installed Vox file")
    def digest(path):
        with path.open("rb") as stream:
            sha = hashlib.sha256()
            for chunk in iter(lambda: stream.read(1024 * 1024), b""):
                sha.update(chunk)
            return sha.digest()
    if digest(installed[0]) != digest(Path("Dependencies/build/compact-translation/VoxNexus-MT-0.6B-Q4_0.gguf")):
        raise SystemExit("Installed Vox changed after cancellation")
print("Verified package state:", sys.argv[2])
PYTHON
}
test_package testOfflineMissingTranslation missing
xcrun simctl ui "$sim" content_size large
test_package testBundledVoxPreparesOfflineWithoutNetworkPrompt bundled
xcrun simctl ui "$sim" content_size accessibility-extra-extra-extra-large
test_package testOfflineInstalledTranslation installed
xcrun simctl ui "$sim" content_size large
test_package testTranslateWithPreservedVox translated
xcrun simctl ui "$sim" content_size accessibility-extra-extra-extra-large
test_package testTranslateWithPreservedVox translated-large
