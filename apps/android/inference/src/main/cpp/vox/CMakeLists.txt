cmake_minimum_required(VERSION 3.22)
project(kat_vox LANGUAGES C CXX)
get_filename_component(ROOT "${CMAKE_CURRENT_SOURCE_DIR}/../../../../../../.." ABSOLUTE)
include("${ROOT}/apps/android/inference/src/main/cpp/reproducible-paths.cmake")
set(KAT_VOX_SOURCE "${ROOT}/Dependencies/vendor/voxnexus-mt-android" CACHE PATH "Pinned VoxNexus Android source")
set(SRC "${KAT_VOX_SOURCE}")
set(CMAKE_CXX_STANDARD 17)
set(CMAKE_POSITION_INDEPENDENT_CODE ON)
foreach(opt BUILD_SHARED_LIBS GGML_NATIVE GGML_METAL GGML_VULKAN GGML_OPENMP GGML_BLAS GGML_ACCELERATE
            GGML_BACKEND_DL LLAMA_BUILD_COMMON LLAMA_BUILD_EXAMPLES LLAMA_BUILD_TESTS LLAMA_BUILD_APP
            LLAMA_BUILD_SERVER LLAMA_BUILD_TOOLS LLAMA_CURL)
    set(${opt} OFF CACHE BOOL "" FORCE)
endforeach()
set(GGML_CPU_ARM_ARCH "armv8-a" CACHE STRING "" FORCE)
add_subdirectory("${SRC}" vox-fork EXCLUDE_FROM_ALL)
add_library(kat_vox SHARED vox_jni.cpp "${ROOT}/shared/native/VoxRuntime/VoxRuntime.cpp"
            "${SRC}/tools/voxnexus-mt/voxnexus-mt.cpp")
target_include_directories(kat_vox PRIVATE "${SRC}/tools/voxnexus-mt")
target_link_libraries(kat_vox PRIVATE llama ggml log)
# The Index fork of GGML may be loaded in the same process.
target_link_options(kat_vox PRIVATE "-Wl,--version-script=${CMAKE_CURRENT_SOURCE_DIR}/exports.map" "-Wl,--exclude-libs,ALL")
