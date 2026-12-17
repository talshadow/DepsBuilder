# deps-build/patches/ffmpeg/patch_zlib_lib_name.cmake
#
# Called via ExternalProject PATCH_COMMAND with -DFFMPEG_SRC_DIR=<path>, all platforms,
# unconditionally (LibFFmpeg.cmake), next to patch_libopus_no_pkgconfig.cmake.
#
# As with libopus (patch_libopus_no_pkgconfig.cmake), there is no pkg-config/pkgconf binary on this
# machine, so configure:6842 `check_pkg_config zlib zlib "zlib.h" zlibVersion` always fails softly
# (unlike require_pkg_config, which does a hard die; here the OR fallback is already written
# upstream). The fallback `check_lib zlib zlib.h zlibVersion -lz` (configure:6843) looks for a
# library named `-lz` (Unix convention, `libz.a`/`libz.so`), while our zlib_ep (LibZlib.cmake)
# installs `libzlib.dll.a` on MinGW (the upstream zlib CMakeLists.txt deliberately does NOT rename
# the target to "z" on Windows, unlike the Unix build), so `-lz` is not resolved by the linker and
# detection ends with "zlib requested but not found" despite a really installed and working library.
#
# The fix is targeted: replace `-lz` with `-lzlib` in the fallback `check_lib` call; the pkg-config
# call itself stays (harmless, fails softly and does not interfere), and no new configure flag is
# needed: `-I<prefix>/include`/`-L<prefix>/lib` are already present for other code in
# LibFFmpeg.cmake.
#
# Coexists with patch_libopus_no_pkgconfig.cmake on the same configure (different lines, no overlap)
# and with patch_windows_response_files.cmake (mingw-rd only); all are idempotent; the order among
# the COMMANDs in PATCH_COMMAND does not matter (independent regions of the file).

if (NOT DEFINED FFMPEG_SRC_DIR)
    message(FATAL_ERROR "patch_zlib_lib_name.cmake: FFMPEG_SRC_DIR not set")
endif ()

set(_configure "${FFMPEG_SRC_DIR}/configure")
if (NOT EXISTS "${_configure}")
    message(FATAL_ERROR "patch_zlib_lib_name.cmake: ${_configure} not found")
endif ()

file(READ "${_configure}" _content)

# Idempotency: the patched form is already present, nothing to do.
set(_patched "check_lib zlib   zlib.h      zlibVersion    -lzlib; }")
string(FIND "${_content}" "${_patched}" _already_patched)
if (NOT _already_patched EQUAL -1)
    message(STATUS "patch_zlib_lib_name: already applied — skipping")
    return()
endif ()

set(_needle "check_lib zlib   zlib.h      zlibVersion    -lz; }")
string(FIND "${_content}" "${_needle}" _found)
if (_found EQUAL -1)
    message(
        FATAL_ERROR
            "patch_zlib_lib_name: expected 'check_lib zlib zlib.h zlibVersion -lz; }' pattern not found in ${_configure} — FFmpeg version bumped, re-verify configure:~6843"
    )
endif ()

string(REPLACE "${_needle}" "${_patched}" _content "${_content}")

# file(WRITE) without HEX/NEWLINE does not translate LF->CRLF (the same pattern with which
# patch_windows_response_files.cmake/patch_libopus_no_pkgconfig.cmake already write this configure).
file(WRITE "${_configure}" "${_content}")
message(
    STATUS
        "patch_zlib_lib_name: zlib detection fallback switched to -lzlib (matches our EP output name)"
)
