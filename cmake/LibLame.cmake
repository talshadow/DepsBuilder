# deps-build/cmake/LibLame.cmake
#
# Provides: mp3lame::mp3lame (SHARED on all platforms) Options:  LAME_SOURCE = OFF|SYSTEM|AUTO|BUILD
# (default)
#
# Note: LAME's libmp3lame.sym exports lame_init_old which is conditionally compiled (HAVE_MPGLIB).
# The PATCH_COMMAND removes it from the .sym file so the shared-library build succeeds on macOS and
# Windows as well.

ep_lib_source_resolve(LAME _lame_src DEFAULT BUILD)
set(_lame_pinned_version "${LAME_VERSION}")

if (_lame_src STREQUAL "OFF")
    return()
endif ()

# MSVC-ABI: lame's own nmake build (Makefile.MSVC) has no shared-DLL install target we can drive
# unattended (needs a hand-authored .def for full symbol control) — uses the static
# libmp3lame-static.lib instead, installed as mp3lame-static.lib.
if (_EP_ABI_FAMILY STREQUAL "MSVC")
    set(_lame_lib "${EXTERNAL_INSTALL_PREFIX}/lib/mp3lame-static${_EP_STATIC_LIB_SUFFIX}")
else ()
    set(_lame_lib "${EXTERNAL_INSTALL_PREFIX}/lib/${_EP_LIB_PREFIX}mp3lame${_EP_LIB_SUFFIX}")
endif ()
set(_lame_inc "${EXTERNAL_INSTALL_PREFIX}/include")

# STATIC (MSVC) vs SHARED (everyone else) IMPORTED target — same mp3lame::mp3lame name either way,
# consumers (FFmpeg-linking adapters code) don't care which.
#
# _lame_make_target()        — no lame_ep target exists yet (pre-built artifact found in prefix
# before ExternalProject_Add runs); plain imported target, no EP dep. _lame_make_target_from_ep() —
# after ExternalProject_Add(lame_ep ...); registers lame_ep in _EP_BUILD_TARGETS
# (ep_imported_*_from_ep, same pattern as the other deps-build/cmake/*.cmake files) so lame_ep
# becomes a real dependency of the application targets' compile steps (via
# ep_target_add_compile_deps(), deps-build/cmake/Common.cmake), not just a link dep of
# mp3lame::mp3lame.
macro (_lame_make_target)
    if (_EP_ABI_FAMILY STREQUAL "MSVC")
        ep_imported_static_library(mp3lame::mp3lame "${_lame_lib}" "${_lame_inc}")
    else ()
        ep_imported_library(mp3lame::mp3lame "${_lame_lib}" "${_lame_inc}")
    endif ()
endmacro ()

macro (_lame_make_target_from_ep)
    if (_EP_ABI_FAMILY STREQUAL "MSVC")
        ep_imported_static_library_from_ep(mp3lame::mp3lame lame_ep "${_lame_lib}" "${_lame_inc}")
    else ()
        ep_imported_library_from_ep(mp3lame::mp3lame lame_ep "${_lame_lib}" "${_lame_inc}")
    endif ()
endmacro ()

# ---------------------------------------------------------------------------
# SYSTEM — search standard system paths (no EP hints)
# ---------------------------------------------------------------------------
if (_lame_src STREQUAL "SYSTEM")
    find_package(Lame REQUIRED)
    message(STATUS "[LAME] SYSTEM: ${Lame_LIBRARY}")
    return()
endif ()

# ---------------------------------------------------------------------------
# AUTO — search EP prefix first; fall through to BUILD if not found
# ---------------------------------------------------------------------------
ep_prefix_ready(lame ${_lame_pinned_version} _lame_prefix_ready)

if (_lame_src STREQUAL "AUTO" AND _lame_prefix_ready)
    set(Lame_ROOT "${EXTERNAL_INSTALL_PREFIX}")
    find_package(Lame QUIET)
    unset(Lame_ROOT)
    if (Lame_FOUND)
        message(STATUS "[LAME] AUTO: found in EP prefix (${Lame_LIBRARY})")
        return()
    endif ()
endif ()

# ---------------------------------------------------------------------------
# BUILD — skip if artifact already in prefix; otherwise ExternalProject
# ---------------------------------------------------------------------------
if (_lame_src STREQUAL "BUILD" AND _lame_prefix_ready)
    if (EXISTS "${_lame_lib}")
        file(MAKE_DIRECTORY "${_lame_inc}")
        _lame_make_target()
        message(STATUS "[LAME] BUILD: artifact exists in prefix")
        return()
    endif ()
endif ()

message(STATUS "[LAME] Building from source (${LAME_VERSION})")

