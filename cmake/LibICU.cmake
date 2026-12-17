# deps-build/cmake/LibICU.cmake
#
# Provides: ICU::uc ICU::i18n ICU::data (SHARED IMPORTED) Options:  ICU_SOURCE = OFF|SYSTEM|AUTO
# (default)|BUILD
#
# Cross-compile: ICU requires a native host build first (--with-cross-build). The native ICU is
# built as icu_native_ep (STATIC, tools-only), then the cross build (icu_ep) produces SHARED target
# libraries. GCC ≥15 cross toolchain: _GLIBCXX_USE_FLOAT128 guard applied via -include.

ep_lib_source_resolve(ICU _icu_src DEFAULT AUTO)
# IMPORTANT: the pinned version is captured BEFORE the first find_package(ICU below - find_package()
# overwrites ICU_VERSION in the current scope (the system ICUConfig.cmake / FindICU.cmake module),
# so a later set() would silently take the version of the FOUND ICU instead of the pinned one
# (deps-build/cmake/Versions.cmake).
set(_icu_pinned_version "${ICU_VERSION}")

if (_icu_src STREQUAL "OFF")
    return()
endif ()

# Only the i18n/data stems differ (short vs long); the prefix/suffix follow _EP_LIB_* for every
# platform (macOS .dylib behaviour is preserved automatically — _EP_PLATFORM_WINDOWS is FALSE there,
# so _EP_LIB_SUFFIX resolves to CMAKE_SHARED_LIBRARY_SUFFIX=".dylib").
if (_EP_PLATFORM_WINDOWS)
    # ICU on Windows (both MinGW and MSVC ABI) uses short names: icuin (i18n), icudt (data), icuuc
    set(_icu_i18n_stem "icuin")
    set(_icu_data_stem "icudt")
else ()
    set(_icu_i18n_stem "icui18n")
    set(_icu_data_stem "icudata")
endif ()
set(_icu_uc_lib "${EXTERNAL_INSTALL_PREFIX}/lib/${_EP_LIB_PREFIX}icuuc${_EP_LIB_SUFFIX}")
set(_icu_i18n_lib
    "${EXTERNAL_INSTALL_PREFIX}/lib/${_EP_LIB_PREFIX}${_icu_i18n_stem}${_EP_LIB_SUFFIX}")
set(_icu_data_lib
    "${EXTERNAL_INSTALL_PREFIX}/lib/${_EP_LIB_PREFIX}${_icu_data_stem}${_EP_LIB_SUFFIX}")
unset(_icu_i18n_stem)
unset(_icu_data_stem)
set(_icu_inc "${EXTERNAL_INSTALL_PREFIX}/include")

macro (_icu_make_targets _ep_target)
    file(MAKE_DIRECTORY "${_icu_inc}")
    foreach (_icu_comp uc i18n data)
        set(_icu_lib_var "_icu_${_icu_comp}_lib")
        add_library(ICU::${_icu_comp} SHARED IMPORTED GLOBAL)
        set_target_properties(
            ICU::${_icu_comp}
            PROPERTIES IMPORTED_LOCATION "${${_icu_lib_var}}"
                       INTERFACE_INCLUDE_DIRECTORIES "${_icu_inc}"
                       INTERFACE_SYSTEM_INCLUDE_DIRECTORIES "${_icu_inc}")
        if (CMAKE_SYSTEM_NAME STREQUAL "Windows")
            set_target_properties(ICU::${_icu_comp} PROPERTIES IMPORTED_IMPLIB "${${_icu_lib_var}}")
        endif ()
        if (NOT "${_ep_target}" STREQUAL "")
            add_dependencies(ICU::${_icu_comp} ${_ep_target})
        endif ()
    endforeach ()
endmacro ()

