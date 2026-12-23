#!/usr/bin/env bash
# Dedicated emulator only. This changes the test app's model and memory settings and adds synthetic history.
set -euo pipefail
: "${ANDROID_SERIAL:?Select a dedicated AOSP emulator explicitly}"
[[ "$ANDROID_SERIAL" =~ ^emulator-[0-9]+$ ]] || exit 2
device() { adb -s "$ANDROID_SERIAL" "$@"; }
[[ "$(device shell getprop ro.kernel.qemu)" == 1 ]]
[[ "$(device shell getprop ro.hardware)" == ranchu ]]
[[ "$(device shell getprop ro.build.version.sdk)" == 36 ]]
[[ "$(device shell getprop ro.product.cpu.abi)" == arm64-v8a ]]
base=org.openoffline.translator.android
pkg=$base.acceptance
offline() {
    [[ "$(device shell cmd connectivity airplane-mode)" == enabled ]]
    device shell dumpsys connectivity | grep -F 'Active default network: none'
}
offline
device shell grep MemTotal /proc/meminfo
run_trial() {
    local result
    result=$(device shell am instrument -w -e memoryTrial "$1" -e class "$base.ColdOfflineModelTest" \
        "$pkg.test/androidx.test.runner.AndroidJUnitRunner")
    printf '%s\n' "$result"
    grep -Fq "Offline model phase=$1 restored=true" <<< "$result"
    grep -Fxq 'OK (1 test)' <<< "$result"
}
cold_launch() {
    local result
    offline
    printf 'Cold launcher with %s settings\n' "$1"
    result=$(device shell am start -S -W -a android.intent.action.MAIN -c android.intent.category.LAUNCHER \
        -n "$pkg/$base.MainActivity")
    printf '%s\n' "$result" | grep -E '^(Status|LaunchState|TotalTime|WaitTime):'
    grep -Fxq 'LaunchState: COLD' <<< "$result"
}
# Each instrumentation starts a new process and reads the selection before touching Settings.
run_trial set-normal
cold_launch normal
run_trial normal
run_trial set-saving
run_trial toggle
run_trial manual
cold_launch saving
run_trial saving
cold_launch saving
run_trial saving
run_trial set-normal
cold_launch normal
run_trial normal
offline
