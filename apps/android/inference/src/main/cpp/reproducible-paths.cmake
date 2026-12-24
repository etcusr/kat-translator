# Do not embed local build hosts in distributed native diagnostics or DWARF.
# Clang's prefix maps preserve source identifiers and relative file names.
get_filename_component(KAT_ANDROID_SOURCE_ROOT "${CMAKE_CURRENT_LIST_DIR}/../../../../../.." REALPATH)
function(kat_android_map_prefix from to)
    if(NOT "${from}" STREQUAL "")
        add_compile_options(
            "$<$<COMPILE_LANGUAGE:C,CXX>:-ffile-prefix-map=${from}=${to}>"
            "$<$<COMPILE_LANGUAGE:C,CXX>:-fmacro-prefix-map=${from}=${to}>")
    endif()
endfunction()
# Apply in directory scope so all vendored targets inherit the options.
if(DEFINED ENV{HOME})
    kat_android_map_prefix("$ENV{HOME}" "build-home")
endif()
if(DEFINED ENV{TMPDIR})
    kat_android_map_prefix("$ENV{TMPDIR}" "build-temp/")
endif()
kat_android_map_prefix("${KAT_ANDROID_SOURCE_ROOT}" "kat-src")
kat_android_map_prefix("${CMAKE_BINARY_DIR}" "kat-build")
