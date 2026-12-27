#!/bin/bash
# Manual, isolated integration exercise: temporary fixture app, never real Kat.
set -euo pipefail
cd "$(dirname "$0")/../.."
root=$PWD
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
# The standalone app must be able to read its own mode and write its result
# even when the checkout is under a protected folder such as Documents.
base="${TMPDIR:-/tmp}/kat-direct-updater-tests"
framework="$root/Dependencies/build/sparkle/2.11.1/Sparkle.xcframework/macos-arm64_x86_64"
signer="$root/Dependencies/build/sparkle/2.11.1/bin/sign_update"
mkdir -p "$base"
fixture=$(mktemp -d "$base/fixture-XXXXXX")
id=org.openoffline.translator.mac.updatefixture
umask 077
server=
owns_defaults=0
cleanup() {
    rm -f "$fixture/test.key"
    if [[ -n "$server" ]]; then
        kill "$server" 2>/dev/null || true
        wait "$server" 2>/dev/null || true
    fi
    # Stop only our exact test bundle if UI automation timed out.
    for pid in $(pgrep -f '[K]atDirectFixture.app/Contents/MacOS/KatDirectFixture' || true); do
        if [[ "$(ps -p "$pid" -o comm=)" == "$fixture/run/KatDirectFixture.app/Contents/MacOS/KatDirectFixture" ]]; then
            kill -TERM "$pid" 2>/dev/null || true
        fi
    done
    if [[ "$owns_defaults" == 1 ]]; then defaults delete "$id" 2>/dev/null || true; fi
    # Keep compact fixture and HTTP evidence, not generated apps/archives.
    # All paths below are owned by this invocation's mktemp directory.
    case "$fixture" in
      "$base"/fixture-*) rm -rf "$fixture/run" "$fixture/new" "$fixture/newer" "$fixture/feed"; rm -f "$fixture/key.swift" ;;
    esac
}
trap cleanup EXIT
# Abort rather than touching another process or a pre-existing user setting.
if pgrep -f "[K]atDirectFixture.app/Contents/MacOS/KatDirectFixture" >/dev/null; then exit 1; fi
existing=$(defaults read "$id" 2>/dev/null | tr -d "[:space:]" || true)
if [[ -n "$existing" && "$existing" != "{}" ]]; then echo "Fixture defaults already exist; inspect before rerunning"; exit 1; fi
owns_defaults=1
mkdir -p "$fixture/run" "$fixture/new" "$fixture/feed"
cat > "$fixture/key.swift" <<'SWIFT'
import Foundation
import CryptoKit
let key = Curve25519.Signing.PrivateKey()
try key.rawRepresentation.base64EncodedString().write(toFile: CommandLine.arguments[1], atomically: true, encoding: .utf8)
print(key.publicKey.rawRepresentation.base64EncodedString())
SWIFT
pub=$(xcrun swift "$fixture/key.swift" "$fixture/test.key")
chmod 600 "$fixture/test.key"
for v in 1 2 3; do
    dest=run
    [[ "$v" == 2 ]] && dest=new
    [[ "$v" == 3 ]] && dest=newer
    app="$fixture/$dest/KatDirectFixture.app"
    mkdir -p "$app/Contents/MacOS" "$app/Contents/Frameworks"
    ditto "$framework/Sparkle.framework" "$app/Contents/Frameworks/Sparkle.framework"
    python3 - "$app" "$pub" "$v" <<'PY'
import plistlib,runpy,sys
from pathlib import Path
p=Path(sys.argv[1]); pub,v=sys.argv[2:]
m=runpy.run_path("scripts/macos-direct-update.py")
info=m["direct_update_info"]({"CFBundleIdentifier":"org.openoffline.translator.mac.updatefixture",
       "CFBundleExecutable":"KatDirectFixture","CFBundleName":"Kat Direct Fixture",
       "CFBundlePackageType":"APPL","CFBundleVersion":v,"CFBundleShortVersionString":"1.0."+v,
       "LSMinimumSystemVersion":"27.0","NSHighResolutionCapable":True,
       "NSAppTransportSecurity":{"NSAllowsLocalNetworking":True}},pub)
