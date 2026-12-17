set(CMAKE_SYSTEM_NAME Windows)
set(CMAKE_SYSTEM_PROCESSOR x86_64)

set(CMAKE_C_COMPILER x86_64-w64-mingw32-gcc)
set(CMAKE_CXX_COMPILER x86_64-w64-mingw32-g++)
set(CMAKE_RC_COMPILER x86_64-w64-mingw32-windres)
set(CMAKE_AR x86_64-w64-mingw32-ar)
set(CMAKE_RANLIB x86_64-w64-mingw32-ranlib)

# CMAKE_FIND_ROOT_PATH restricts CMake's find_package/find_library to the MinGW sysroot. Do NOT set
# CMAKE_SYSROOT here: the MinGW cross-compiler already has its sysroot configured at build time;
# adding --sysroot overrides it and causes GCC to look for headers at <sysroot>/usr/include/c++
# which doesn't exist, making it fall back to the Linux host /usr/include instead.
set(CMAKE_FIND_ROOT_PATH /usr/x86_64-w64-mingw32)
set(CMAKE_FIND_ROOT_PATH_MODE_PROGRAM NEVER)
set(CMAKE_FIND_ROOT_PATH_MODE_LIBRARY ONLY)
set(CMAKE_FIND_ROOT_PATH_MODE_INCLUDE ONLY)
set(CMAKE_FIND_ROOT_PATH_MODE_PACKAGE ONLY)

# Disable pkg-config: it returns Linux host paths which pollute cross-compiled targets. Any
# FindFoo.cmake that calls find_package(PkgConfig) will get PkgConfig_FOUND=FALSE.
set(PKG_CONFIG_EXECUTABLE
    ""
    CACHE FILEPATH "pkg-config disabled for cross-compilation" FORCE)

# Windows 10+ target; POSIX threading via winpthreads
set(CMAKE_CXX_FLAGS_INIT "-D_WIN32_WINNT=0x0A00 -DWINVER=0x0A00")
set(CMAKE_C_FLAGS_INIT "-D_WIN32_WINNT=0x0A00 -DWINVER=0x0A00")
