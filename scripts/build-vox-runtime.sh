#!/bin/bash
# Build the pinned MT fork separately from Index. Requires CMake and Apple SDKs.
set -euo pipefail
cd "$(dirname "$0")/.."
rev=4b240b7379474e3a508ff7e4bd8b8014ec736705
src="${KAT_VOX_SOURCE:-$PWD/Dependencies/vendor/voxnexus-mt.cpp}"
if [[ ! -d "$src" ]]; then
  git clone --no-checkout https://github.com/VoxNexusAI/voxnexus-mt.cpp.git "$src"
  git -C "$src" checkout --detach "$rev"
fi
test "$(git -C "$src" rev-parse HEAD)" = "$rev"
git -C "$src" diff --quiet HEAD
: "${CMAKE:=cmake}"
if (( $# == 0 )); then set -- iphoneos iphonesimulator macosx; fi
for sdk in "$@"; do
  out="${KAT_VOX_RUNTIME_ROOT:-$PWD/Dependencies/build/voxnexus}/$sdk"
  flags=(-DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_DEPLOYMENT_TARGET=18.0 -DCMAKE_TRY_COMPILE_TARGET_TYPE=STATIC_LIBRARY -DCMAKE_XCODE_ATTRIBUTE_CODE_SIGNING_ALLOWED=NO)
  embed_metal=ON
  targets=(voxnexus-mt)
  case "$sdk" in
    iphoneos)
      triple=arm64-apple-ios18.0
      # Keep the device library and its shaders together, separate from older source builds.
      out="$out/precompiled"
      embed_metal=OFF
      flags+=(-DGGML_METAL_TARGET_OS=ios)
      targets=(ggml-metal-lib voxnexus-mt)
      ;;
    iphonesimulator) triple=arm64-apple-ios18.0-simulator ;;
    macosx) triple=arm64-apple-macos14.0; flags=(-DCMAKE_OSX_DEPLOYMENT_TARGET=14.0) ;;
    *) echo "Unsupported SDK $sdk" >&2; exit 1 ;;
  esac
  sdkroot="$(xcrun --sdk "$sdk" --show-sdk-path)"
  # ObjC classes share a process namespace even with an exported-symbols list.
  "$CMAKE" -S "$src" -B "$out" -DCMAKE_OSX_SYSROOT="$sdkroot" "${flags[@]}" \
    -DCMAKE_C_FLAGS=-DGGMLMetalClass=KatVoxMetalClass -DCMAKE_OBJC_FLAGS=-DGGMLMetalClass=KatVoxMetalClass \
    -DCMAKE_BUILD_TYPE=Release -DCMAKE_OSX_ARCHITECTURES=arm64 -DBUILD_SHARED_LIBS=OFF \
    -DGGML_NATIVE=OFF -DGGML_OPENMP=OFF -DGGML_METAL=ON -DGGML_METAL_EMBED_LIBRARY="$embed_metal" \
    -DGGML_BLAS=ON -DGGML_BLAS_VENDOR=Apple -DLLAMA_BUILD_EXAMPLES=OFF -DLLAMA_BUILD_TESTS=OFF \
    -DLLAMA_BUILD_APP=OFF -DLLAMA_BUILD_SERVER=OFF -DLLAMA_CURL=OFF
  "$CMAKE" --build "$out" --config Release -j 6 --target "${targets[@]}"
  if [[ "$sdk" = iphoneos ]]; then
    for shader in default ggml-tensor; do
      test -s "$out/bin/$shader.metallib" || { echo "Missing $shader.metallib (requires Metal toolchain and iOS 26+ SDK)" >&2; exit 1; }
    done
  fi
  libs=("$out/tools/voxnexus-mt/libvoxnexus-mt.a" "$out/src/libllama.a" "$out"/ggml/src/*.a "$out"/ggml/src/ggml-{blas,metal}/*.a)
  name=KatVoxRuntime
  bin="$out/$name"
  if [[ "$sdk" = macosx ]]; then id=@rpath/libKatVoxRuntime.dylib
  else id=@rpath/$name.framework/$name; fi
  printf '%s\n' _kat_vox_load _kat_vox_free _kat_vox_cancel _kat_vox_translate _kat_vox_translate_stream > "$out/exports.txt"
  xcrun --sdk "$sdk" clang++ -isysroot "$sdkroot" -target "$triple" -std=c++17 -O3 -dynamiclib \
    shared/native/VoxRuntime/VoxRuntime.cpp -I"$src/tools/voxnexus-mt" -Wl,-all_load "${libs[@]}" \
    -framework Foundation -framework Metal -framework MetalKit -framework Accelerate \
    -Wl,-exported_symbols_list,"$out/exports.txt" -install_name "$id" -o "$bin"
  nm -gUj "$bin" | sort > "$out/actual.txt"
  sort "$out/exports.txt" | diff -u - "$out/actual.txt"
  if nm "$bin" | grep 'OBJC_CLASS_.*GGMLMetalClass$' > /dev/null; then echo 'Conflicting Objective-C Metal class' >&2; exit 1; fi
  echo "Ready $sdk"
done