if (_icu_src STREQUAL "SYSTEM")
    if (APPLE AND NOT ICU_ROOT)
        # Homebrew ICU4C is keg-only (not linked into /opt/homebrew). Locate it automatically so
        # that callers do not need to pass ICU_ROOT explicitly on macOS.
        find_program(_icu_brew brew HINTS /opt/homebrew/bin /usr/local/bin)
        if (_icu_brew)
            foreach (_icu_formula IN ITEMS icu4c icu4c@76 icu4c@75 icu4c@74)
                execute_process(
                    COMMAND "${_icu_brew}" --prefix "${_icu_formula}"
                    OUTPUT_VARIABLE _icu_brew_prefix
                    OUTPUT_STRIP_TRAILING_WHITESPACE ERROR_QUIET
                    RESULT_VARIABLE _icu_brew_rc)
                if (_icu_brew_rc EQUAL 0 AND EXISTS "${_icu_brew_prefix}")
                    set(ICU_ROOT "${_icu_brew_prefix}")
                    message(STATUS "[ICU] SYSTEM: Homebrew keg detected at ${ICU_ROOT}")
                    break()
                endif ()
            endforeach ()
            unset(_icu_brew_prefix)
            unset(_icu_brew_rc)
            unset(_icu_formula)
        endif ()
        unset(_icu_brew)
    endif ()
    find_package(ICU REQUIRED COMPONENTS uc i18n data)
    return()
endif ()

ep_prefix_ready(icu ${_icu_pinned_version} _icu_prefix_ready)

# A ready prefix is reused for AUTO and BUILD alike; the system fallback below is AUTO only.
if (_icu_prefix_ready)
    find_package(ICU QUIET HINTS ${_EP_HINT_DIRS} NO_DEFAULT_PATH COMPONENTS uc i18n data)
    if (ICU_FOUND)
        message(STATUS "[ICU] ${_icu_src}: found in EP prefix (${ICU_VERSION})")
        return()
    endif ()
    if (EXISTS "${_icu_uc_lib}")
        _icu_make_targets("")
        message(STATUS "[ICU] ${_icu_src}: found shared artifacts")
        return()
    endif ()
endif ()

if (_icu_src STREQUAL "AUTO")
    # System fallback - see LibOpenSSL.cmake for the full rationale (the same pair of conditions: no
    # marker needed, no EP declared; the untrusted-prefix sentinel - without the NOT
    # _icu_prefix_ready conjunct - blocks the system probe if OUR prefix holds headers of this same
    # dependency and the reuse above did not happen).
    if (EXISTS "${_icu_inc}/unicode/uvernum.h")
        message(STATUS "[ICU] Prefix contains headers that failed reuse - "
                       "system probe skipped, dependency will be built from source")
    elseif (NOT (CMAKE_CROSSCOMPILING AND CMAKE_SYSTEM_NAME STREQUAL "Windows"))
        ep_forget_prefix_cache_vars("^ICU_")
        ep_find_system(ICU QUIET COMPONENTS uc i18n data)
        if (ICU_FOUND)
            message(STATUS "[ICU] AUTO: found system (${ICU_VERSION})")
            return()
        endif ()
    endif ()
endif ()

message(STATUS "[ICU] Building from source (${ICU_VERSION})")

set(_icu_download_args URL "${ICU_URL}" DOWNLOAD_EXTRACT_TIMESTAMP ON)
ep_source_hash_args(_hash_args icu ICU_SHA256)
list(APPEND _icu_download_args ${_hash_args})

# Native host build: STATIC (tools-only, not distributed)
set(_icu_native_configure_flags --enable-static --disable-shared --disable-samples --disable-tests
                                --with-data-packaging=static)

# Target build: SHARED. Data packaging must be "library" (a shared icudt object), not "static": with
# --enable-shared + --with-data-packaging=static, pkgdata puts all resources (including brkitr word-
# break tables) into a static libicudt.a that nothing links against, while the shared icudt DLL that
# ICU::data (SHARED IMPORTED) actually loads at runtime ships empty -- ucasemap_utf8ToTitle() then
# fails with U_MISSING_RESOURCE_ERROR. Confirmed empirically: existing mingw-llvm install had a 33MB
# libicudt.a (real data) next to a ~64KB icudt78.dll (no data).
set(_icu_target_configure_flags --disable-static --enable-shared --disable-samples --disable-tests
                                --with-data-packaging=library)

# Install lock - only icu_ep (installs into the SHARED EXTERNAL_INSTALL_PREFIX); icu_native_ep is
# NOT locked - it installs into the private CMAKE_BINARY_DIR/_icu_native_install and does not touch
# the shared prefix.
ep_lock_command(_icu_lock_cmd "${EXTERNAL_INSTALL_PREFIX}/.superbuild.lock" icu_ep)
ep_mark_ready_command(_icu_ready_cmd icu ${_icu_pinned_version})

