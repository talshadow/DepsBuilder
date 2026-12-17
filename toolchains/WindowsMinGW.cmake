# deps-build/toolchains/WindowsMinGW.cmake
#
# Cross-compile Linux → Windows x86_64 via MinGW-w64. Replaces the legacy mingw-w64-x86_64.cmake
# (kept for backwards compat).

include("${CMAKE_CURRENT_LIST_DIR}/common.cmake")

set(CMAKE_SYSTEM_NAME Windows)
set(CMAKE_SYSTEM_PROCESSOR x86_64)

cross_toolchain_find_compiler(x86_64-w64-mingw32 gcc-mingw-w64-x86-64)

set(CMAKE_RC_COMPILER x86_64-w64-mingw32-windres)

set(CMAKE_FIND_ROOT_PATH /usr/x86_64-w64-mingw32)
cross_toolchain_setup_sysroot()

# pkg-config returns host (Linux) paths — disable for cross builds.
set(PKG_CONFIG_EXECUTABLE
    ""
    CACHE FILEPATH "pkg-config disabled for MinGW cross" FORCE)

# Windows 10+ target; POSIX threading via winpthreads.
set(CMAKE_CXX_FLAGS_INIT "-D_WIN32_WINNT=0x0A00 -DWINVER=0x0A00")
set(CMAKE_C_FLAGS_INIT "-D_WIN32_WINNT=0x0A00 -DWINVER=0x0A00")

# Autotools host triple for ExternalProject autotools builds (LAME, FFmpeg, etc.)
set(_EP_AUTOTOOLS_HOST "x86_64-w64-mingw32")
