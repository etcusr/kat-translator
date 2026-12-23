#!/bin/bash
# Run against a supplied Kat simulator build in a new, empty device only.
set -euo pipefail
app=${1:?Expected a path to a built OfflineTranslator.app for iOS Simulator}
app=$(cd "$app" && pwd)
test "$(plutil -extract CFBundleIdentifier raw "$app/Info.plist")" = app.kattranslator
test "$(plutil -extract CFBundleSupportedPlatforms.0 raw "$app/Info.plist")" = iPhoneSimulator
cd "$(dirname "$0")/../.."
mkdir -p .build
D=$(mktemp -d "$PWD/.build/accessible-settings.XXXXXXXX")
echo "Results in $D"
export CLANG_MODULE_CACHE_PATH="$D/modules" SWIFTPM_MODULECACHE_OVERRIDE="$D/swift" XDG_CACHE_HOME="$D/cache"
python3 - "$D" <<'PY'
import importlib.util
import json
from pathlib import Path
import sys

spec = importlib.util.spec_from_file_location("runner", "scripts/simulator/run.py")
runner = importlib.util.module_from_spec(spec)
spec.loader.exec_module(runner)
runner.require_mac_kat_closed()
devices = json.loads(runner.capture("xcrun", "simctl", "list", "devices", "-j"))["devices"]
if any(device["state"] == "Booted" for records in devices.values() for device in records):
    raise SystemExit("Run the UI test when no other simulator is booted.")
runner.WORK = Path(sys.argv[1])
runner.prepare_runner()
PY
sim=$(xcrun simctl create "Kat settings ${D##*/}" "${KAT_SETTINGS_DEVICE:-com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro}" \
    "${KAT_SETTINGS_RUNTIME:-com.apple.CoreSimulator.SimRuntime.iOS-27-2}")
trap 'xcrun simctl shutdown "$sim" || true' EXIT
xcrun simctl boot "$sim"
xcrun simctl bootstatus "$sim" -b
xcrun simctl install "$sim" "$app"
limit=190
ocrTest=
case "${KAT_SETTINGS_OCR:-0}" in
    0) ;;
    1) limit=300; ocrTest=testLargeLocalizedOCR ;;
    audit) limit=300; ocrTest=testLargeLocalizedOCRTextClipping ;;
    *) echo "Use KAT_SETTINGS_OCR=1 for navigation or audit for diagnostics after scrolling." >&2; exit 1 ;;
esac
test_settings() {
    local size=$1
    shift
    xcrun simctl ui "$sim" content_size "$size"
    # A different checkout may have started its build while this simulator booted.
    for attempt in {1..60}; do
        if ! pgrep -x xcodebuild >/dev/null; then break; fi
        sleep 3
    done
    if pgrep -x xcodebuild >/dev/null; then
        echo "Xcode is still busy. No test launched." >&2
        exit 1
    fi
    xcodebuild test -project "$D/Control.xcodeproj" -scheme Control \
        -destination "platform=iOS Simulator,id=$sim" -derivedDataPath "$D/dd" \
        -resultBundlePath "$D/$size.xcresult" -parallel-testing-enabled NO \
        -collect-test-diagnostics never -jobs 3 -test-timeouts-enabled YES \
        -maximum-test-execution-time-allowance "$((limit + 20))" -default-test-execution-time-allowance "$limit" \
        ARCHS=arm64 ONLY_ACTIVE_ARCH=YES CODE_SIGNING_ALLOWED=NO \
        SWIFT_ACTIVE_COMPILATION_CONDITIONS=KAT_SETTINGS_AX "$@"
}
if [[ "${KAT_SETTINGS_LOCALIZED_PICKERS:-0}" == 1 ]]; then
    test_settings accessibility-extra-extra-extra-large \
        -only-testing:SimulatorUITests/SettingsNavigationUITests/testLargeLocalizedPickerRU \
        -only-testing:SimulatorUITests/SettingsNavigationUITests/testLargeLocalizedPickerES \
        -only-testing:SimulatorUITests/SettingsNavigationUITests/testLargeLocalizedPickerTR
    exit 0
fi
if [[ "${KAT_SETTINGS_ADDITIONAL:-0}" == 1 || "${KAT_SETTINGS_ADDITIONAL:-0}" == max ]]; then
    if [[ "${KAT_SETTINGS_ADDITIONAL}" == 1 ]]; then
        test_settings large -only-testing:SimulatorUITests/SettingsNavigationUITests/testAdditionalTranslationOptionsCollapseWithoutChangingSelection
    fi
    test_settings accessibility-extra-extra-extra-large -only-testing:SimulatorUITests/SettingsNavigationUITests/testAdditionalTranslationOptionsCollapseWithoutChangingSelection
    exit 0
fi
if [[ -n "$ocrTest" ]]; then
    test_settings accessibility-extra-extra-extra-large \
        "-only-testing:SimulatorUITests/SettingsNavigationUITests/$ocrTest"
    exit 0
fi
test_settings large -only-testing:SimulatorUITests/SettingsNavigationUITests/testStandardModeButtons
test_settings accessibility-extra-extra-extra-large \
    -only-testing:SimulatorUITests/SettingsNavigationUITests/testLargeLanguageSearchAndReturn \
    -only-testing:SimulatorUITests/SettingsNavigationUITests/testLargeVoiceSearchAndDownloads \
    -only-testing:SimulatorUITests/SettingsNavigationUITests/testLargeLocalizedSettings \
    -only-testing:SimulatorUITests/SettingsNavigationUITests/testLargeModeMenuAndCancel