if (_EP_WINDOWS_NATIVE AND _EP_ABI_FAMILY STREQUAL "MINGW")
    # Native Windows build (WinLibs GCC): a single phase, without --host=/--with-cross-build - the
    # compiler and host are the same x86_64-w64-mingw32, icu_native_ep is not needed. cmake spawns
    # cmd.exe for EP steps, so configure (a sh script) is run via Git-for-Windows bash.
    #
    # Reproduced and fixed: calling `bash <SOURCE_DIR>/source/configure`, where <SOURCE_DIR> is an
    # absolute Windows path with a drive letter (C:/...), breaks autoconf's own search for auxiliary
    # files ("configure: error: cannot find required auxiliary files: install-sh config.guess
    # config.sub") - NOT because of MSYS2_ARG_CONV_EXCL (reproduced without it too), but because
    # autoconf derives srcdir/aux-dir from `$0`, and a string with a colon after the drive letter
    # breaks this logic. Fix: BUILD_IN_SOURCE + the RELATIVE path "source/configure" (no drive) -
    # verified manually (bash source/configure ... with CWD=source root) - works. Second finding:
    # recursive `make` rules (e.g. `Makefile: ...; $(SHELL) ./config.status`, common/Makefile) use
    # GNU Make's OWN built-in `$(SHELL)` value (not what configure itself was run with) - Make
    # auto-detects it by looking for sh.exe on PATH and finds "C:/Program Files/Git/usr/bin/sh.exe"
    # (the space breaks the call: "C:/Program" as the command, "Files/..." as an argument, Error
    # 127). Fix: `SHELL=${_EP_WINDOWS_BASH}` as a command-line make variable (highest priority in
    # GNU Make) on BUILD/INSTALL, not only on CONFIGURE.
    #
    # Third finding: source/config/mh-mingw64 calls `$(shell uname -o)` while PARSING the Makefile,
    # and the recursive rule config/icucross.mk uses `echo rebuilding ...` as a recipe command. Both
    # are "simple" commands without shell metacharacters, and GNU Make (Windows port) BYPASSES
    # SHELL= entirely for such commands, calling CreateProcess() directly with a lookup on the PATH
    # of its own process (SHELL= affects only commands that Make itself deems to need a shell).
    # Reproduced in isolation (a test Makefile with `$(shell uname -o)` + an echo recipe, the same
    # make.exe SHELL=...): with Git\usr\bin (where uname.exe/echo.exe live) on the process PATH -
    # works; without it - the identical error from the real log ("CreateProcess(NULL, uname -o, ...)
    # failed" / "CreateProcess(NULL, echo ..., ...) failed", "make (e=2)"). In an IDE build step the
    # PATH of the make.exe process is not guaranteed to contain Git\usr\bin (unlike the configure
    # step, where find_program() sees the CMake process PATH) - fix: explicitly add
    # _EP_WINDOWS_GIT_USR_BIN to PATH via `cmake -E env --modify PATH=path_list_prepend:...` (NOT a
    # manual string "PATH=X;$ENV{PATH}" - ExternalProject_Add COMMAND splits such a string on `;`
    # before the build script is generated, see LibBoost.cmake). CC/CXX pinning: source/configure
    # searches for the compiler itself (cc -> clang -> gcc); the system C:\Program
    # Files\LLVM\bin\clang.exe (MSVC target, for the project's clang-tidy/clang-format) on PATH
    # takes precedence over WinLibs GCC unless CC/CXX are set explicitly - configure fails with
    # "link.exe is not a valid linker".
    #
    # Fourth finding: icupkg.exe (run by `make` itself during the data step via git-bash SHELL=)
    # does not start - api-ms-win-crt-string-l1-1-0.dll is missing (and at least one more forwarder
    # further down the chain). This is an ApiSet forwarder without a physical backing file: the
    # native Windows loader resolves it via the ApiSet Schema without PATH, but the MSYS/git-bash
    # runtime does NOT scan PATH for such stubs - it looks only in the .exe's own directory.
    # Physical copies live in `%SystemRoot%\System32\downlevel`. Fix: a separate BUILD_COMMAND step
    # (CopyApiSetForwarders.cmake) that copies them into <SOURCE_DIR>/bin BEFORE the main `make`:
    # file(COPY ... DESTINATION) creates bin/ itself, so the "tools first, then data" order within
    # one `make` call does not matter - the DLLs are already in place before make even starts, and
    # autotools puts its own .exe files there without a name conflict.
    #
    # Fifth finding (root-caused and VERIFIED by direct reproduction, including direct CreateProcess
    # execution of icupkg.exe with a controlled PATH, BYPASSING bash): the hypothesis "ICU needs
    # POSIX LD_LIBRARY_PATH -> move it to PATH" was NOT confirmed - PATH (neither the
    # ../lib:../stubdata:../tools/ctestfw entries from icudefs.mk/$(INVOKE), nor absolute paths, nor
    # via export, nor via a prefix assignment "VAR=... cmd") does NOT affect the search for
    # dependent DLLs when running `../bin/icupkg` THROUGH git-bash SHELL= (unlike direct
    # CreateProcess, where PATH works normally). The real mechanism is THE SAME as documented above
    # for ApiSet forwarders (CopyApiSetForwarders.cmake): when running a native (non-MSYS) PE exe,
    # the MSYS/git-bash runtime resolves dependent DLLs ONLY in the .exe's own directory, NOT via
    # PATH. For icupkg.exe this means physical copies are needed in <SOURCE_DIR>/bin (where
    # icupkg.exe itself lives): the just-built ICU shared libs (icuuc78.dll/icuin78.dll/icutu78.dll
    # - <SOURCE_DIR>/lib), the bootstrap stub icudt78.dll (~46KB, no real data - icuuc78.dll is
    # linked against exactly it at this stage, the real icudt78.dll is packed by pkgdata later;
    # located in <SOURCE_DIR>/stubdata) and the toolchain runtime DLLs
    # (libstdc++-6.dll/libgcc_s_seh-1.dll/libwinpthread-1.dll). Chicken-and-egg problem: ICU's own
    # DLLs appear only DURING the same `make`, and the data step (where icupkg runs) comes LATER
    # than common/i18n/stubdata in the same call - a single BUILD_COMMAND step "copy BEFORE make"
    # (as for the ApiSet forwarders, which are static) is not enough here. Fix: a TWO-PHASE `make` -
    # the first pass (via RunAllowFailure.cmake) deliberately fails at the data step but manages to
    # build common/i18n/stubdata/tools; right after it CopyIcuBuiltRuntime.cmake copies the
    # just-built DLLs into <SOURCE_DIR>/bin; the second `make` pass (no longer forgiving errors)
    # resolves icupkg.exe and completes data/install. The toolchain runtime (static, independent of
    # build progress) is copied by one plain `cmake -E copy_if_different` BEFORE the first pass.
    get_filename_component(_icu_toolchain_bin "${CMAKE_CXX_COMPILER}" DIRECTORY)
    # llvm-mingw (llvm-mingw-asan) does not ship GCC-style libstdc++-6.dll/libgcc_s_seh-1.dll - it
    # has libc++.dll/libunwind.dll instead. Only the runtime DLLs that actually exist in the
    # toolchain bin/ are taken.
    set(_icu_toolchain_runtime_candidates
        "${_icu_toolchain_bin}/libstdc++-6.dll" "${_icu_toolchain_bin}/libgcc_s_seh-1.dll"
        "${_icu_toolchain_bin}/libwinpthread-1.dll" "${_icu_toolchain_bin}/libc++.dll"
        "${_icu_toolchain_bin}/libunwind.dll")
    set(_icu_toolchain_runtime_dlls "")
    foreach (_icu_rt_dll IN LISTS _icu_toolchain_runtime_candidates)
        if (EXISTS "${_icu_rt_dll}")
            list(APPEND _icu_toolchain_runtime_dlls "${_icu_rt_dll}")
        endif ()
    endforeach ()
    unset(_icu_rt_dll)
    unset(_icu_toolchain_runtime_candidates)
    # AR/RANLIB (reproduced): ICU-configure looks for "ar" only via $PATH (an autoconf
    # AC_CHECK_TOOL-like block in source/configure), and if it is not found at CONFIGURE_COMMAND
    # time, it silently falls back to AR=false/RANLIB=: (icudefs.mk) instead of an explicit
    # configure error; this shows up only later, in the make step ("Error generating library file.
    # Failed command: false r ..."). CC/CXX below are already passed by explicit path - AR/RANLIB
    # likewise, using the CMAKE_AR and CMAKE_RANLIB values of the same toolchain (names differ
    # between distributions: WinLibs has no x86_64-w64-mingw32-ar.exe). Backslashes from
    # %SystemRoot% give "Syntax error in cmake code" in the generated EP script.
    file(TO_CMAKE_PATH "$ENV{SystemRoot}" _icu_system_root)
    set(_icu_make_cmd
        ${CMAKE_COMMAND}
        -E
        env
        --modify
        "PATH=path_list_prepend:${_EP_WINDOWS_GIT_USR_BIN}"
        --modify
        "PATH=path_list_prepend:${_icu_toolchain_bin}"
        ${_EP_MAKE_PROGRAM}
        SHELL=${_EP_WINDOWS_BASH}
        -j${_EP_NPROC})
    # Sanitizer flags ride on CC/CXX (empty when no sanitizer: values equal the plain compilers).
    ep_join_flags(_icu_mingw_cc "${CMAKE_C_COMPILER}" "${_EP_SANITIZER_FLAGS}")
    ep_join_flags(_icu_mingw_cxx "${CMAKE_CXX_COMPILER}" "${_EP_SANITIZER_FLAGS}")
    ExternalProject_Add(
        icu_ep
        ${_icu_download_args}
        UPDATE_COMMAND ""
        BUILD_IN_SOURCE TRUE
        CONFIGURE_COMMAND
            ${CMAKE_COMMAND} -E env "CC=${_icu_mingw_cc}" "CXX=${_icu_mingw_cxx}" AR=${CMAKE_AR}
            RANLIB=${CMAKE_RANLIB} ${_EP_WINDOWS_BASH} source/configure
            --prefix=${EXTERNAL_INSTALL_PREFIX} ${_icu_target_configure_flags}
        BUILD_COMMAND
        COMMAND
            ${CMAKE_COMMAND} "-DEP_ICU_FORWARDER_SRC_DIR=${_icu_system_root}/System32/downlevel"
            "-DEP_ICU_FORWARDER_DEST_DIR=<SOURCE_DIR>/bin" -P
            "${CMAKE_CURRENT_LIST_DIR}/CopyApiSetForwarders.cmake"
        COMMAND ${CMAKE_COMMAND} -E copy_if_different ${_icu_toolchain_runtime_dlls}
                <SOURCE_DIR>/bin
        COMMAND ${CMAKE_COMMAND} "-DEP_RUN_ARGS=${_icu_make_cmd}" -P
                "${CMAKE_CURRENT_LIST_DIR}/RunAllowFailure.cmake"
        COMMAND
            ${CMAKE_COMMAND} "-DEP_ICU_RUNTIME_SOURCE_DIR=<SOURCE_DIR>"
            "-DEP_ICU_RUNTIME_DEST_DIR=<SOURCE_DIR>/bin" -P
            "${CMAKE_CURRENT_LIST_DIR}/CopyIcuBuiltRuntime.cmake"
        COMMAND ${_icu_make_cmd}
        INSTALL_COMMAND ${_icu_lock_cmd} ${_icu_make_cmd} install ${_icu_ready_cmd}
        BUILD_BYPRODUCTS "${_icu_uc_lib}" "${_icu_i18n_lib}" "${_icu_data_lib}"
        LOG_DOWNLOAD ON
        LOG_BUILD ON)
