# deps-build/patches/qt/patch_qlitehtml_missing_exceptions_flag.cmake
#
# Called via ExternalProject PATCH_COMMAND with -DQTTOOLS_SRC_DIR=<path> (qttools_ep).
#
# Bundled 3rdparty litehtml (src/assistant/qlitehtml) uses try/throw (src/encodings.cpp), but its
# own CMakeLists.txt (MSVC branch: add_compile_options(/W4) /permissive- /utf-8) never adds /EHsc.
# On clang-cl-asan (qttools_ep), forwarding /EHsc globally via -DCMAKE_CXX_FLAGS does not reach the
# litehtml target (root cause unknown: the ExternalProject CMAKE_ARGS -> cmake_parse_arguments ->
# ExternalProject.cmake chain drops the "/EHsc" token somewhere between the configure command line
# and the cache value, leaving only "/Zm200"); clang-cl fails with "cannot use 'throw' with
# exceptions disabled". Fix: add /EHsc directly in litehtml's own CMakeLists.txt (the same MSVC
# block that already sets /W4), bypassing the global-flags path entirely.

if (NOT DEFINED QTTOOLS_SRC_DIR)
    message(FATAL_ERROR "patch_qlitehtml_missing_exceptions_flag.cmake: QTTOOLS_SRC_DIR not set")
endif ()

set(_litehtml_cmakelists
    "${QTTOOLS_SRC_DIR}/src/assistant/qlitehtml/src/3rdparty/litehtml/CMakeLists.txt")

if (NOT EXISTS "${_litehtml_cmakelists}")
    message(
        WARNING
            "patch_qlitehtml_missing_exceptions_flag: ${_litehtml_cmakelists} not found — skipping")
    return()
endif ()

file(READ "${_litehtml_cmakelists}" _content)
if (NOT _content MATCHES "add_compile_options\\(/EHsc\\)")
    string(REPLACE "add_compile_options(/permissive- /utf-8)"
                   "add_compile_options(/permissive- /utf-8)\n\tadd_compile_options(/EHsc)"
                   _content "${_content}")
    file(WRITE "${_litehtml_cmakelists}" "${_content}")
    message(
        STATUS
            "patch_qlitehtml_missing_exceptions_flag: added /EHsc to litehtml's own MSVC compile options"
    )
endif ()
