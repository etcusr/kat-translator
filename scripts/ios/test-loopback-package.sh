#!/bin/bash
# Create a new simulator. No existing device or external download URL is accepted.
set -euo pipefail
cd "$(dirname "$0")/../.."
if pgrep -x xcodebuild >/dev/null || xcrun simctl list devices | grep '(Booted)' >/dev/null; then
    echo "Wait for the active Xcode or simulator run." >&2
    exit 1
fi
# A build can also begin in another checkout while CoreSimulator boots.
wait_for_xcode() {
    for attempt in {1..60}; do
        if ! pgrep -x xcodebuild >/dev/null; then return; fi
        sleep 3
    done
    echo "Xcode is still busy. No test launched." >&2
    exit 1
}
mkdir -p .build
D=$(mktemp -d "$PWD/.build/loopback-package.XXXXXXXX")
echo "Results in $D"
export CLANG_MODULE_CACHE_PATH="$D/modules" SWIFTPM_MODULECACHE_OVERRIDE="$D/swift" XDG_CACHE_HOME="$D/cache"
KAT_IOS_PROJECT_DIR="$D" python3 scripts/generate-project.py
if [[ -n "${KAT_TEST_ASR_PAIR:-}" ]]; then
    [[ "${KAT_TEST_RECOGNITION:-}" == 1 ]] && grep -q KAT_TINYASR "$D/OfflineTranslator.xcodeproj/project.pbxproj" || {
        echo "Pair checks require KAT_TEST_RECOGNITION=1 and the compact TinyASR profile." >&2
        exit 1
    }
fi
sim=$(xcrun simctl create "Kat loopback ${D##*/}" "${KAT_PACKAGE_DEVICE:-com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro}" \
    "${KAT_PACKAGE_RUNTIME:-com.apple.CoreSimulator.SimRuntime.iOS-27-2}")
trap 'xcrun simctl shutdown "$sim" || true' EXIT
xcrun simctl boot "$sim"
xcrun simctl bootstatus "$sim" -b
size=large
if [[ "${KAT_TEST_RECOGNITION:-0}" == 1 ]]; then size=accessibility-large; fi
xcrun simctl ui "$sim" content_size "$size"
wait_for_xcode
xcodebuild -project "$D/OfflineTranslator.xcodeproj" -scheme OfflineTranslator \
    -destination "platform=iOS Simulator,id=$sim" -configuration Debug -derivedDataPath "$D/dd" \
    -clonedSourcePackagesDirPath "$D/spm" -packageCachePath "$D/packages" \
    -jobs 3 -parallel-testing-enabled NO ARCHS=arm64 ENABLE_ON_DEMAND_RESOURCES=NO \
    'SWIFT_ACTIVE_COMPILATION_CONDITIONS=$(inherited) KAT_LOOPBACK_TRANSFER' build-for-testing
python3 scripts/ios/loopback-package.py "$D"