elseif (_EP_WINDOWS_NATIVE AND _EP_ABI_FAMILY STREQUAL "MSVC")
    # Official prebuilt binary - ICU's own build system has no MSVC path in this SuperBuild (needs
    # Visual Studio project files we don't generate); verified - icu4c-78.3-Win64-MSVC2022.zip
    # layout is include/ + lib64/ (icuuc.lib/icuin.lib/icudt.lib, matching the short-name stems
    # already used above) + bin64/ (icuuc78.dll etc.).
    set(_icu_msvc_download_args URL "${ICU_WIN64_MSVC_URL}" DOWNLOAD_EXTRACT_TIMESTAMP ON)
    ep_source_hash_args(_hash_args icu_msvc ICU_WIN64_MSVC_SHA256)
    list(APPEND _icu_msvc_download_args ${_hash_args})
    set(_icu_msvc_install_cmd
        ${_icu_lock_cmd} ${CMAKE_COMMAND} "-DICU_SRC_DIR=<SOURCE_DIR>"
        "-DICU_INSTALL_PREFIX=${EXTERNAL_INSTALL_PREFIX}" -P
        "${DEPS_BUILD_DIR}/patches/icu/install_msvc_prebuilt.cmake")
    if (EP_HARDEN_ASAN_DLLS)
        # icudt*.dll ASLR/ASan address-space collision; the same generic harden step as in
        # qtbase_ep/addon modules/ffmpeg_ep/openssl_ep (LibQt.cmake/LibFFmpeg.cmake/
        # LibOpenSSL.cmake), the same .superbuild.lock - a second COMMAND in the same
        # INSTALL_COMMAND needs its own lock prefix (ep_lock_command locks only the FIRST command of
        # the list).
        ep_harden_asan_dynamicbase_command(_icu_harden_cmd icu_ep-harden)
        list(APPEND _icu_msvc_install_cmd COMMAND ${_icu_harden_cmd})
    endif ()
    list(APPEND _icu_msvc_install_cmd ${_icu_ready_cmd})
    ExternalProject_Add(
        icu_ep
        ${_icu_msvc_download_args}
        UPDATE_COMMAND ""
        CONFIGURE_COMMAND ""
        BUILD_COMMAND ""
        INSTALL_COMMAND ${_icu_msvc_install_cmd}
        BUILD_BYPRODUCTS "${_icu_uc_lib}" "${_icu_i18n_lib}" "${_icu_data_lib}"
        LOG_DOWNLOAD ON)
    unset(_icu_msvc_download_args)
    unset(_icu_msvc_install_cmd)
    unset(_icu_harden_cmd)
