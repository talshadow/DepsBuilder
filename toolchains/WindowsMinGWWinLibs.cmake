# deps-build/toolchains/WindowsMinGWWinLibs.cmake
#
# Native Windows build with any MCF-threading MinGW-w64 GCC — WinLibs (default) or a vanilla
# distribution via -GccBinDir (not a cross-compile — CMAKE_SYSTEM_NAME stays the host default).
# Preset mingw-rd; the TREE_ID is derived at configure time from the `gcc -v` banner.

include("${CMAKE_CURRENT_LIST_DIR}/common.cmake")

# NOT guards — this toolchain file runs both on direct preset configuration (compiler not yet set,
# find_program IS NEEDED) and inside ExternalProject sub-builds (Common.cmake _ep_common_cmake_args
# forwards the already-determined -DCMAKE_C_COMPILER/-DCMAKE_CXX_COMPILER from the parent
# configuration into CMAKE_ARGS of every third-party EP). Without the guard find_program ignores the
# value already passed in and searches again for the bare name "gcc"/"g++" on PATH, which hits
# FATAL_ERROR in environments where the process PATH does not contain the toolchain (e.g. some EP
# configure calls).
if (NOT CMAKE_C_COMPILER)
    find_program(CMAKE_C_COMPILER gcc HINTS ENV PATH REQUIRED)
endif ()
if (NOT CMAKE_CXX_COMPILER)
    find_program(CMAKE_CXX_COMPILER g++ HINTS ENV PATH REQUIRED)
endif ()
find_program(CMAKE_RC_COMPILER windres HINTS ENV PATH)

# qtbase_ep (and potentially other EPs) runs its own try_compile during ABI detection
# (CMakeSystem.cmake/CMakeFiles/CMakeScratch/...). A nested try_compile inherits
# CMAKE_TOOLCHAIN_FILE by default and therefore re-runs this file, but does not automatically
# inherit CMAKE_C_COMPILER/CMAKE_CXX_COMPILER from the parent cache -- the NOT guard above sees them
# as "not set" and tries find_program() on the bare name "gcc"/"g++" without the toolchain bin in
# the sub-process PATH. CMAKE_TRY_COMPILE_PLATFORM_VARIABLES is the documented CMake mechanism for
# explicitly forwarding these cache variables into nested try_compile/try_run.
list(APPEND CMAKE_TRY_COMPILE_PLATFORM_VARIABLES CMAKE_C_COMPILER CMAKE_CXX_COMPILER)

# Fail-fast invariant: EXTERNAL_INSTALL_PREFIX is isolated only by _EP_TREE_ID (below) and does NOT
# discriminate the compiler's threading model. Configuring this preset with a POSIX-threading GCC
# would silently mix POSIX and MCF artifacts in one prefix and reproduce the documented MinGW-w64
# double-destruction thread_local bug (.claude/context/boost-asio.md §7).
include("${CMAKE_CURRENT_LIST_DIR}/GccThreadModel.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/GccDistribution.cmake")
execute_process(
    COMMAND "${CMAKE_CXX_COMPILER}" -v
    OUTPUT_VARIABLE _ep_gccv_out
    ERROR_VARIABLE _ep_gccv_err
    RESULT_VARIABLE _ep_gccv_rc)
if (NOT _ep_gccv_rc EQUAL 0)
    message(FATAL_ERROR "mingw-rd: '${CMAKE_CXX_COMPILER} -v' exited with ${_ep_gccv_rc}")
endif ()
ep_parse_gcc_thread_model(_ep_gcc_thread_model "${_ep_gccv_err}${_ep_gccv_out}")
if (NOT _ep_gcc_thread_model STREQUAL "mcf")
    message(
        FATAL_ERROR
            "mingw-rd requires an MCF-threading GCC; found '${CMAKE_CXX_COMPILER}' with threading model '${_ep_gcc_thread_model}'. Activate scripts/env-windows-mingw.ps1 in a CLEAN session."
    )
endif ()
# _EP_GCC_DIST is the single result of the banner analysis: it names the tree and is the DIST token
# of the toolchain id (Common.cmake, _ep_detect_toolchain_id).
ep_gcc_tree_id(_EP_GCC_DIST "${_ep_gccv_err}${_ep_gccv_out}")
set(_EP_TREE_ID "${_EP_GCC_DIST}")
message(
    STATUS
        "[MinGW-WinLibs] TREE_ID=${_EP_TREE_ID} (GCC distribution detected from the banner of '${CMAKE_CXX_COMPILER} -v')"
)
if (_EP_TREE_ID STREQUAL "mingw-gcc-unknown")
    message(
        WARNING
            "mingw-rd: GCC distribution not recognized from the banner of '${CMAKE_CXX_COMPILER} -v' — the third-party tree will be separate (mingw-gcc-unknown)."
    )
endif ()
unset(_ep_gccv_out)
unset(_ep_gccv_err)
unset(_ep_gccv_rc)
unset(_ep_gcc_thread_model)

