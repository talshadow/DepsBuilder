# deps-build/patches/ffmpeg/patch_msvc_config_h_have_unistd.cmake
#
# Called via ExternalProject_Add_Step (AFTER configure, BEFORE build) with -DFFMPEG_CONFIG_H=<path
# to generated config.h>.
#
# MSVC-ABI only: ./configure correctly writes "#define HAVE_UNISTD_H 0" into config.h (MSVC has no
# <unistd.h>). zlib's vendored zconf.h, however, tests this with "#ifdef HAVE_UNISTD_H" (existence,
# not value) at line ~438 — a macro defined to 0 still satisfies #ifdef, so Z_HAVE_UNISTD_H gets set
# and zconf.h unconditionally does "#include <unistd.h>". Under MinGW this is harmless (mingw-w64
# ships its own unistd.h shim), which is why this never surfaced on mingw-rd/ llvm-mingw-asan; MSVC
# has no such header at all, so files that include zlib.h (e.g. libavformat/http.o via zlib's gzip
# support) fail with "fatal error C1083: Cannot open include file: 'unistd.h'" (reproduced on
# msvc-rd). Fix: turn the value-0 #define into an #undef so zconf.h's #ifdef sees it as absent,
# matching configure's actual intent.

if (NOT DEFINED FFMPEG_CONFIG_H)
    message(FATAL_ERROR "patch_msvc_config_h_have_unistd.cmake: FFMPEG_CONFIG_H not set")
endif ()
if (NOT EXISTS "${FFMPEG_CONFIG_H}")
    message(FATAL_ERROR "patch_msvc_config_h_have_unistd.cmake: ${FFMPEG_CONFIG_H} not found")
endif ()

file(READ "${FFMPEG_CONFIG_H}" _content)

set(_needle "#define HAVE_UNISTD_H 0")
set(_replacement "/* #undef HAVE_UNISTD_H */")

string(FIND "${_content}" "${_replacement}" _already_patched)
if (NOT _already_patched EQUAL -1)
    message(STATUS "patch_msvc_config_h_have_unistd: already applied — skipping")
    return()
endif ()

string(FIND "${_content}" "${_needle}" _found_at)
if (_found_at EQUAL -1)
    message(
        FATAL_ERROR
            "patch_msvc_config_h_have_unistd: expected '${_needle}' not found in ${FFMPEG_CONFIG_H}"
    )
endif ()

string(REPLACE "${_needle}" "${_replacement}" _content "${_content}")
file(WRITE "${FFMPEG_CONFIG_H}" "${_content}")
message(STATUS "patch_msvc_config_h_have_unistd: undefined HAVE_UNISTD_H in ${FFMPEG_CONFIG_H}")
