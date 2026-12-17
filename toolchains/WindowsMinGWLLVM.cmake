# deps-build/toolchains/WindowsMinGWLLVM.cmake
#
# llvm-mingw (Clang/LLD) toolchain; the ASan profile llvm-mingw-asan uses it. Separate
# third-party tree "llvm-mingw" ("llvm-mingw-asan" under EP_ASAN); it does not share artifacts with
# mingw-rd.

include("${CMAKE_CURRENT_LIST_DIR}/common.cmake")

find_program(CMAKE_C_COMPILER clang HINTS ENV PATH REQUIRED)
find_program(CMAKE_CXX_COMPILER clang++ HINTS ENV PATH REQUIRED)
find_program(CMAKE_RC_COMPILER windres HINTS ENV PATH)

set(_EP_WINDOWS_NATIVE TRUE)
# _EP_AUTOTOOLS_HOST must NOT be set: native build, not cross (as in WindowsMinGWWinLibs.cmake).

set(CMAKE_CXX_FLAGS_INIT "-D_WIN32_WINNT=0x0A00 -DWINVER=0x0A00 -fstack-protector-strong")
set(CMAKE_C_FLAGS_INIT "-D_WIN32_WINNT=0x0A00 -DWINVER=0x0A00 -fstack-protector-strong")
# --dynamicbase/--high-entropy-va/--nxcompat are not added explicitly — same as
# WindowsMinGWWinLibs.cmake (verified): already enabled by default.

# lld is the default linker of llvm-mingw (unlike WinLibs GCC, ld.lld.exe is actually bundled here).
foreach (_flag_var CMAKE_EXE_LINKER_FLAGS_INIT CMAKE_SHARED_LINKER_FLAGS_INIT
                   CMAKE_MODULE_LINKER_FLAGS_INIT)
    set(${_flag_var}
        "${${_flag_var}} -fuse-ld=lld"
        CACHE INTERNAL "")
endforeach ()
unset(_flag_var)

cross_toolchain_no_sysroot()
