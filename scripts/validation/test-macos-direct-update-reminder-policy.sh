#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
framework="$PWD/Dependencies/build/sparkle/2.11.1/Sparkle.xcframework/macos-arm64_x86_64"
base="$PWD/.build/macos-direct-updater"
mkdir -p "$base"
testdir=$(mktemp -d "$base/policy-XXXXXX")
trap 'rm -rf "$testdir"' EXIT
xcrun swiftc -warnings-as-errors -target arm64-apple-macos27.0 -D KAT_DIRECT_UPDATES -F "$framework" \
    -Xlinker -rpath -Xlinker "$framework" \
    apps/macos/MacDirectUpdater.swift scripts/validation/MacDirectUpdateReminderTests.swift -o "$testdir/policy-test"
"$testdir/policy-test"
