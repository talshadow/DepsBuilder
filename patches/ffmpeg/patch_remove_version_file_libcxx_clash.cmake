# deps-build/patches/ffmpeg/patch_remove_version_file_libcxx_clash.cmake
#
# Called via ExternalProject PATCH_COMMAND with -DFFMPEG_SRC_DIR=<path>, all platforms,
# unconditionally (LibFFmpeg.cmake), next to patch_libopus_no_pkgconfig.cmake/
# patch_zlib_lib_name.cmake.
#
# llvm-mingw-asan: compiling libavfilter/vsrc_gfxcapture_winrt.cpp (the only C++ TU FFmpeg compiles
# on this platform; the WinRT headers for the screen-capture filter are available only in
# llvm-mingw's modern Windows SDK, not in winlibs-mcf GCC) fails with ~20 errors in libc++'s
# <__chrono/duration.h> ("no template named 'ratio'", "__ratio_gcd" undeclared etc.) and "'#pragma
# clang attribute pop' with no matching push". Compiling the file directly confirmed the cause:
# ffbuild/common.mak:45 `IFLAGS := -I. -I$(SRC_LINK)/` is unconditionally added to CPPFLAGS/CXXFLAGS
# FIRST (common.mak:46, :53-54), so `-I.` (the FFmpeg source root) is searched BEFORE the libc++
# system paths. On this (NTFS, case-insensitive) machine the source root contains the file `VERSION`
# (the tarball release marker); `stat` confirms that `VERSION` and `version` have the SAME inode.
# Therefore `#include <version>` (the C++20 feature-test-macros header, transitively included from
# <atomic>/<memory> in vsrc_gfxcapture_winrt.hpp) resolves to FFmpeg's text `VERSION` file
# (the FFmpeg version string) instead of the real libc++ header, and cascades to break
# <ratio>/<limits>/<chrono> further down the #include chain. On mingw-rd (GCC) the same collision
# does not occur NOT because GCC is immune, but because the gfxcapture filter is not enabled there
# (no WinRT headers), so no C++ TU is compiled at all and <version> is included by nobody.
#
# The fix is to delete this file: ffbuild/version.sh (configure-generated) reads VERSION only for
# `version=`, and has its own fallback `test "$version" || version=$revision`, while `$revision`
# itself falls back to `cat RELEASE` (the same FFmpeg version string; RELEASE is a separate inode
# and does not touch the collision: its name matches no C++ std header). The result is identical
# with or without VERSION, so it is safe on ALL platforms (a GCC build would never read it in the
# first place, since no C++ is compiled there), hence the patch is unconditional, like
# libopus/zlib/libvorbis.

if (NOT DEFINED FFMPEG_SRC_DIR)
    message(FATAL_ERROR "patch_remove_version_file_libcxx_clash.cmake: FFMPEG_SRC_DIR not set")
endif ()

set(_version_file "${FFMPEG_SRC_DIR}/VERSION")
if (EXISTS "${_version_file}")
    file(REMOVE "${_version_file}")
    message(
        STATUS
            "patch_remove_version_file_libcxx_clash: removed VERSION (case-insensitive clash with libc++'s <version> header via -I.)"
    )
else ()
    message(STATUS "patch_remove_version_file_libcxx_clash: VERSION already absent — skipping")
endif ()
