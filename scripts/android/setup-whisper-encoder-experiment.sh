#!/bin/bash
set -euo pipefail
source "$(dirname "$0")/env.sh"
cd "$KAT_ROOT"
archive="$1"
[ -f "$archive" ]
archive="$(cd "$(dirname "$archive")" && pwd)/$(basename "$archive")"
build=.build/android-media/whisper-kai-experiment-build
cmake -S apps/android/inference/src/main/cpp/whisper -B "$build" -G Ninja \
  -DCMAKE_TOOLCHAIN_FILE="$ANDROID_HOME/ndk/28.2.13676358/build/cmake/android.toolchain.cmake" \
  -DANDROID_ABI=arm64-v8a -DANDROID_PLATFORM=android-31 -DANDROID_STL=c++_shared -DCMAKE_BUILD_TYPE=Release \
  -DKAT_WHISPER_ARM82=ON -DKAT_WHISPER_I8MM=OFF -DKAT_WHISPER_KAI_EXPERIMENT=ON \
  -DKAT_WHISPER_KAI_ARCHIVE="$archive"
cmake --build "$build" --target kat_whisper_kai_arm82 -j 2
out=.build/android-media/whisper-kai-experiment/arm64-v8a
mkdir -p "$out"
cp "$build/libkat_whisper_kai_arm82.so" "$out/"
echo "Experimental debug packaging requires -PkatWhisperEncoderExperiment=true; no release app is modified"
