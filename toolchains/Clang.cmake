# deps-build/toolchains/Clang.cmake
#
# Native Clang toolchain. Optional: -DCLANG_VERSION=<N> to select a versioned Clang (e.g. 18, 19).
# Optional: -DCLANG_USE_LLD=ON to use lld instead of the default linker.

include("${CMAKE_CURRENT_LIST_DIR}/common.cmake")

set(CMAKE_SYSTEM_NAME Linux)

if (DEFINED CLANG_VERSION AND NOT CLANG_VERSION STREQUAL "")
    find_program(CMAKE_C_COMPILER "clang-${CLANG_VERSION}")
    find_program(CMAKE_CXX_COMPILER "clang++-${CLANG_VERSION}")
    if (NOT CMAKE_C_COMPILER OR NOT CMAKE_CXX_COMPILER)
        message(FATAL_ERROR "\n[Toolchain] clang-${CLANG_VERSION} not found.\n"
                            "Install with: sudo apt install clang-${CLANG_VERSION}\n")
    endif ()
else ()
    find_program(CMAKE_C_COMPILER clang)
    find_program(CMAKE_CXX_COMPILER clang++)
    if (NOT CMAKE_C_COMPILER OR NOT CMAKE_CXX_COMPILER)
        message(
            FATAL_ERROR
                "\n[Toolchain] clang/clang++ not found.\n" "Install with: sudo apt install clang\n"
                "Or specify a version: -DCLANG_VERSION=<N>\n")
    endif ()
endif ()
set(CMAKE_C_COMPILER
    "${CMAKE_C_COMPILER}"
    CACHE FILEPATH "C compiler" FORCE)
set(CMAKE_CXX_COMPILER
    "${CMAKE_CXX_COMPILER}"
    CACHE FILEPATH "C++ compiler" FORCE)

if (CLANG_USE_LLD)
    foreach (_flag_var CMAKE_EXE_LINKER_FLAGS_INIT CMAKE_SHARED_LINKER_FLAGS_INIT
                       CMAKE_MODULE_LINKER_FLAGS_INIT)
        set(${_flag_var}
            "${${_flag_var}} -fuse-ld=lld"
            CACHE INTERNAL "")
    endforeach ()
    unset(_flag_var)
endif ()

cross_toolchain_no_sysroot()
