#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
base=Dependencies/build/sparkle
version=2.11.1
sha=a2117a9371eae8058cee212525e16c0613b553ab068e66e70642e3b0a3ef9628
mkdir -p "$base"
if [[ -d "$base/$version" ]]; then
    (cd "$base/$version"; printf '%s  %s\n' "$sha" upstream.zip | shasum -a 256 -c -)
    test -d "$base/$version/Sparkle.xcframework"
    test -f "$base/$version/Sparkle-LICENSE.txt"
    exit 0
fi
stage=$(mktemp -d "$base/.prepare-XXXXXX")
trap 'rm -rf "$stage"' EXIT
curl --fail --location --proto '=https' --proto-redir '=https' \
    "https://github.com/sparkle-project/Sparkle/releases/download/$version/Sparkle-for-Swift-Package-Manager.zip" -o "$stage/upstream.zip"
(cd "$stage"; printf '%s  %s\n' "$sha" upstream.zip | shasum -a 256 -c -)
ditto -x -k "$stage/upstream.zip" "$stage"
test -d "$stage/Sparkle.xcframework"
test -x "$stage/bin/sign_update"
test -x "$stage/bin/generate_keys"
# Keep the release's original licensing notice (no unchecked external license).
test -f "$stage/LICENSE"
cp "$stage/LICENSE" "$stage/Sparkle-LICENSE.txt"
mv "$stage" "$base/$version"
trap - EXIT

