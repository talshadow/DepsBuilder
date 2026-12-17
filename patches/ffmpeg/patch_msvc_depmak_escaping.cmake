# deps-build/patches/ffmpeg/patch_msvc_depmak_escaping.cmake
#
# Called via ExternalProject_Add_Step (AFTER configure, BEFORE build) with -DFFMPEG_CONFIG_MAK=<path
# to generated ffbuild/config.mak>.
#
# MSVC-ABI only: config.mak's *DEP rules (CCDEP/CXXDEP/ASDEP/HOSTCCDEP) pipe cl.exe's /showIncludes
# output through `awk '... gsub(/\\/, "/") ...'` to turn backslash paths into forward-slash paths
# for the generated .d file. This awk script is CORRECT as written in config.mak (a properly
# escaped-backslash regex) — but this machine's native Windows GNU Make 4.4.1 collapses ONE level of
# backslash escaping from recipe lines before invoking the child shell (reproduced in an isolated
# minimal Makefile repro: a recipe containing this exact two-backslash gsub arrives at awk with only
# one backslash left - "unterminated string" syntax error; a FOUR-backslash version in the recipe
# correctly round-trips to the needed two-backslash form at awk). Not an FFmpeg bug — the GCC/MinGW
# build's DEPFLAGS='-MM' path (direct compiler dependency generation, no awk involved) never
# exercises this code; only the MSVC /showIncludes fallback does.

if (NOT DEFINED FFMPEG_CONFIG_MAK)
    message(FATAL_ERROR "patch_msvc_depmak_escaping.cmake: FFMPEG_CONFIG_MAK not set")
endif ()
if (NOT EXISTS "${FFMPEG_CONFIG_MAK}")
    message(FATAL_ERROR "patch_msvc_depmak_escaping.cmake: ${FFMPEG_CONFIG_MAK} not found")
endif ()

file(READ "${FFMPEG_CONFIG_MAK}" _content)

# Two literal backslashes (as written by ./configure) -> four literal backslashes (survives this GNU
# Make port's recipe-line un-escaping). string(REPLACE ...) is literal substring matching, not
# regex, so no double-escaping-for-regex concern here.
set(_needle "gsub(/\\\\/, \"/\")")
set(_replacement "gsub(/\\\\\\\\/, \"/\")")

string(FIND "${_content}" "${_replacement}" _already_patched)
if (NOT _already_patched EQUAL -1)
    message(STATUS "patch_msvc_depmak_escaping: already applied — skipping")
    return()
endif ()

string(FIND "${_content}" "${_needle}" _found_at)
if (_found_at EQUAL -1)
    message(
        FATAL_ERROR
            "patch_msvc_depmak_escaping: expected awk gsub pattern not found in ${FFMPEG_CONFIG_MAK}"
    )
endif ()

string(REPLACE "${_needle}" "${_replacement}" _content "${_content}")
file(WRITE "${FFMPEG_CONFIG_MAK}" "${_content}")
message(STATUS "patch_msvc_depmak_escaping: doubled awk backslash-escaping in ${FFMPEG_CONFIG_MAK}")
