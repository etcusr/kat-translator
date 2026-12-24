#!/bin/bash
set -euo pipefail
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
OUT=${KAT_MAC_PUBLIC_NATIVE_ROOT:?Set KAT_MAC_PUBLIC_NATIVE_ROOT to a private .build directory}
OUT="$(python3 - "$ROOT" "$OUT" <<'PYCODE'
from pathlib import Path
import sys
root=Path(sys.argv[1]).resolve()
out=Path(sys.argv[2]).resolve()
if root/'.build' not in out.parents: raise SystemExit('Native output must be under .build/')
print(out)
PYCODE
)"
: "${CMAKE:=cmake}"
: "${KAT_VOX_SOURCE:=$ROOT/Dependencies/vendor/voxnexus-mt.cpp}"

REPO_MAP="-ffile-prefix-map=$ROOT=/KatBuild/source"
HOME_MAP="-ffile-prefix-map=$HOME=/KatBuild/home"
FLAGS="$REPO_MAP $HOME_MAP"
SDK="$(xcrun --sdk macosx --show-sdk-path)"
mkdir -p "$OUT"
common=(-DCMAKE_BUILD_TYPE=Release -DCMAKE_OSX_SYSROOT="$SDK" -DCMAKE_OSX_ARCHITECTURES=arm64 -DBUILD_SHARED_LIBS=OFF -DGGML_METAL=ON -DGGML_METAL_EMBED_LIBRARY=ON -DGGML_BLAS=ON -DGGML_OPENMP=OFF -DGGML_NATIVE=OFF)
llama_flags=(-DLLAMA_BUILD_TESTS=OFF -DLLAMA_BUILD_EXAMPLES=OFF -DLLAMA_BUILD_TOOLS=OFF -DLLAMA_BUILD_APP=OFF -DLLAMA_BUILD_COMMON=OFF -DLLAMA_BUILD_SERVER=OFF -DLLAMA_BUILD_MTMD=OFF -DLLAMA_CURL=OFF)
for engine in whisper llama; do
  src="$ROOT/Dependencies/vendor/$engine.cpp"
  build="$OUT/$engine"
  test -n "$(git -C "$src" rev-parse HEAD)"
  git -C "$src" diff --quiet HEAD
  if [[ "$engine" == whisper ]]; then
    test "$(git -C "$src" rev-parse HEAD)" = 927cfce34f31707e17f2bff35c349632fb9e2c3a
    src="$OUT/whisper-source"
    python3 scripts/prepare-whisper-apple.py "$src"
  else
    test "$(git -C "$src" rev-parse HEAD)" = d81235049384534c167caea52b85a694f6103d14
  fi
  "$CMAKE" -S "$src" -B "$build" "${common[@]}" "${llama_flags[@]}" -DCMAKE_OSX_DEPLOYMENT_TARGET=15.0 -DCMAKE_C_FLAGS="$FLAGS" -DCMAKE_CXX_FLAGS="$FLAGS" -DCMAKE_OBJC_FLAGS="$FLAGS" -DWHISPER_BUILD_TESTS=OFF -DWHISPER_BUILD_EXAMPLES=OFF -DWHISPER_BUILD_SERVER=OFF -DWHISPER_COREML=OFF
  "$CMAKE" --build "$build" -j 4
  LIBS=(); while IFS= read -r lib; do LIBS+=("$lib"); done < <(find "$build/src" "$build/ggml/src" -name '*.a' -type f | sort)
  if [[ "$engine" == whisper ]]; then
    xcrun libtool -static -o "$OUT/libwhisper.a" "${LIBS[@]}"
  else
    xcrun clang++ -target arm64-apple-macos15.0 -std=c++17 -O2 -dynamiclib "$REPO_MAP" "$HOME_MAP" "$ROOT/shared/native/TranslationRuntime/TranslationRuntime.cpp" -I"$src/include" -I"$src/ggml/include" -Wl,-all_load "${LIBS[@]}" -framework Foundation -framework Metal -framework MetalKit -framework Accelerate -Wl,-exported_symbols_list,"$ROOT/shared/native/TranslationRuntime/exports.txt" -install_name @rpath/libTranslationRuntime.dylib -o "$OUT/libTranslationRuntime.dylib"
  fi
