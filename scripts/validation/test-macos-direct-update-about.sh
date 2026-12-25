#!/bin/bash
# Prepare isolated About fixtures for native UI verification. Never opens real Kat.
# Open FIXTURE_READY/KatAboutFixture.app: App updates heading must show manual
# check and automatic switch. Toggle off in About, toggle on through the app
# menu, verify About updates; set Fixture busy and verify both rows disabled.
# Restore busy off, toggle auto off, manually check signed loopback feed in
# About and menu (both must say up to date); relaunch and verify opt-out.
# Open FIXTURE_READY/KatAboutStoreFixture.app: neither update section nor menu
# entries may exist. Touch FIXTURE_READY/done after checking to clean fixtures.
set -euo pipefail
cd "$(dirname "$0")/../.."
root=$PWD
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
base="$root/.build/macos-direct-updater"
framework="$root/Dependencies/build/sparkle/2.11.1/Sparkle.xcframework/macos-arm64_x86_64"
signer="$root/Dependencies/build/sparkle/2.11.1/bin/sign_update"
mkdir -p "$base"
fixture=$(mktemp -d "$base/about-XXXXXX")
id=org.openoffline.translator.mac.updatefixture
storeID="$id.store"
umask 077
server=
owns_defaults=0
cleanup() {
    rm -f "$fixture/test.key"
    if [[ -n "$server" ]]; then kill "$server" 2>/dev/null || true; wait "$server" 2>/dev/null || true; fi
    for name in KatAboutFixture KatAboutStoreFixture; do
        for pid in $(pgrep -x "$name" || true); do
            if [[ "$(ps -p "$pid" -o comm=)" == "$fixture/$name.app/Contents/MacOS/$name" ]]; then
                kill -TERM "$pid" 2>/dev/null || true
            fi
        done
    done
    if [[ "$owns_defaults" == 1 ]]; then defaults delete "$id" 2>/dev/null || true; defaults delete "$storeID" 2>/dev/null || true; fi
    case "$fixture" in "$base"/about-*) rm -rf "$fixture/KatAboutFixture.app" "$fixture/KatAboutStoreFixture.app" "$fixture/feed"; rm -f "$fixture/key.swift";; esac
}
trap cleanup EXIT
for domain in "$id" "$storeID"; do
    existing=$(defaults read "$domain" 2>/dev/null | tr -d "[:space:]" || true)
    if [[ -n "$existing" && "$existing" != "{}" ]]; then echo "Fixture defaults already exist; do not overwrite"; exit 1; fi
done
if pgrep -f '[K]atDirectFixture.app/Contents/MacOS/KatDirectFixture' >/dev/null || pgrep -x KatAboutFixture >/dev/null || pgrep -x KatAboutStoreFixture >/dev/null; then exit 1; fi
owns_defaults=1
mkdir -p "$fixture/feed"
cat > "$fixture/key.swift" <<'SWIFT'
import Foundation
import CryptoKit
let key = Curve25519.Signing.PrivateKey()
try key.rawRepresentation.base64EncodedString().write(toFile: CommandLine.arguments[1], atomically: true, encoding: .utf8)
print(key.publicKey.rawRepresentation.base64EncodedString())
SWIFT
pub=$(xcrun swift "$fixture/key.swift" "$fixture/test.key")
chmod 600 "$fixture/test.key"
for name in KatAboutFixture KatAboutStoreFixture; do
    app="$fixture/$name.app"
    mkdir -p "$app/Contents/MacOS"
    python3 - "$app" "$pub" "$name" <<'PY'
import plistlib,runpy,sys
from pathlib import Path
p=Path(sys.argv[1]); pub,name=sys.argv[2:]
m=runpy.run_path("scripts/macos-direct-update.py")
fixtureID="org.openoffline.translator.mac.updatefixture"
info={"CFBundleIdentifier":fixtureID,"CFBundleExecutable":name,"CFBundleName":name,
      "CFBundlePackageType":"APPL","CFBundleVersion":"1","CFBundleShortVersionString":"1.0.1",
      "LSMinimumSystemVersion":"27.0","NSHighResolutionCapable":True}
