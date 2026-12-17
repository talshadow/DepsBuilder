# deps-build/patches/lame/install_msvc.cmake
#
# Called via ExternalProject_Add INSTALL_COMMAND with -DLAME_SRC_DIR=<source> -DLAME_LIB_DEST=<path>
# -DLAME_INC_DEST=<path>.
#
# Makefile.MSVC (lame's own nmake build) has no install target - copies the static lib
# (output\libmp3lame-static.lib) and the one public header (include\lame.h) into our shared prefix.
#
# ALSO installs a second copy of the lib as mp3lame.lib and the header at lame/lame.h: FFmpeg's own
# ./configure (autotools-style, not our CMake imported target) probes `-lmp3lame` + `#include
# <lame/lame.h>` for --enable-libmp3lame — under --toolchain=msvc it rewrites `-lmp3lame` to exactly
# `mp3lame.lib` (configure's msvc_common_flags: `-l*) echo ${flag#-l}.lib`), and libavcodec's
# libmp3lame.c hardcodes `#include <lame/lame.h>` — neither matches mp3lame-static.lib / flat
# lame.h, so configure's `require "libmp3lame >= 3.98.3" lame/lame.h ... -lmp3lame` link-test fails
# even though the static lib is physically present in the prefix.

foreach (_var LAME_SRC_DIR LAME_LIB_DEST LAME_INC_DEST)
    if (NOT DEFINED ${_var})
        message(FATAL_ERROR "install_msvc.cmake: ${_var} not set")
    endif ()
endforeach ()

file(MAKE_DIRECTORY "${LAME_INC_DEST}/lame")
file(COPY "${LAME_SRC_DIR}/output/libmp3lame-static.lib" DESTINATION "${LAME_LIB_DEST}")
file(RENAME "${LAME_LIB_DEST}/libmp3lame-static.lib" "${LAME_LIB_DEST}/mp3lame-static.lib")
file(COPY_FILE "${LAME_LIB_DEST}/mp3lame-static.lib" "${LAME_LIB_DEST}/mp3lame.lib")
file(COPY "${LAME_SRC_DIR}/include/lame.h" DESTINATION "${LAME_INC_DEST}")
file(COPY_FILE "${LAME_SRC_DIR}/include/lame.h" "${LAME_INC_DEST}/lame/lame.h")

message(STATUS "install_msvc: copied libmp3lame-static.lib + lame.h from ${LAME_SRC_DIR}")
