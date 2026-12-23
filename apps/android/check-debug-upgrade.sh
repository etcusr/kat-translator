#!/usr/bin/env bash
# Both checkouts must already have offline debug dependencies and native libraries.
set -euo pipefail
old="$(cd "${1:?Pass the prepared 0.6.0 (28) checkout}" && pwd)"
root="$(cd "$(dirname "$0")/../.." && pwd)"
[[ "$old" != "$root" ]]
cd "$root"
source scripts/android/env.sh
# Use a new, offline AOSP acceptance emulator. Reject an existing installation rather than clearing it.
: "${ANDROID_SERIAL:?Select a fresh AOSP 36 ARM64 emulator explicitly}"
[[ "$ANDROID_SERIAL" =~ ^emulator-[0-9]+$ ]] || exit 2
device() { adb -s "$ANDROID_SERIAL" "$@"; }
[[ "$(device shell getprop ro.kernel.qemu)" == 1 ]]
[[ "$(device shell getprop ro.hardware)" == ranchu ]]
[[ "$(device shell getprop ro.product.cpu.abi)" == arm64-v8a ]]
[[ "$(device shell getprop ro.build.version.sdk)" == 36 ]]
offline() {
    [[ "$(device shell cmd connectivity airplane-mode)" == enabled ]]
    device shell dumpsys connectivity | grep -F "Active default network: none"
}
offline
base=org.openoffline.translator.android
pkg=$base.acceptance
[[ -z "$(device shell pm list packages "$pkg")" ]]
tools="$ANDROID_HOME/build-tools/36.0.0"
app=apps/android/app/build/outputs/apk/debug/app-debug.apk
tests=apps/android/app/build/outputs/apk/androidTest/debug/app-debug-androidTest.apk
src=apps/android/app/src/androidTest/java/org/openoffline/translator/android
probe="$(mktemp -d "$root/.build/upgrade-probe.XXXXXX")"
trap 'rm -f "$probe/LoopbackPackageServer.kt" "$probe/UpgradeRetentionTest.kt" "$probe/probe.gradle" "$probe/before.log" "$probe/after.log"; rmdir "$probe"' EXIT
# Compile only test sources against the old API. No change to the baseline app or its project files.
cp "$src/UpgradeRetentionTest.kt" "$src/packages/LoopbackPackageServer.kt" "$probe/"
cat > "$probe/probe.gradle" <<'EOF'
beforeProject { p ->
    if (p.path == ':app') p.plugins.withId('com.android.application') {
        p.androidComponents.finalizeDsl { dsl ->
            dsl.sourceSets.androidTest.kotlin.srcDir(p.providers.gradleProperty('upgradeProbe').get())
        }
    }
}
EOF
assemble() {
    local checkout=$1
    shift
    (cd "$checkout/apps/android"
     GRADLE_USER_HOME="$checkout/.build/android-tools/gradle-home" ./gradlew --offline --max-workers=2 \
        -PkatAcceptance=true -PkatVox=true "$@" :app:assembleDebug :app:assembleDebugAndroidTest)
}
assemble "$old" --init-script "$probe/probe.gradle" "-PupgradeProbe=$probe"
assemble "$root"
certificate=""
preflight() {
    local tree=$1 version=$2 file manifest cert detail
    for file in "$app" "$tests"; do
        manifest=$("$tools/aapt" dump badging "$tree/$file" | sed -n '1p')
        if [[ "$file" == "$app" ]]; then
            [[ "$manifest" == "package: name='$pkg' versionCode='$version' "* ]]
        else
            [[ "$manifest" == "package: name='$pkg.test' "* ]]
        fi
        detail=$("$tools/apksigner" verify --print-certs "$tree/$file")
        grep -Eq '^Signer #1 certificate DN: .*CN=Android Debug' <<< "$detail"
        cert=$(awk '/^Signer #1 certificate SHA-256 digest:/{print $NF}' <<< "$detail")
        [[ -n "$cert" ]]
        if [[ -z "$certificate" ]]; then certificate="$cert"; fi
        [[ "$cert" == "$certificate" ]]
    done
}
preflight "$old" 28
preflight "$root" 29
printf 'Matched test certificate across both acceptance apps and test APKs\n'
probe_case() {
    local result
    result=$(device shell am instrument -w -e upgrade "$1" -e class "$base.UpgradeRetentionTest#$2" \
        "$pkg.test/androidx.test.runner.AndroidJUnitRunner")
    printf '%s\n' "$result"
    grep -Fxq 'OK (1 test)' <<< "$result"
    grep '^Upgrade ' <<< "$result" >> "$probe/$1.log"
}
install_pair() {
    local tree=$1 version=$2
    device install --no-incremental -r "$tree/$app"
    device install --no-incremental -r "$tree/$tests"
    device shell dumpsys package "$pkg" | grep -E "versionCode=$version "
    offline
}
install_time() { device shell dumpsys package "$pkg" | awk -F= '/firstInstallTime=/{print $2}'; }
update_time() { device shell dumpsys package "$pkg" | awk -F= '/lastUpdateTime=/{print $2}'; }
denials() {
    local info permission
    info=$(device shell dumpsys package "$pkg")
    for permission in CAMERA RECORD_AUDIO POST_NOTIFICATIONS; do
        grep -E "android.permission.$permission: granted=false, flags=.*USER_SET" <<< "$info"
    done
}
history_digest() {
    # This emulator began with no app. Compare only the synthetic history row without printing its contents.
    device shell run-as "$pkg" cat shared_prefs/kat.xml | grep -F 'name="history"' | shasum -a 256
}
install_pair "$old" 28
probe_case before denyAccessInSystemDialogs
# Seed synthetic packages before the ordinary app opens its production catalog.
probe_case before installedPackages
probe_case before launcherAndHistory
denials
offline
first=$(install_time)
updated=$(update_time)
history=$(history_digest)
[[ -n "$first" && -n "$updated" && -n "$history" ]]
install_pair "$root" 29
[[ "$(install_time)" == "$first" && "$(update_time)" != "$updated" ]]
denials
[[ "$(history_digest)" == "$history" ]]
probe_case after launcherAndHistory
probe_case after installedPackages
offline
for key in packages vox; do
    original=$(grep -Eo "$key=[0-9a-f]{64}" "$probe/before.log")
    [[ -n "$original" && "$original" == "$(grep -Eo "$key=[0-9a-f]{64}" "$probe/after.log")" ]]
done
[[ "$(history_digest)" == "$history" ]]
denials
printf 'PASS. Updated in place, original install time, package and receipt hashes, history and denials retained.\n'
