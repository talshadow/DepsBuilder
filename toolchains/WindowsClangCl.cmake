# deps-build/toolchains/WindowsClangCl.cmake
#
# Native Windows build with clang-cl (LLVM.LLVM, winget) — presets clang-cl-rd and clang-cl-asan.
# clang-cl targets the MSVC ABI (same CRT/STL/.lib format, link.exe-compatible output) and shares
# the third-party tree "msvc" with msvc-rd; the instrumented clang-cl tree is "clang-cl-asan". The
# name comes from ep_compute_tree_id (EpDiscriminators.cmake).

include("${CMAKE_CURRENT_LIST_DIR}/common.cmake")

find_program(CMAKE_C_COMPILER clang-cl HINTS ENV PATH REQUIRED)
find_program(CMAKE_CXX_COMPILER clang-cl HINTS ENV PATH REQUIRED)

# llvm-rc instead of MSVC rc.exe: CMake's cmake_llvm_rc pipeline (clang-cl -E | rc.exe) breaks when
# clang-cl emits GNU-style `# N "file"` line markers instead of the MSVC-style `#line N "file"` that
# rc.exe expects (RC2019 "expected preprocessor command"). llvm-rc is LLVM's own RC compiler and
# reads .rc directly, without this preprocessor step.
find_program(CMAKE_RC_COMPILER llvm-rc HINTS ENV PATH REQUIRED)

set(_EP_WINDOWS_NATIVE TRUE)

# UTF-8 source/output — same intent as WindowsMSVC.cmake.
set(CMAKE_C_FLAGS_INIT "/utf-8")
set(CMAKE_CXX_FLAGS_INIT "/utf-8")

# lld is the default linker of the LLVM.LLVM distribution; cl.exe/link.exe does not understand
# -fuse-ld, while clang-cl accepts it out of the box (it invokes lld-link.exe instead of link.exe).
foreach (_flag_var CMAKE_EXE_LINKER_FLAGS_INIT CMAKE_SHARED_LINKER_FLAGS_INIT
                   CMAKE_MODULE_LINKER_FLAGS_INIT)
    set(${_flag_var}
        "${${_flag_var}} -fuse-ld=lld"
        CACHE INTERNAL "")
endforeach ()
unset(_flag_var)

# Security hardening — same intent as WindowsMSVC.cmake: /DYNAMICBASE stays ALWAYS ENABLED, with NO
# exceptions (even on clang-cl-asan; disabling ASLR is allowed only if it proves necessary after
# export diagnostics).
set(CMAKE_EXE_LINKER_FLAGS_INIT
    "${CMAKE_EXE_LINKER_FLAGS_INIT} /DYNAMICBASE /HIGHENTROPYVA /NXCOMPAT")
set(CMAKE_SHARED_LINKER_FLAGS_INIT
    "${CMAKE_SHARED_LINKER_FLAGS_INIT} /DYNAMICBASE /HIGHENTROPYVA /NXCOMPAT")
set(CMAKE_C_FLAGS_INIT "${CMAKE_C_FLAGS_INIT} /GS")
set(CMAKE_CXX_FLAGS_INIT "${CMAKE_CXX_FLAGS_INIT} /GS")

# MSVC ABI — same dynamic CRT as WindowsMSVC.cmake (set HERE and in WindowsMSVC.cmake, and ONLY
# there).
set(CMAKE_MSVC_RUNTIME_LIBRARY "MultiThreadedDLL")

# LTO for third-party is disabled on the MSVC ABI — same intent as WindowsMSVC.cmake.
set(EP_LTO
    OFF
    CACHE BOOL "Link-Time Optimization for third-party" FORCE)

cross_toolchain_no_sysroot()
