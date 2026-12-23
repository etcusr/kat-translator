#!/usr/bin/env bash
# Run against preinstalled debug/test APKs on a dedicated, disconnected acceptance emulator.
set -euo pipefail
: "${ANDROID_SERIAL:?Select a dedicated AOSP emulator explicitly}"
[[ "$ANDROID_SERIAL" =~ ^emulator-[0-9]+$ ]] || exit 2
device() { adb -s "$ANDROID_SERIAL" "$@"; }
[[ "$(device shell getprop ro.kernel.qemu)" == 1 ]]
[[ "$(device shell getprop ro.hardware)" == ranchu ]]
[[ "$(device shell getprop ro.build.version.sdk)" == 36 ]]
[[ "$(device shell getprop ro.product.cpu.abi)" == arm64-v8a ]]
[[ "$(device shell cmd connectivity airplane-mode)" == enabled ]]
device shell dumpsys connectivity | grep -F 'Active default network: none'
base=org.openoffline.translator.android
target=$base.acceptance.test/androidx.test.runner.AndroidJUnitRunner
classes="$base.packages.LocalPackageTransferTest,$base.packages.PackageRepositoryLifecycleTest"
result=$(device shell am instrument -w -e localTransfer 1 -e offlineSetup 1 \
    -e class "$classes,$base.DownloadConfirmationTest,$base.OfflineStartFlowTest" "$target")
printf '%s\n' "$result"
grep -Fxq "$base.packages.LocalPackageTransferTest:...." <<< "$result"
grep -Fxq "$base.OfflineStartFlowTest:." <<< "$result"
grep -Fxq 'OK (10 tests)' <<< "$result"

# Optional real foreground service check. Requires a cached bundled model and leaves notifications denied.
if [[ "${1:-}" == --with-vox ]]; then
    result=$(device shell am instrument -w -e notificationService 1 \
        -e class "$base.DeniedNotificationServiceTest" "$target")
    printf '%s\n' "$result"
    grep -Fxq "$base.DeniedNotificationServiceTest:." <<< "$result"
    grep -Fxq 'OK (1 test)' <<< "$result"
fi
