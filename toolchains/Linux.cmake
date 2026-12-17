# deps-build/toolchains/Linux.cmake
#
# Native Linux GCC toolchain. Optional: -DLINUX_GCC_VERSION=<N> to select a versioned GCC (e.g. 13,
# 14).

include("${CMAKE_CURRENT_LIST_DIR}/common.cmake")

set(CMAKE_SYSTEM_NAME Linux)

if (DEFINED LINUX_GCC_VERSION AND NOT LINUX_GCC_VERSION STREQUAL "")
    cross_toolchain_find_versioned_native_gcc("${LINUX_GCC_VERSION}" LINUX_GCC_VERSION)
else ()
    find_program(CMAKE_C_COMPILER gcc)
    find_program(CMAKE_CXX_COMPILER g++)
    if (NOT CMAKE_C_COMPILER OR NOT CMAKE_CXX_COMPILER)
        message(
            FATAL_ERROR
                "\n[Toolchain] gcc/g++ not found.\n" "Install with: sudo apt install gcc g++\n"
                "Or specify a version: -DLINUX_GCC_VERSION=<N>\n")
    endif ()
    set(CMAKE_C_COMPILER
        "${CMAKE_C_COMPILER}"
        CACHE FILEPATH "C compiler" FORCE)
    set(CMAKE_CXX_COMPILER
        "${CMAKE_CXX_COMPILER}"
        CACHE FILEPATH "C++ compiler" FORCE)
endif ()

cross_toolchain_no_sysroot()