info["SUFeedURL"]="http://localhost:18674/macos-direct-modern.xml"
(p/"Contents/Info.plist").write_bytes(plistlib.dumps(info))
PY
    xcrun swiftc -target arm64-apple-macos27.0 -D KAT_DIRECT_UPDATES -D KAT_DIRECT_UPDATES_FIXTURE \
        -F "$framework" -Xlinker -rpath -Xlinker '@executable_path/../Frameworks' \
        apps/macos/MacDirectUpdater.swift scripts/validation/MacDirectUpdateFixture.swift \
        -o "$app/Contents/MacOS/KatDirectFixture"
    f="$app/Contents/Frameworks/Sparkle.framework/Versions/B"
    codesign --force --sign - "$f/Autoupdate"
    codesign --force --sign - "$f/Updater.app"
    codesign --force --sign - "$f/XPCServices/Downloader.xpc"
    codesign --force --sign - "$f/XPCServices/Installer.xpc"
    codesign --force --sign - "$app/Contents/Frameworks/Sparkle.framework"
    codesign --force --sign - "$app"
    codesign --verify --deep --strict "$app"
done
for v in 2 3; do
    dest=new
    [[ "$v" == 3 ]] && dest=newer
    archive="$fixture/feed/fixture-$v.zip"
    ditto -c -k --sequesterRsrc --keepParent "$fixture/$dest/KatDirectFixture.app" "$archive"
    sig=$("$signer" --ed-key-file "$fixture/test.key" -p "$archive")
    python3 - "$archive" "$sig" "$v" <<'PY'
import datetime,runpy,sys
from pathlib import Path
p=Path(sys.argv[1]);m=runpy.run_path("scripts/macos-direct-update.py");v=int(sys.argv[3])
data=m["appcast"](f"1.0.{v}",v,p.stat().st_size,sys.argv[2],datetime.datetime.now(datetime.timezone.utc),"Synthetic fixture update only")
data=data.replace(m["BUNDLE"].encode(),b"org.openoffline.translator.mac.updatefixture")
url=f"https://github.com/etcusr/kat-translator/releases/download/macos-v1.0.{v}/Kat-translator-1.0.{v}-build{v}-mac-arm64.zip".encode()
assert url in data
(p.parent/f"version-{v}.xml").write_bytes(data.replace(url,f"http://localhost:18674/fixture-{v}.zip".encode()))
PY
    feed="$fixture/feed/version-$v.xml"
    "$signer" --ed-key-file "$fixture/test.key" "$feed"
    "$signer" --ed-key-file "$fixture/test.key" --verify "$feed"
    "$signer" --ed-key-file "$fixture/test.key" --verify "$archive" "$sig"
done
cp "$fixture/feed/version-2.xml" "$fixture/feed/macos-direct-modern.xml"
rm -f "$fixture/test.key"
python3 -m http.server 18674 --bind 127.0.0.1 --directory "$fixture/feed" > "$fixture/http.log" 2>&1 &
server=$!
sleep 1
kill -0 "$server"
# Only the synthetic app's own controls are exercised; no external app UI access.
run_mode() {
    local mode=$1
    printf '%s\n' "$mode" > "$fixture/mode"
    rm -f "$fixture/result"
    open -n "$fixture/run/KatDirectFixture.app"
    for _ in $(seq 1 100); do
        if [[ -f "$fixture/result" ]]; then break; fi
        sleep 1
    done
    result=$(cat "$fixture/result" 2>/dev/null || echo MISSING)
    echo "Fixture mode $mode: $result"
    if [[ "$result" != PASS ]]; then cat "$fixture/fixture.log"; exit 1; fi
    # Ensure relaunch cannot reuse a still-exiting updater session.
    for _ in $(seq 1 20); do
        if ! pgrep -f "[K]atDirectFixture.app/Contents/MacOS/KatDirectFixture" >/dev/null; then break; fi
        sleep 1
    done
    if pgrep -f "[K]atDirectFixture.app/Contents/MacOS/KatDirectFixture" >/dev/null; then echo "Fixture did not exit"; exit 1; fi
}
run_mode auto-dismiss
run_mode auto-suppressed
cp "$fixture/feed/version-3.xml" "$fixture/feed/macos-direct-modern.xml"
run_mode auto-new-dismiss
run_mode opt-out
run_mode manual-dismiss
cp "$fixture/feed/version-2.xml" "$fixture/feed/macos-direct-modern.xml"
if [[ "${KAT_TEST_UPDATE_MENU:-0}" == 1 ]]; then
    run_mode install
else
    run_mode install-sheet
    grep -Fq 'LATER KEPT SETTINGS OPEN' "$fixture/fixture.log"
    grep -Fq 'SETTINGS OPEN AT Install and Relaunch' "$fixture/fixture.log"
    grep -Fq 'RELAUNCHED build 2 marker true optOut=true' "$fixture/fixture.log"
fi
cat "$fixture/fixture.log"
echo "Fixture evidence: $fixture"