elseif (_EP_AUTOTOOLS_CROSS)
    # Phase 1: native host build (provides icupkg and data-packaging tools)
    set(_icu_native_build "${CMAKE_BINARY_DIR}/_icu_native_build")
    set(_icu_native_install "${CMAKE_BINARY_DIR}/_icu_native_install")

    # GCC ≥15 MinGW: _GLIBCXX_USE_FLOAT128 may be declared but __float128 literals not supported by
    # the cross-compiler. Suppress via a forced-include header.
    set(_icu_float128_fix "${CMAKE_BINARY_DIR}/_icu_float128_fix.h")
    file(WRITE "${_icu_float128_fix}" "#include <bits/c++config.h>\n#undef _GLIBCXX_USE_FLOAT128\n")

    ExternalProject_Add(
        icu_native_ep
        ${_icu_download_args}
        UPDATE_COMMAND ""
        BINARY_DIR "${_icu_native_build}"
        INSTALL_DIR "${_icu_native_install}"
        SOURCE_SUBDIR "source"
        CONFIGURE_COMMAND <SOURCE_DIR>/source/configure --prefix=<INSTALL_DIR>
                          ${_icu_native_configure_flags}
        BUILD_COMMAND make -j${_EP_NPROC}
        INSTALL_COMMAND make install
        BUILD_BYPRODUCTS "${_icu_native_install}/lib/libicuuc.a"
        LOG_DOWNLOAD ON
        LOG_BUILD ON)

    _ep_collect_deps(_icu_deps FOR icu icu_native_ep)
    ExternalProject_Add(
        icu_ep
        ${_icu_download_args}
        UPDATE_COMMAND ""
        SOURCE_SUBDIR "source"
        INSTALL_DIR "${EXTERNAL_INSTALL_PREFIX}"
        DEPENDS ${_icu_deps}
        CONFIGURE_COMMAND
            ${CMAKE_COMMAND} -E env CC=${CMAKE_C_COMPILER} CXX=${CMAKE_CXX_COMPILER}
            "CXXFLAGS=-include ${_icu_float128_fix}" <SOURCE_DIR>/source/configure
            --prefix=<INSTALL_DIR> --host=${_EP_AUTOTOOLS_HOST}
            --with-cross-build=${_icu_native_build} ${_icu_target_configure_flags} --disable-tools
            --disable-extras
        BUILD_COMMAND make -j${_EP_NPROC}
        INSTALL_COMMAND ${_icu_lock_cmd} make install ${_icu_ready_cmd}
        BUILD_BYPRODUCTS "${_icu_uc_lib}" "${_icu_i18n_lib}" "${_icu_data_lib}"
        LOG_DOWNLOAD ON
        LOG_BUILD ON)