# Fail-fast invariant: the libstdc++ of this GCC must keep the `_S_atomic` lock policy consistent
# with the lock-free atomic word builtins. Otherwise the inline CAS in
# weak_ptr::lock()/shared_from_this() (_M_add_ref_lock_nothrow) diverges from the mutex-based RMW in
# __gnu_cxx::__exchange_and_add/__atomic_add, and the reference count drifts under contention.
include("${CMAKE_CURRENT_LIST_DIR}/GccLibstdcxxAtomicWord.cmake")
execute_process(
    COMMAND "${CMAKE_COMMAND}" -E echo "#include <bits/c++config.h>"
    COMMAND "${CMAKE_CXX_COMPILER}" -std=c++23 -dM -E -x c++ -
    OUTPUT_VARIABLE _ep_libstdcxx_dm
    ERROR_VARIABLE _ep_libstdcxx_dm_err RESULTS_VARIABLE _ep_libstdcxx_dm_rcs)
foreach (_ep_libstdcxx_dm_rc IN LISTS _ep_libstdcxx_dm_rcs)
    if (NOT _ep_libstdcxx_dm_rc EQUAL 0)
        message(
            FATAL_ERROR
                "mingw-rd: libstdc++ probe '-dM -E' exited with ${_ep_libstdcxx_dm_rc}: ${_ep_libstdcxx_dm_err}"
        )
    endif ()
endforeach ()
ep_libstdcxx_refcount_consistent(_ep_libstdcxx_refcount_ok "${_ep_libstdcxx_dm}")
if (NOT _ep_libstdcxx_refcount_ok)
    string(REGEX MATCH "#define _GLIBCXX_RELEASE ([0-9]+)" _ep_libstdcxx_release_match
                 "${_ep_libstdcxx_dm}")
    message(
        FATAL_ERROR
            "libstdc++ of this GCC (_GLIBCXX_RELEASE=${CMAKE_MATCH_1}) is built with the _S_atomic lock policy but without lock-free atomic word builtins -- weak_ptr::lock()/shared_from_this() are not thread-safe (see doc/reference/build-windows.md)"
    )
endif ()
unset(_ep_libstdcxx_dm)
unset(_ep_libstdcxx_dm_err)
unset(_ep_libstdcxx_dm_rcs)
unset(_ep_libstdcxx_dm_rc)
unset(_ep_libstdcxx_refcount_ok)
unset(_ep_libstdcxx_release_match)

set(_EP_WINDOWS_NATIVE TRUE)
# _EP_AUTOTOOLS_HOST must NOT be set: this is a native build (compiler and host are the same
# x86_64-w64-mingw32), not a cross-compile. Setting _EP_AUTOTOOLS_HOST would switch
# LibICU.cmake/LibLame.cmake/LibFFmpeg.cmake to the two-phase cross branch (--host=...), which is
# not needed here and does not work (there is no native-host EP).
set(CMAKE_CXX_FLAGS_INIT "-D_WIN32_WINNT=0x0A00 -DWINVER=0x0A00 -fstack-protector-strong")
set(CMAKE_C_FLAGS_INIT "-D_WIN32_WINNT=0x0A00 -DWINVER=0x0A00 -fstack-protector-strong")
# --dynamicbase/--high-entropy-va/--nxcompat are NOT added explicitly: verified (objdump -p) — the
# WinLibs GCC 16 ld already enables all three by default (DllCharacteristics 0x160) for all
# .exe/.dll built by this SuperBuild, so an explicit flag would be redundant. -fstack-protector-
# strong, unlike them, is actually DISABLED by default in GCC (verified with `gcc -Q
# --help=common`), so it is passed explicitly.

# lld speeds up linking of the large GUI binary; falls back to the default MinGW linker (ld.bfd) if
# lld is not installed with WinLibs. check_linker_flag() is NOT suitable here (verified): the
# toolchain file runs during CMAKE_DETERMINE_SYSTEM, BEFORE enable_language(CXX) — attempting it
# gives "check_linker_flag: CXX: needs to be enabled before use.". find_program() is safe at this
# stage (it does not need an enabled language) and reflects the actual fact: WinLibs GCC 16.1.0
# ships only ld.bfd.exe/ld.exe, without ld.lld.exe (verified on this machine). PATHS/NO_DEFAULT_PATH
# restrict the search to the bin directory of THIS GCC: the system C:\Program
# Files\LLVM\bin\ld.lld.exe does not know the MinGW CRT startup and gives "undefined symbol:
# WinMain". NO_CACHE — a cached value would survive a PATH change between sessions (WinLibs without
# lld -> WinLibs with lld).
get_filename_component(_ep_mingw_winlibs_bin "${CMAKE_CXX_COMPILER}" DIRECTORY)
find_program(
    _ep_mingw_winlibs_lld ld.lld
    PATHS "${_ep_mingw_winlibs_bin}"
    NO_DEFAULT_PATH NO_CACHE)
if (_ep_mingw_winlibs_lld)
    foreach (_flag_var CMAKE_EXE_LINKER_FLAGS_INIT CMAKE_SHARED_LINKER_FLAGS_INIT
                       CMAKE_MODULE_LINKER_FLAGS_INIT)
        # Guard — without it CACHE INTERNAL accumulates duplicate flags on every reconfigure.
        if (NOT "${${_flag_var}}" MATCHES "-fuse-ld=lld")
            set(${_flag_var}
                "${${_flag_var}} -fuse-ld=lld"
                CACHE INTERNAL "")
        endif ()
    endforeach ()
    unset(_flag_var)
endif ()
unset(_ep_mingw_winlibs_bin)
unset(_ep_mingw_winlibs_lld)

cross_toolchain_no_sysroot()