set(_lame_download_args URL "${LAME_URL}" DOWNLOAD_EXTRACT_TIMESTAMP ON)
ep_source_hash_args(_hash_args lame LAME_SHA256)
list(APPEND _lame_download_args ${_hash_args})

# Install lock + sources lock: PATCH_COMMAND does a read-modify-write of libmp3lame.sym in the
# SHARED EP_SOURCES_DIR/lame.
ep_lock_command(_lame_lock_cmd "${EXTERNAL_INSTALL_PREFIX}/.superbuild.lock" lame_ep)
ep_lock_command(_lame_src_lock_cmd "${EP_SOURCES_DIR}/.sources.lock" lame_ep-patch)
ep_mark_ready_command(_lame_ready_cmd lame ${_lame_pinned_version})

if (_EP_ABI_FAMILY STREQUAL "MSVC")
    # Makefile.MSVC: lame's own nmake build, no ./configure/autotools involved. Static lib only
    # (libmp3lame-static.lib) — no install target, so INSTALL_COMMAND copies it (+ the one public
    # header) into our prefix via deps-build/patches/lame/install_msvc.cmake. MSVCVER=Win64 selects
    # lame's own 64-bit branch (disables the x86-only NASM/.nas assembly optimisations — verified in
    # Makefile.MSVC itself: ASM defaults to NO under MSVCVER=Win64). config.h doesn't have a
    # make-level dependency on config.h in the lib-target chain (only the lame.exe frontend target
    # does), so it's copied explicitly before nmake runs. AddressSanitizer with clang-cl: the
    # compiler and the sanitizer flags go through nmake's CC macro (Makefile.MSVC otherwise uses
    # cl). No argument without a sanitizer.
    set(_lame_nmake_cc_arg "")
    if (_EP_SANITIZER_KIND STREQUAL "clang-cl")
        # 8.3 short name: nmake expands $(CC) unquoted, so "C:/Program Files/LLVM/..." would split.
        ep_windows_short_path(_lame_nmake_cc_exe "${CMAKE_C_COMPILER}")
        ep_join_flags(_lame_nmake_cc "${_lame_nmake_cc_exe}" "${_EP_SANITIZER_FLAGS}")
        set(_lame_nmake_cc_arg "CC=${_lame_nmake_cc}")
        unset(_lame_nmake_cc_exe)
    endif ()
    ExternalProject_Add(
        lame_ep
        ${_lame_download_args}
        SOURCE_DIR "${EP_SOURCES_DIR}/lame"
        UPDATE_COMMAND ""
        PATCH_COMMAND
            ${_lame_src_lock_cmd} ${CMAKE_COMMAND} -DSYM_FILE=<SOURCE_DIR>/include/libmp3lame.sym -P
            "${DEPS_BUILD_DIR}/patches/lame/patch_sym.cmake"
        BUILD_IN_SOURCE TRUE
        CONFIGURE_COMMAND ${CMAKE_COMMAND} -E copy <SOURCE_DIR>/configMS.h <SOURCE_DIR>/config.h
        # MACHINE=/machine:x64 overrides Makefile.MSVC's own hardcoded MACHINE=/machine:I386 (line
        # 102 of the makefile - never updated for Win64; verified: lib.exe LNK1112 "module machine
        # type 'x64' conflicts with target machine type 'x86'" without this). NMAKE command-line
        # macros take precedence over plain "=" assignments in the makefile.
        BUILD_COMMAND nmake /nologo -f Makefile.MSVC MSVCVER=Win64 "MACHINE=/machine:x64"
                      ${_lame_nmake_cc_arg} libmp3lame-static.lib
        INSTALL_COMMAND
            ${_lame_lock_cmd} ${CMAKE_COMMAND} "-DLAME_SRC_DIR=<SOURCE_DIR>"
            "-DLAME_LIB_DEST=${EXTERNAL_INSTALL_PREFIX}/lib" "-DLAME_INC_DEST=${_lame_inc}" -P
            "${DEPS_BUILD_DIR}/patches/lame/install_msvc.cmake" ${_lame_ready_cmd}
        BUILD_BYPRODUCTS "${_lame_lib}"
        LOG_DOWNLOAD ON
        LOG_BUILD ON)