done
src="$KAT_VOX_SOURCE"
test "$(git -C "$src" rev-parse HEAD)" = 4b240b7379474e3a508ff7e4bd8b8014ec736705
git -C "$src" diff --quiet HEAD
out="$OUT/vox/macosx"
"$CMAKE" -S "$src" -B "$out" "${common[@]}" -DLLAMA_BUILD_EXAMPLES=OFF -DLLAMA_BUILD_TESTS=OFF -DLLAMA_BUILD_APP=OFF -DLLAMA_BUILD_SERVER=OFF -DLLAMA_CURL=OFF -DLLAMA_BUILD_TOOLS=ON -DLLAMA_BUILD_COMMON=ON -DCMAKE_OSX_DEPLOYMENT_TARGET=14.0 -DGGML_BLAS_VENDOR=Apple -DCMAKE_C_FLAGS="$FLAGS -DGGMLMetalClass=KatVoxMetalClass" -DCMAKE_OBJC_FLAGS="$FLAGS -DGGMLMetalClass=KatVoxMetalClass" -DCMAKE_CXX_FLAGS="$FLAGS"
"$CMAKE" --build "$out" -j 4 --target voxnexus-mt
libs=("$out/tools/voxnexus-mt/libvoxnexus-mt.a" "$out/src/libllama.a" "$out"/ggml/src/*.a "$out"/ggml/src/ggml-{blas,metal}/*.a)
printf '%s\n' _kat_vox_load _kat_vox_free _kat_vox_cancel _kat_vox_translate _kat_vox_translate_stream > "$out/exports.txt"
xcrun --sdk macosx clang++ -isysroot "$SDK" -target arm64-apple-macos14.0 -std=c++17 -O3 -dynamiclib "$REPO_MAP" "$HOME_MAP" shared/native/VoxRuntime/VoxRuntime.cpp -I"$src/tools/voxnexus-mt" -Wl,-all_load "${libs[@]}" -framework Foundation -framework Metal -framework MetalKit -framework Accelerate -Wl,-exported_symbols_list,"$out/exports.txt" -install_name @rpath/libKatVoxRuntime.dylib -o "$out/KatVoxRuntime"
nm -gUj "$out/KatVoxRuntime" | sort > "$out/actual.txt"
sort "$out/exports.txt" | diff -u - "$out/actual.txt"
if nm "$out/KatVoxRuntime" | grep 'OBJC_CLASS_.*GGMLMetalClass$' > /dev/null; then exit 1; fi
src="$ROOT/Dependencies/vendor/omnivoice-mobile"
test "$(git -C "$src" rev-parse HEAD)" = 53e6c2066150802ad3cd4b655b31c696e78e0019
test "$(git -C "$src/ggml" rev-parse HEAD)" = 40e16e4a814f7fe851a0c486fb9e8c722e957830
git -C "$src" apply --reverse --check "$ROOT/shared/native/OmniVoice/mobile-cancel.patch"
tmp="$OUT/omni"
"$CMAKE" -S "$ROOT/shared/native/OmniVoice" -B "$tmp" -DCMAKE_BUILD_TYPE=Release -DCMAKE_OSX_SYSROOT="$SDK" -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=14.0 -DCMAKE_C_FLAGS="$FLAGS" -DCMAKE_CXX_FLAGS="$FLAGS" -DCMAKE_OBJC_FLAGS="$FLAGS"
"$CMAKE" --build "$tmp" -j 4 --target OmniVoiceRuntime
framework="$tmp/OmniVoiceRuntime.framework"
contents="$framework/Versions/A"
mkdir -p "$contents/Headers" "$contents/Modules"
cp "$src/src/omnivoice.h" "$contents/Headers/omnivoice.h"
printf 'framework module OmniVoiceRuntime { umbrella header "omnivoice.h" export * }\n' > "$contents/Modules/module.modulemap"
[ -e "$framework/Headers" ] || ln -s Versions/Current/Headers "$framework/Headers"
[ -e "$framework/Modules" ] || ln -s Versions/Current/Modules "$framework/Modules"
install_name_tool -id @rpath/OmniVoiceRuntime.framework/OmniVoiceRuntime "$framework/OmniVoiceRuntime"
test ! -e "$OUT/OmniVoiceRuntime.xcframework" || { echo "Use a fresh output directory for the public OmniVoice framework" >&2; exit 1; }
xcodebuild -create-xcframework -framework "$framework" -output "$OUT/OmniVoiceRuntime.xcframework"
python3 - "$OUT" <<'PY'
import os,sys
from pathlib import Path
r=Path(sys.argv[1])
for p in (r/'libwhisper.a',r/'libTranslationRuntime.dylib',r/'vox/macosx/KatVoxRuntime',r/'OmniVoiceRuntime.xcframework/macos-arm64/OmniVoiceRuntime.framework/Versions/A/OmniVoiceRuntime'):
 raw=p.read_bytes()
 if os.fsencode(os.environ['HOME'])+b'/' in raw: raise SystemExit('Home path remained in '+p.name)
 print('No host-home path:',p.name)
PY