elseif (_EP_PLATFORM_MACOS)
    # macOS (Apple clang + system libc++): autoconf-configure otherwise takes the default compiler
    # and flags without our SDK/architecture/deployment target. A configure/make error fails the
    # corresponding EP step - log in icu_ep-*.log (LOG_BUILD ON). Sanitizer flags join the inputs;
    # with sanitizers OFF the inputs are unchanged.
    ep_join_flags(_icu_mac_cflags_in "${CMAKE_C_FLAGS}" "${_EP_SANITIZER_FLAGS}")
    ep_join_flags(_icu_mac_cxxflags_in "${CMAKE_CXX_FLAGS}" "${_EP_SANITIZER_FLAGS}")
    ep_join_flags(_icu_mac_ldflags_in "${CMAKE_SHARED_LINKER_FLAGS}" "${_EP_SANITIZER_LINK_FLAGS}")
    ep_compute_macos_toolchain_flags(
        OUT_CFLAGS
        _icu_mac_cflags
        OUT_CXXFLAGS
        _icu_mac_cxxflags
        OUT_LDFLAGS
        _icu_mac_ldflags
        CFLAGS
        "${_icu_mac_cflags_in}"
        CXXFLAGS
        "${_icu_mac_cxxflags_in}"
        LDFLAGS
        "${_icu_mac_ldflags_in}"
        SYSROOT
        "${CMAKE_OSX_SYSROOT}"
        ARCH
        "${CMAKE_OSX_ARCHITECTURES}"
        TARGET
        "${CMAKE_OSX_DEPLOYMENT_TARGET}")
    ExternalProject_Add(
        icu_ep
        ${_icu_download_args}
        UPDATE_COMMAND ""
        SOURCE_SUBDIR "source"
        CONFIGURE_COMMAND
            ${CMAKE_COMMAND} -E env CC=${CMAKE_C_COMPILER} CXX=${CMAKE_CXX_COMPILER}
            "CFLAGS=${_icu_mac_cflags}" "CXXFLAGS=${_icu_mac_cxxflags}"
            "LDFLAGS=${_icu_mac_ldflags}" <SOURCE_DIR>/source/configure
            --prefix=${EXTERNAL_INSTALL_PREFIX} ${_icu_target_configure_flags}
        BUILD_COMMAND make -j${_EP_NPROC}
        INSTALL_COMMAND ${_icu_lock_cmd} make install ${_icu_ready_cmd}
        BUILD_BYPRODUCTS "${_icu_uc_lib}" "${_icu_i18n_lib}" "${_icu_data_lib}"
        LOG_DOWNLOAD ON
        LOG_BUILD ON)
    unset(_icu_mac_cflags_in)
    unset(_icu_mac_cxxflags_in)
    unset(_icu_mac_ldflags_in)
    unset(_icu_mac_cflags)
    unset(_icu_mac_cxxflags)
    unset(_icu_mac_ldflags)

