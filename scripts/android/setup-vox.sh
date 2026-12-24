#!/bin/bash
# Optional licensed pack. Supply the original files locally before building with -PkatVox=true.
set -euo pipefail
source "$(dirname "$0")/env.sh"
cd "$KAT_ROOT"
# Android stays on the portable ARMv8 backend; Apple retains its own runtime pin.
src="${KAT_VOX_SOURCE:-$KAT_ROOT/Dependencies/vendor/voxnexus-mt-android}"
rev=356d5e133bf24fa831c792bbe7996dfb415f37af
if [[ ! -d "$src" ]]; then
    echo "Missing VoxNexus Android source at $src; prepare v0.1.3 ($rev) or set KAT_VOX_SOURCE." >&2
    exit 1
fi
src="$(cd "$src" && pwd -P)"
# git -C can otherwise walk up into the parent Kat repository.
repo="$(git -C "$src" rev-parse --show-toplevel)"
test "$(cd "$repo" && pwd -P)" = "$src"
test "$(git -C "$src" rev-parse HEAD)" = "$rev"
git -C "$src" diff --quiet HEAD
out="${KAT_ANDROID_VOX_ROOT:-$KAT_ROOT/.build/android-vox}"
cmake -S apps/android/inference/src/main/cpp/vox -B "$out/build" -G Ninja \
  -DCMAKE_TOOLCHAIN_FILE="$ANDROID_HOME/ndk/28.2.13676358/build/cmake/android.toolchain.cmake" \
  -DKAT_VOX_SOURCE="$src" -DANDROID_ABI=arm64-v8a -DANDROID_PLATFORM=android-31 -DANDROID_STL=c++_shared -DCMAKE_BUILD_TYPE=Release
cmake --build "$out/build" --target kat_vox -j 6
python3 - "${1:-Dependencies/build/compact-translation}" "$out" "$src" <<'PY'
from pathlib import Path
import runpy, shutil, sys
catalog = runpy.run_path("scripts/compact-translation.py")
folder = Path(sys.argv[1])
target = Path(sys.argv[2])/"assets/vox"
target.mkdir(parents=True, exist_ok=True)
for name in ("NOTICE", "LICENSE", "GEMMA_TERMS", catalog["VOX"]):
    catalog["verify"](folder/name, name)
    shutil.copyfile(folder/name, target/name)
    catalog["verify"](target/name, name)
shutil.copyfile(Path(sys.argv[3])/"LICENSE", target/"RUNTIME_LICENSE")
PY
mkdir -p "$out/libs/arm64-v8a"
cp "$out/build/libkat_vox.so" "$out/libs/arm64-v8a/"
