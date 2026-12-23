#!/usr/bin/env bash
# Run only on a fresh Android 36 AOSP emulator. Leave the test installation intact.
set -euo pipefail
cd "$(dirname "$0")"
: "${ANDROID_SERIAL:?Select a fresh emulator explicitly}"
[[ "$ANDROID_SERIAL" =~ ^emulator-[0-9]+$ ]] || exit 2
device() { adb -s "$ANDROID_SERIAL" "$@"; }
[[ "$(device shell getprop ro.kernel.qemu)" == 1 ]]
[[ "$(device shell getprop ro.build.version.sdk)" == 36 ]]
base=org.openoffline.translator.android
pkg=$base.acceptance
installed=$(device shell pm list packages "$base")
if [[ -n "$installed" ]]; then
    echo 'Choose a clean emulator with no Kat installation.' >&2
    exit 2
fi
./gradlew -PkatAcceptance=true :app:assembleDebug :app:assembleDebugAndroidTest :app:testDebugUnitTest
apk=app/build/outputs/apk
grep -Eq '"applicationId": *"org\.openoffline\.translator\.android\.acceptance"' "$apk/debug/output-metadata.json"
device install "$apk/debug/app-debug.apk"
device install "$apk/androidTest/debug/app-debug-androidTest.apk"
run_checks() {
    local result
    result=$(device shell am instrument -w -e class "$2" "$pkg.test/androidx.test.runner.AndroidJUnitRunner")
    printf '%s\n' "$result"
    grep -Fq "OK ($1 tests)" <<< "$result"
}

# Sharing needs the untouched setup state before the camera test dismisses the wizard.
run_checks 5 "$base.TextShareFlowTest"
run_checks 3 "$base.CameraPermissionFlowTest,$base.MicrophonePermissionFlowTest"
