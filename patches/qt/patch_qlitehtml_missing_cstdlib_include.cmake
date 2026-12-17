# deps-build/patches/qt/patch_qlitehtml_missing_cstdlib_include.cmake
#
# Called via ExternalProject PATCH_COMMAND with -DQTTOOLS_SRC_DIR=<path> (qttools_ep).
#
# Upstream bug in Qt 6.12.0: bundled 3rdparty litehtml (src/assistant/qlitehtml) calls
# atoi/atof/strtol/strtod in several files but never includes <cstdlib>. Under MSVC STL/libstdc++
# this works by accident through a transitive include from another header; under libc++ (llvm-mingw)
# there is no transitive include and compilation fails: error: use of undeclared identifier 'atoi'.
#
# Fix: add the missing #include <cstdlib> explicitly to each affected file.

if (NOT DEFINED QTTOOLS_SRC_DIR)
    message(FATAL_ERROR "patch_qlitehtml_missing_cstdlib_include.cmake: QTTOOLS_SRC_DIR not set")
endif ()

set(_litehtml_dir "${QTTOOLS_SRC_DIR}/src/assistant/qlitehtml/src/3rdparty/litehtml/src")

set(_affected_files
    css_selector.cpp
    element.cpp
    el_before_after.cpp
    el_font.cpp
    html_microsyntaxes.cpp
    html_tag.cpp
    render_block.cpp
    table.cpp
    url.cpp)

foreach (_name IN LISTS _affected_files)
    set(_file "${_litehtml_dir}/${_name}")
    if (NOT EXISTS "${_file}")
        message(WARNING "patch_qlitehtml_missing_cstdlib_include: ${_file} not found — skipping")
        continue()
    endif ()

    file(READ "${_file}" _content)
    if (NOT _content MATCHES "#include <cstdlib>")
        string(PREPEND _content "#include <cstdlib>\n")
        file(WRITE "${_file}" "${_content}")
        message(
            STATUS
                "patch_qlitehtml_missing_cstdlib_include: added missing #include <cstdlib> to ${_name}"
        )
    endif ()
endforeach ()