else ()
    ExternalProject_Add(
        icu_ep
        ${_icu_download_args}
        UPDATE_COMMAND ""
        SOURCE_SUBDIR "source"
        # RUNPATH=$ORIGIN: libicuuc/libicui18n look for dependencies (libicudata) first in the EP
        # directory, not in the system ICU. Without this qmlimportscanner fails at the application
        # configure on libicudata.so.<N> (Qt's RUNPATH is not transitive). `$$` is escaping for
        # make, quotes are for the shell.
        CONFIGURE_COMMAND
            ${CMAKE_COMMAND} -E env "LDFLAGS=-Wl,-rpath,'$$ORIGIN:$$ORIGIN/../lib'"
            ${_EP_AUTOTOOLS_SANITIZER_ENV} <SOURCE_DIR>/source/configure
            --prefix=${EXTERNAL_INSTALL_PREFIX} ${_icu_target_configure_flags}
        BUILD_COMMAND make -j${_EP_NPROC}
        INSTALL_COMMAND ${_icu_lock_cmd} make install ${_icu_ready_cmd}
        BUILD_BYPRODUCTS "${_icu_uc_lib}" "${_icu_i18n_lib}" "${_icu_data_lib}"
        LOG_DOWNLOAD ON
        LOG_BUILD ON)
endif ()

_icu_make_targets(icu_ep)
ep_track_cmake_file(icu_ep "${CMAKE_CURRENT_LIST_FILE}")

unset(_icu_uc_lib)
unset(_icu_i18n_lib)
unset(_icu_data_lib)
unset(_icu_inc)
unset(_icu_download_args)
unset(_icu_native_configure_flags)
unset(_icu_deps)
unset(_icu_target_configure_flags)
unset(_icu_lock_cmd)
unset(_icu_ready_cmd)
unset(_icu_prefix_ready)
unset(_icu_pinned_version)