if name=="KatAboutFixture":
    info=m["direct_update_info"](info,pub)
    info["SUFeedURL"]="http://localhost:18674/macos-direct-modern.xml"
    info["NSAppTransportSecurity"]={"NSAllowsLocalNetworking":True}
else:
    info["CFBundleIdentifier"]+=".store"
(p/"Contents/Info.plist").write_bytes(plistlib.dumps(info))
PY
    if [[ "$name" == KatAboutFixture ]]; then
        mkdir -p "$app/Contents/Frameworks"
        ditto "$framework/Sparkle.framework" "$app/Contents/Frameworks/Sparkle.framework"
        xcrun swiftc -warnings-as-errors -target arm64-apple-macos27.0 -D KAT_DIRECT_UPDATES -D KAT_DIRECT_UPDATES_FIXTURE \
            -F "$framework" -Xlinker -rpath -Xlinker '@executable_path/../Frameworks' \
            apps/macos/MacDirectUpdater.swift scripts/validation/MacDirectUpdateAboutFixture.swift \
            -o "$app/Contents/MacOS/$name"
        f="$app/Contents/Frameworks/Sparkle.framework/Versions/B"
        for helper in Autoupdate Updater.app XPCServices/Downloader.xpc XPCServices/Installer.xpc; do
            codesign --force --sign - "$f/$helper"
        done
        codesign --force --sign - "$app/Contents/Frameworks/Sparkle.framework"
    else
        xcrun swiftc -warnings-as-errors -target arm64-apple-macos27.0 \
            apps/macos/MacDirectUpdater.swift scripts/validation/MacDirectUpdateAboutFixture.swift \
            -o "$app/Contents/MacOS/$name"
    fi
    codesign --force --sign - "$app"
    codesign --verify --deep --strict "$app"
done
# Same current version, signed local payload: check can only show up-to-date.
archive="$fixture/feed/fixture-1.zip"
ditto -c -k --sequesterRsrc --keepParent "$fixture/KatAboutFixture.app" "$archive"
sig=$("$signer" --ed-key-file "$fixture/test.key" -p "$archive")
python3 - "$archive" "$sig" <<'PY'
import datetime,runpy,sys
from pathlib import Path
p=Path(sys.argv[1]);m=runpy.run_path("scripts/macos-direct-update.py")
data=m["appcast"]("1.0.1",1,p.stat().st_size,sys.argv[2],datetime.datetime.now(datetime.timezone.utc),"Synthetic fixture, no real Kat data")
data=data.replace(m["BUNDLE"].encode(),b"org.openoffline.translator.mac.updatefixture")
url=b"https://github.com/etcusr/kat-translator/releases/download/macos-v1.0.1/Kat-translator-1.0.1-build1-mac-arm64.zip"
assert url in data
(p.parent/"macos-direct-modern.xml").write_bytes(data.replace(url,b"http://localhost:18674/fixture-1.zip"))
PY
feed="$fixture/feed/macos-direct-modern.xml"
"$signer" --ed-key-file "$fixture/test.key" "$feed"
"$signer" --ed-key-file "$fixture/test.key" --verify "$feed"
"$signer" --ed-key-file "$fixture/test.key" --verify "$archive" "$sig"
rm -f "$fixture/test.key"
python3 -m http.server 18674 --bind 127.0.0.1 --directory "$fixture/feed" > "$fixture/http.log" 2>&1 &
server=$!
sleep 1
kill -0 "$server"
printf 'FIXTURE_READY=%s\n' "$fixture"
# Drive only these two exact fixture applications using native UI. Touch done
# to clean up only this invocation's generated files and fixture preferences.
for _ in $(seq 1 300); do
    if [[ -f "$fixture/done" ]]; then exit 0; fi
    sleep 1
done
echo "Fixture verification timed out"; exit 1