else ()
    set(_lame_configure_env "")
    set(_lame_host_arg "")
    if (_EP_AUTOTOOLS_CROSS)
        set(_lame_configure_env ${CMAKE_COMMAND} -E env CC=${CMAKE_C_COMPILER})
        set(_lame_host_arg --host=${_EP_AUTOTOOLS_HOST})
    elseif (_EP_PLATFORM_WINDOWS AND NOT CMAKE_CROSSCOMPILING)
        # Native MSYS2/Git-for-Windows bash: cmake spawns cmd.exe for EP steps; shell scripts need
        # MSYS2_ARG_CONV_EXCL=* only under _EP_WINDOWS_NATIVE: disables auto-conversion of
        # Windows-style paths in --prefix=C:/... (otherwise it silently becomes /c/...).
        if (_EP_WINDOWS_NATIVE)
            # _EP_WINDOWS_BASH is the 8.3 short name of bash.exe (Common.cmake): reproduced on ICU
            # that the default "C:\Program Files\Git" breaks the SHELL variable of the generated
            # Makefile (space in the path): GNU Make treats "C:/Program" as a command and
            # "Files/..." as an argument. CC=${CMAKE_C_COMPILER}: LAME's ./configure tries compilers
            # in a fixed order gcc -> cc -> cl.exe (never clang automatically); without an explicit
            # CC configure fails with "no acceptable C compiler found" even if clang is physically
            # on PATH (llvm-mingw-asan). The absolute path is safe for mingw-rd (GCC) too: it is the
            # same value configure would find by itself via a bare "gcc" on PATH.
            ep_join_flags(_lame_win_cc "${CMAKE_C_COMPILER}" "${_EP_SANITIZER_FLAGS}")
            set(_lame_configure_env ${CMAKE_COMMAND} -E env MSYS2_ARG_CONV_EXCL=*
                                    "CC=${_lame_win_cc}" ${_EP_WINDOWS_BASH})
        else ()
            set(_lame_configure_env bash)
        endif ()
    endif ()
    # The env is still empty only for a native non-Windows build (Linux/macOS); the cross and Windows
    # branches above set their own env, so the sanitizer env is applied only here.
    if (_EP_AUTOTOOLS_SANITIZER_ENV AND NOT _lame_configure_env)
        set(_lame_configure_env ${CMAKE_COMMAND} -E env ${_EP_AUTOTOOLS_SANITIZER_ENV})
    endif ()

    # SHELL=${_EP_WINDOWS_BASH} under _EP_WINDOWS_NATIVE: GNU Make recursively invokes $(SHELL) for
    # its own Makefile rules and auto-detects SHELL by searching for sh.exe on PATH, finding the
    # default "C:\Program Files\Git\..." (the space breaks the call). Empty outside Windows.
    set(_lame_make_shell_arg "")
    if (_EP_WINDOWS_NATIVE)
        set(_lame_make_shell_arg "SHELL=${_EP_WINDOWS_BASH}")
    endif ()

    ExternalProject_Add(
        lame_ep
        ${_lame_download_args}
        SOURCE_DIR "${EP_SOURCES_DIR}/lame"
        UPDATE_COMMAND ""
        PATCH_COMMAND
            ${_lame_src_lock_cmd} ${CMAKE_COMMAND} -DSYM_FILE=<SOURCE_DIR>/include/libmp3lame.sym
            -DNASM_MAKEFILE_IN=<SOURCE_DIR>/libmp3lame/i386/Makefile.in -P
            "${DEPS_BUILD_DIR}/patches/lame/patch_sym.cmake"
        CONFIGURE_COMMAND
            ${_lame_configure_env} <SOURCE_DIR>/configure --prefix=${EXTERNAL_INSTALL_PREFIX}
            --disable-static --enable-shared --disable-frontend --with-pic ${_lame_host_arg}
        BUILD_COMMAND ${_EP_MAKE_PROGRAM} ${_lame_make_shell_arg} -j${_EP_NPROC}
        INSTALL_COMMAND ${_lame_lock_cmd} ${_EP_MAKE_PROGRAM} ${_lame_make_shell_arg} install
                        ${_lame_ready_cmd}
        BUILD_BYPRODUCTS "${_lame_lib}"
        LOG_DOWNLOAD ON
        LOG_BUILD ON)
    unset(_lame_configure_env)
    unset(_lame_host_arg)
    unset(_lame_make_shell_arg)
endif ()
unset(_lame_nmake_cc_arg)
unset(_lame_nmake_cc)

file(MAKE_DIRECTORY "${_lame_inc}")
_lame_make_target_from_ep()
ep_track_cmake_file(lame_ep "${CMAKE_CURRENT_LIST_FILE}")

unset(_lame_lib)
unset(_lame_inc)
unset(_lame_configure_env)
unset(_lame_host_arg)
unset(_lame_download_args)
unset(_lame_lock_cmd)
unset(_lame_src_lock_cmd)
unset(_lame_ready_cmd)
unset(_lame_make_shell_arg)
unset(_lame_prefix_ready)
unset(_lame_pinned_version)
