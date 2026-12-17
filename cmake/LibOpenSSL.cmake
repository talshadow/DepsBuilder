# deps-build/cmake/LibOpenSSL.cmake
#
# OpenSSL 3.5.x LTS (supported until 2030-04). Provides: OpenSSL::SSL OpenSSL::Crypto (SHARED
# IMPORTED) Options:  OPENSSL_SOURCE = OFF|SYSTEM|AUTO (default)|BUILD Deps:     none (zlib
# optional, not required for our use)
#
# Sanitizer flags reach the from-source build in the MSVC (VC-WIN64A), MinGW and Linux branches. The
# Linux branch passes them through CC (_EP_AUTOTOOLS_SANITIZER_ENV): the Unix Makefile compiles and
# links through $(CC). macOS (apple-clang) has no plumbing; the gate in EpIdentity.cmake rejects it.

ep_lib_source_resolve(OPENSSL _ssl_src DEFAULT AUTO)

if (_ssl_src STREQUAL "OFF")
    return()
endif ()

# IMPORTANT: the pinned version is captured BEFORE both find_package(OpenSSL) probes below (the
# direct one and the one inside ep_find_system) - find_package() overwrites OPENSSL_VERSION in the
# current scope, so a later set() would silently take the version of the FOUND OpenSSL instead of
# the pinned one (deps-build/cmake/Versions.cmake).
set(_ssl_pinned_version "${OPENSSL_VERSION}")

if (_EP_PLATFORM_MACOS)
    set(_ssl_lib "${EXTERNAL_INSTALL_PREFIX}/lib/libssl.dylib")
    set(_crypto_lib "${EXTERNAL_INSTALL_PREFIX}/lib/libcrypto.dylib")
elseif (_EP_PLATFORM_WINDOWS)
    if (_EP_ABI_FAMILY STREQUAL "MSVC")
        # MSVC-ABI (VC-WIN64A): import libs are plain .lib (no "lib" prefix, MSVC-style), not
        # MinGW's .dll.a - verified: OpenSSL's VC-WIN64A install_sw produces
        # libssl.lib/libcrypto.lib (the "lib" here is part of the base name OpenSSL itself chose,
        # not a platform prefix — apply/lib.pm's WIN32 do_link uses "lib$(NAME)" verbatim for both
        # apps and MSVC-ABI import libs).
        set(_ssl_lib "${EXTERNAL_INSTALL_PREFIX}/lib/libssl.lib")
        set(_crypto_lib "${EXTERNAL_INSTALL_PREFIX}/lib/libcrypto.lib")
    else ()
        # Shared build: DLLs go to bin/, import libs to lib/ (see INSTALL.md §libdir)
        set(_ssl_lib "${EXTERNAL_INSTALL_PREFIX}/lib/libssl.dll.a")
        set(_crypto_lib "${EXTERNAL_INSTALL_PREFIX}/lib/libcrypto.dll.a")
    endif ()
    # DLL name pattern: lib<name>-<SHLIB_VERSION>-x64.dll (mingw.pm::sharedname) — same scheme for
    # VC-WIN64A (OpenSSL's own DLL-naming convention, not compiler-derived).
    set(_ssl_dll "${EXTERNAL_INSTALL_PREFIX}/bin/libssl-3-x64.dll")
    set(_crypto_dll "${EXTERNAL_INSTALL_PREFIX}/bin/libcrypto-3-x64.dll")
else ()
    set(_ssl_lib "${EXTERNAL_INSTALL_PREFIX}/lib/libssl.so")
    set(_crypto_lib "${EXTERNAL_INSTALL_PREFIX}/lib/libcrypto.so")
endif ()
set(_ssl_inc "${EXTERNAL_INSTALL_PREFIX}/include")

if (_ssl_src STREQUAL "SYSTEM")
    find_package(OpenSSL REQUIRED)
    message(STATUS "[OpenSSL] SYSTEM: ${OPENSSL_VERSION}")
    return()
endif ()

ep_prefix_ready(openssl ${_ssl_pinned_version} _ssl_prefix_ready)

# A ready prefix is reused for AUTO and BUILD alike; without a ready stamp or an artifact both modes
# declare the EP.
if (_ssl_prefix_ready)
    find_package(OpenSSL QUIET HINTS ${_EP_HINT_DIRS} NO_DEFAULT_PATH)
    if (OpenSSL_FOUND)
        message(STATUS "[OpenSSL] ${_ssl_src}: found in EP prefix (${OPENSSL_VERSION})")
        return()
    endif ()
    if (EXISTS "${_ssl_lib}" AND EXISTS "${_crypto_lib}")
        ep_imported_library(OpenSSL::SSL "${_ssl_lib}" "${_ssl_inc}")
        ep_imported_library(OpenSSL::Crypto "${_crypto_lib}" "${_ssl_inc}")
        message(STATUS "[OpenSSL] ${_ssl_src}: found .so artifacts")
        return()
    endif ()
endif ()

if (_ssl_src STREQUAL "AUTO")
    # The system fallback deliberately needs no marker (artifacts live outside our prefix, we do not
    # manage them) and deliberately declares no EP. However: if our PREFIX holds headers of this
    # same dependency and the reuse above did not happen (no marker OR both probes failed), the
    # system probe is skipped entirely. Otherwise include_directories(BEFORE SYSTEM
    # ${EXTERNAL_INSTALL_PREFIX}/include) (root CMakeLists.txt) would put the untrusted prefix
    # headers first on the include path while the linker picked the system library - a silent ABI
    # mismatch. Without the NOT _ssl_prefix_ready conjunct: untrusted headers in OUR prefix are
    # dangerous regardless of the marker state.
    if (EXISTS "${_ssl_inc}/openssl/ssl.h")
        message(STATUS "[OpenSSL] Prefix contains headers that failed reuse - "
                       "system probe skipped, dependency will be built from source")
    elseif (NOT (CMAKE_CROSSCOMPILING AND CMAKE_SYSTEM_NAME STREQUAL "Windows"))
        ep_forget_prefix_cache_vars("^OPENSSL_" "^LIB_EAY" "^SSL_EAY")
        ep_find_system(OpenSSL QUIET)
        if (OpenSSL_FOUND)
            message(STATUS "[OpenSSL] AUTO: found system (${OPENSSL_VERSION})")
            return()
        endif ()
    endif ()
endif ()

message(STATUS "[OpenSSL] Building from source (${OPENSSL_VERSION})")

if (_EP_ABI_FAMILY STREQUAL "MSVC")
    # VC-WIN64A - native MSVC nmake build, a genuinely different path from the mingw64 branch below:
    # no MSYS-style Unix-path perl requirement (VC-WIN64A is meant to be driven from a plain
    # cmd.exe/Developer Command Prompt), no SHELL=/PERL5LIB workarounds needed. Uses Strawberry Perl
    # (already installed for the mingw64 PERL5LIB donor tree) directly - it's a native Win32 perl
    # with the full CPAN module set OpenSSL's Configure/build needs, unlike the minimal
    # Git-for-Windows perl used for the MSYS-oriented mingw64 target.
    find_program(_ssl_strawberry_perl perl
                 HINTS "$ENV{USERPROFILE}/toolchains/strawberry-perl/perl/bin" REQUIRED)

    set(_ssl_download_args URL "${OPENSSL_URL}" DOWNLOAD_EXTRACT_TIMESTAMP ON)
    ep_source_hash_args(_hash_args openssl OPENSSL_SHA256)
    list(APPEND _ssl_download_args ${_hash_args})

    # Install lock - prefixes the existing INSTALL_COMMAND.
    ep_lock_command(_ssl_lock_cmd "${EXTERNAL_INSTALL_PREFIX}/.superbuild.lock" openssl_ep)
    ep_mark_ready_command(_ssl_ready_cmd openssl ${_ssl_pinned_version})

    # Sanitizer plumbing; without a sanitizer all three lists are empty. Configure takes the compiler
    # from CC and the compile flags as extra arguments. The link flags go through the LINK variable,
    # which lives only in the nmake process of its step (`cmake -E env`).
    set(_ssl_cfg_env)
    set(_ssl_cfg_flags)
    set(_ssl_link_env)
    if (_EP_SANITIZER_FLAGS)
        ep_windows_short_path(_ssl_cc "${CMAKE_C_COMPILER}")
        set(_ssl_cfg_env ${CMAKE_COMMAND} -E env "CC=${_ssl_cc}")
        separate_arguments(_ssl_cfg_flags NATIVE_COMMAND "${_EP_SANITIZER_FLAGS}")
        set(_ssl_link_env ${CMAKE_COMMAND} -E env "LINK=${_EP_SANITIZER_LINK_FLAGS}")
    endif ()

    ExternalProject_Add(
        openssl_ep
        ${_ssl_download_args}
        SOURCE_DIR "${EP_SOURCES_DIR}/openssl-msvc"
        UPDATE_COMMAND ""
        CONFIGURE_COMMAND
            ${_ssl_cfg_env} "${_ssl_strawberry_perl}" <SOURCE_DIR>/Configure VC-WIN64A
            --prefix=${EXTERNAL_INSTALL_PREFIX} --libdir=${EXTERNAL_INSTALL_PREFIX}/lib
            --openssldir=${EXTERNAL_INSTALL_PREFIX}/ssl shared no-apps no-tests ${_ssl_cfg_flags}
        BUILD_COMMAND ${_ssl_link_env} nmake
        INSTALL_COMMAND ${_ssl_lock_cmd} ${_ssl_link_env} nmake install_sw INSTALL_BYPRODUCTS
                        "${_ssl_lib}" "${_crypto_lib}" ${_ssl_dll} ${_crypto_dll}
        LOG_DOWNLOAD ON
        LOG_BUILD ON)

    # FFmpeg's own configure (LibFFmpeg.cmake) hardcodes `check_lib openssl ... -lssl -lcrypto` -
    # under --toolchain=msvc that becomes a search for ssl.lib/crypto.lib (no "lib" prefix), which
    # doesn't match OpenSSL's own libssl.lib/libcrypto.lib naming (OpenSSL keeps the "lib" prefix
    # even in MSVC builds - verified, install_sw produces libssl.lib). pkg-config (FFmpeg tries this
    # first) isn't installed on this machine either. Cheapest fix: install_sw doesn't emit these
    # files at all, so add plain-named COPIES (not renames — our own OpenSSL::SSL/Crypto targets
    # still need the lib-prefixed originals) purely for FFmpeg's check_lib to find.
    ExternalProject_Add_Step(
        openssl_ep alias_libs_for_ffmpeg
        COMMAND ${CMAKE_COMMAND} -E copy "${_ssl_lib}" "${EXTERNAL_INSTALL_PREFIX}/lib/ssl.lib"
        COMMAND ${CMAKE_COMMAND} -E copy "${_crypto_lib}"
                "${EXTERNAL_INSTALL_PREFIX}/lib/crypto.lib"
        DEPENDEES install)

    set(_ssl_ready_dependees install alias_libs_for_ffmpeg)
    if (EP_HARDEN_ASAN_DLLS)
        # Same ASLR/ASan collision as for icudt*.dll/Qt6*d.dll (LibICU.cmake/LibQt.cmake), here for
        # libcrypto-3-x64.dll in the same EXTERNAL_INSTALL_PREFIX/bin. This branch is already scoped
        # to _EP_ABI_FAMILY STREQUAL "MSVC" above.
        ep_harden_asan_dynamicbase_command(_ssl_harden_cmd openssl_ep-harden)
        ExternalProject_Add_Step(
            openssl_ep harden_asan_dynamicbase
            COMMAND ${_ssl_harden_cmd}
            DEPENDEES install)
        list(APPEND _ssl_ready_dependees harden_asan_dynamicbase)
    endif ()

    # mark_ready is a separate step (not inline in INSTALL_COMMAND, as in other EPs) - ordering fix:
    # DEPENDEES install alias_libs_for_ffmpeg (+ harden_asan_dynamicbase under ASan) makes the
    # marker the LAST action of openssl_ep, instead of racing with the step that creates
    # ssl.lib/crypto.lib for FFmpeg's check_lib (and, under ASan, with the DLL hardening step).
    # Independent steps with the same DEPENDEES run in UNDEFINED order in ExternalProject - if
    # alias_libs_for_ffmpeg/harden_asan_dynamicbase failed AFTER a successful mark_ready, the marker
    # would lie: openssl "ready" without ssl.lib/crypto.lib or ASLR hardening. The invariant "the
    # marker is the last action of the dependency" now holds explicitly. The step is declared AFTER
    # alias_libs_for_ffmpeg/harden_asan_dynamicbase (above) - no forward reference in DEPENDEES.
    ExternalProject_Add_Step(
        openssl_ep mark_ready
        COMMAND ${_ssl_ready_cmd}
        DEPENDEES ${_ssl_ready_dependees})
    unset(_ssl_ready_dependees)

    ep_imported_library_from_ep(OpenSSL::SSL openssl_ep "${_ssl_lib}" "${_ssl_inc}")
    ep_imported_library_from_ep(OpenSSL::Crypto openssl_ep "${_crypto_lib}" "${_ssl_inc}")
    ep_track_cmake_file(openssl_ep "${CMAKE_CURRENT_LIST_FILE}")

    unset(_ssl_strawberry_perl)
    unset(_ssl_lib)
    unset(_crypto_lib)
    unset(_ssl_dll)
    unset(_crypto_dll)
    unset(_ssl_inc)
    unset(_ssl_download_args)
    unset(_ssl_lock_cmd)
    unset(_ssl_harden_cmd)
    unset(_ssl_ready_cmd)
    unset(_ssl_prefix_ready)
    unset(_ssl_pinned_version)
    unset(_ssl_cc)
    unset(_ssl_cfg_env)
    unset(_ssl_cfg_flags)
    unset(_ssl_link_env)
    return()
endif ()

if (_EP_PLATFORM_WINDOWS OR MINGW)
    # Derive cross-compile prefix (e.g. x86_64-w64-mingw32-) from CMAKE_C_COMPILER so OpenSSL uses
    # the MinGW toolchain instead of the host gcc.
    if (CMAKE_CROSSCOMPILING)
        get_filename_component(_ssl_cc_name "${CMAKE_C_COMPILER}" NAME)
        string(REGEX REPLACE "gcc$" "" _ssl_cross_prefix "${_ssl_cc_name}")
    endif ()
    # Finding: OpenSSL Configure/Makefile rules need Locale::Maketext::Simple, ExtUtils::MakeMaker
    # (+ submodules) and Pod::Usage (+ submodules), which the minimal perl from Git for Windows
    # lacks - discovered one after another (each next failure appeared after fixing the previous
    # one). Strawberry Perl (a full CPAN distribution) HAS these modules, but its OWN perl.exe is
    # unusable for the "mingw64" target - Configure refuses: "This perl implementation doesn't
    # produce Unix like paths" (Strawberry is a native Win32 perl; the mingw64 target requires an
    # MSYS-style perl, as in Git for Windows - Configurations/unix-checker.pm checks
    # File::Spec::rel2abs('.') for "/"). Fix: keep `perl` = Git-perl (Unix-style paths) and extend
    # PERL5LIB with ONLY three subdirectories (Locale/, ExtUtils/, Pod/ - copied from Strawberry
    # Perl into $USERPROFILE/toolchains/perl-extra-modules by the setup script), not the whole
    # Strawberry library: reproduced that the entire Strawberry lib as PERL5LIB breaks Cwd/FindBin -
    # Strawberry ships COMPILED XS modules (Cwd.xs.dll etc.) built for ITS perl, which PERL5LIB puts
    # in @INC BEFORE the stock core modules of Git-perl, and Git-perl cannot load them (incompatible
    # binary ABI) - "Can't load ... Cwd.xs.dll". Locale::Maketext::Simple/ExtUtils::*/Pod::* are all
    # pure-Perl (no XS dependencies - verified there are no .xs/.dll files in each subdirectory), so
    # they are safe as added subtrees. PERL5LIB is needed NOT ONLY for CONFIGURE_COMMAND but also
    # for BUILD/INSTALL - the OpenSSL Makefile recursively calls `perl` itself to generate headers
    # (dofile.pl etc.); without PERL5LIB in these steps "Can't locate Pod/Usage.pm" fails too
    # (reproduced). Git-perl (MSYS runtime) requires a FULL-FORMAT POSIX path for PERL5LIB
    # (verified: "C:/Users/..." and "C:\Users\..." both break @INC into "C /Users..." - the colon
    # after the drive letter is lost; only "/c/Users/..." resolves correctly).
    set(_ssl_perl5lib_env)
    set(_ssl_perl5lib_make_var)
    if (_EP_WINDOWS_NATIVE)
        set(_ssl_userprofile_posix "$ENV{USERPROFILE}")
        string(REPLACE "\\" "/" _ssl_userprofile_posix "${_ssl_userprofile_posix}")
        string(REGEX REPLACE "^([A-Za-z]):" "/\\1" _ssl_userprofile_posix
                             "${_ssl_userprofile_posix}")
        string(SUBSTRING "${_ssl_userprofile_posix}" 1 1 _ssl_drive_letter)
        string(TOLOWER "${_ssl_drive_letter}" _ssl_drive_letter)
        string(SUBSTRING "${_ssl_userprofile_posix}" 2 -1 _ssl_userprofile_rest)
        set(_ssl_userprofile_posix "/${_ssl_drive_letter}${_ssl_userprofile_rest}")
        set(_ssl_perl5lib_value "${_ssl_userprofile_posix}/toolchains/perl-extra-modules")
        # CONFIGURE - `perl` is called DIRECTLY (not via a recursive make), so `cmake -E env` is
        # enough.
        set(_ssl_perl5lib_env ${CMAKE_COMMAND} -E env "PERL5LIB=${_ssl_perl5lib_value}")
        # BUILD/INSTALL - the OpenSSL Makefile itself recursively calls `$(MAKE) depend && $(MAKE)
        # _build_sw` (regardless of -j - verified without parallelism too). Finding: PERL5LIB set
        # via `cmake -E env` (passed to the make.exe process as a plain environment variable) does
        # NOT survive correctly to the child `perl` spawned by the RECURSIVE $(MAKE) (symptom - the
        # same "C /Users/..." with the lost drive colon, MSYS2_ARG_CONV_EXCL does not help).
        # Verified: if PERL5LIB is passed as a COMMAND-LINE make VARIABLE (`make PERL5LIB=...
        # SHELL=...`, like SHELL= above) - GNU Make exports it to child processes itself (documented
        # behavior: command-line variables are auto-exported), and the recursive $(MAKE) inherits
        # the correct value. Therefore on BUILD/INSTALL PERL5LIB is a make variable, NOT the cmake
        # -E env wrapper.
        set(_ssl_perl5lib_make_var "PERL5LIB=${_ssl_perl5lib_value}")
        unset(_ssl_perl5lib_value)
        unset(_ssl_userprofile_posix)
        unset(_ssl_drive_letter)
        unset(_ssl_userprofile_rest)
    endif ()
    # Without CC, `Configure mingw64` takes gcc from PATH; the instrumented build needs the clang of
    # llvm-mingw.
    if (_EP_SANITIZER_FLAGS)
        ep_windows_short_path(_ssl_cc "${CMAKE_C_COMPILER}")
        list(APPEND _ssl_perl5lib_env "CC=${_ssl_cc}")
    endif ()
    set(_ssl_configure_cmd
        ${_ssl_perl5lib_env}
        perl
        <SOURCE_DIR>/Configure
        mingw64
        --prefix=${EXTERNAL_INSTALL_PREFIX}
        --libdir=${EXTERNAL_INSTALL_PREFIX}/lib
        --openssldir=${EXTERNAL_INSTALL_PREFIX}/ssl
        shared
        no-apps
        no-tests)
    if (CMAKE_CROSSCOMPILING AND _ssl_cross_prefix)
        list(APPEND _ssl_configure_cmd --cross-compile-prefix=${_ssl_cross_prefix})
    endif ()
    # Reachable only for the llvm-mingw kind: the source classifier rejects MinGW GCC, cross builds
    # and TSan on Windows. No `-include <hpp>` here, OpenSSL is C only.
    if (_EP_SANITIZER_FLAGS)
        list(APPEND _ssl_configure_cmd enable-asan)
    endif ()
else ()
    set(_ssl_configure_cmd
        <SOURCE_DIR>/config --prefix=${EXTERNAL_INSTALL_PREFIX}
        --libdir=${EXTERNAL_INSTALL_PREFIX}/lib --openssldir=${EXTERNAL_INSTALL_PREFIX}/ssl shared
        no-apps no-tests)
    if (CMAKE_SYSROOT)
        list(APPEND _ssl_configure_cmd --sysroot=${CMAKE_SYSROOT})
    endif ()
    # Under a sanitizer: CC (compiler plus sanitizer flags) goes through the environment, the apps
    # and documentation are not needed instrumented.
    if (_EP_AUTOTOOLS_SANITIZER_ENV)
        list(APPEND _ssl_configure_cmd no-apps)
        set(_ssl_configure_cmd ${CMAKE_COMMAND} -E env ${_EP_AUTOTOOLS_SANITIZER_ENV}
                               ${_ssl_configure_cmd})
    endif ()
endif ()

set(_ssl_download_args URL "${OPENSSL_URL}" DOWNLOAD_EXTRACT_TIMESTAMP ON)
ep_source_hash_args(_hash_args openssl OPENSSL_SHA256)
list(APPEND _ssl_download_args ${_hash_args})

# Install lock - prefixes the existing INSTALL_COMMAND.
ep_lock_command(_ssl_lock_cmd "${EXTERNAL_INSTALL_PREFIX}/.superbuild.lock" openssl_ep)
ep_mark_ready_command(_ssl_ready_cmd openssl ${_ssl_pinned_version})

# Finding (the openssl_ep BUILD step failed with "No rule to make target
# '../../../../../../../c/Users/.../external_sources/openssl/Configure', needed by
# 'configdata.pm'"): SOURCE_DIR (EP_SOURCES_DIR) resolves via BUILD_ROOT = C:\Users\<user>\build -
# an intentional NTFS mount-point junction to D:\build (the same junction that LibQt.cmake describes
# for qtdeclarative_ep; confirmed by fsutil reparsepoint query: Substitute Name \??\D:\build). The
# default BINARY_DIR of ExternalProject_Add() (<prefix>/src/openssl_ep-build) lies DIRECTLY under
# CMAKE_BINARY_DIR (D:\...\mingw-rd\...) - the same physical volume, but WITHOUT the junction, i.e.
# with a DIFFERENT drive letter in the path string (D: instead of C:). Git-perl (MSYS runtime,
# required for the mingw64 target - see the comment above) computes $config{sourcedir} =
# abs2rel($srcdir, $blddir) (in Configure) via the Unix-style File::Spec (MSYS unifies drives under
# a single "/"), and with DIFFERENT drive letters in $srcdir/$blddir writes into
# Makefile/configdata.pm a relative path that goes through the POSIX root
# ("../../../../../../../c/Users/..." - reproduced; 7 levels = depth of openssl_ep-build from the
# root). The native (NOT MSYS) make.exe (ezwinports) interprets THIS SAME STRING by ordinary Windows
# relative-path rules (no cross-drive "/c/" jump through a shared root) - "c" is taken as a literal
# subfolder, and the result (D:\c\Users\...) does not exist -> "No rule to make target".
# file(REAL_PATH ...) and get_filename_component(... REALPATH) do NOT resolve this mount-point
# junction (verified, CMake 3.30.5 - both return the input path unchanged), so they cannot be relied
# on. Fix: an explicit BINARY_DIR on the SAME drive letter as SOURCE_DIR (under EP_SOURCES_DIR, not
# the default <prefix>/src/openssl_ep-build under CMAKE_BINARY_DIR): then $srcdir and $blddir are
# always on one "drive" from the MSYS-perl point of view, abs2rel does not cross the POSIX root, and
# the relative path stays ordinary (without "/c/"), equally readable by MSYS-perl and the native
# make.exe. The _EP_TREE_ID-BUILD_TYPE suffix is the same technique already applied for Boost
# (LibBoost.cmake): mingw-rd and llvm-mingw-asan (both _EP_WINDOWS_NATIVE, both sharing
# SOURCE_DIR/openssl) must not write to one build directory simultaneously. Only under
# _EP_WINDOWS_NATIVE - on other platforms BUILD_ROOT does not go through a drive-letter junction,
# and the default BINARY_DIR (under CMAKE_BINARY_DIR) is already on the same "drive" as SOURCE_DIR.
# The residual risk is the same class already accepted for Boost: two DIFFERENT CMAKE_BINARY_DIR
# trees of the SAME toolchain+build-type built SIMULTANEOUSLY could theoretically race on this
# BINARY_DIR.
set(_ssl_binary_dir_args)
if (_EP_WINDOWS_NATIVE)
    set(_ssl_binary_dir_args BINARY_DIR
                             "${EP_SOURCES_DIR}/openssl-build-${_EP_TREE_ID}-${EP_BUILD_TYPE}")
endif ()

# SHELL=${_EP_WINDOWS_BASH} under _EP_WINDOWS_NATIVE - finding from ICU: GNU Make recursively calls
# $(SHELL) for its own Makefile rules and auto-detects SHELL by looking for sh.exe on PATH, finding
# the default "C:\Program Files\Git\..." (the space breaks the call). Empty outside Windows.
set(_ssl_make_shell_arg "")
if (_EP_WINDOWS_NATIVE)
    set(_ssl_make_shell_arg "SHELL=${_EP_WINDOWS_BASH}")
endif ()

# BUILD_COMMAND - `build_generated`+`depend` and `_build_sw` as separate make calls, not the default
# target "build_sw": the OpenSSL Makefile itself defines "build_sw: build_generated" with the recipe
# `"$(MAKE)" depend && "$(MAKE)" _build_sw"` (Makefile.tmpl, `## Build all the software (default
# target)`) - the real compilation (hundreds of .obj) happens in the NESTED `$(MAKE) _build_sw`,
# where `-j` is supposed to arrive via jobserver/MAKEFLAGS. Verified (openssl_ep-build-out.log): on
# this Windows profile parallelism does NOT arrive - the same `SHELL=${_EP_WINDOWS_BASH}` (Git-Bash)
# boundary that is documented above as breaking PERL5LIB passing. Fix: do not rely on jobserver
# inheritance across this boundary: `build_generated`+ `depend` separately (they do not parallelize
# by themselves, and `build_generated` generates headers like opensslv.h - WITHOUT it `_build_sw`
# fails with "openssl/opensslv.h: No such file or directory", reproduced, because `build_generated`
# is a PREREQUISITE of `build_sw`, not part of the recipe line, and is lost if `depend`/`_build_sw`
# are called directly), and `-j${_EP_NPROC}` as an explicit argument of THE make process that
# actually runs `_build_sw` (hundreds of independent .obj compilations). IMPORTANT: BUILD_COMMAND is
# a multi-value keyword of ExternalProject_Add(); a repeated BUILD_COMMAND does NOT create two
# sequential steps (as COMMAND does in add_custom_command), but merges both calls into ONE
# execute_process (reproduced - the generated *-build-RelWithDebInfo.cmake contained one command
# list of two consecutive make calls, `make.exe` ended up as a target argument of the first call and
# failed with "Command failed: 2"). Therefore - one BUILD_COMMAND, two makes via `bash -c "cmd1 &&
# cmd2"`.
if (_EP_WINDOWS_NATIVE)
    string(
        CONCAT
            _ssl_build_sh_cmd
            "'${_EP_MAKE_PROGRAM}' 'SHELL=${_EP_WINDOWS_BASH}' '${_ssl_perl5lib_make_var}' build_generated depend && "
            "'${_EP_MAKE_PROGRAM}' 'SHELL=${_EP_WINDOWS_BASH}' '${_ssl_perl5lib_make_var}' -j${_EP_NPROC} _build_sw"
    )
    # MSYS2_ARG_CONV_EXCL=PERL5LIB= - the same technique already applied in LibLame.cmake (there
    # with "*"): when bash.exe (MSYS runtime) exec-calls the NATIVE make.exe it auto-converts the
    # POSIX path PERL5LIB=/c/... to Windows format, and this conversion loses the colon after the
    # drive letter (the same bug as described above for "C:/..." - reproduced: without the exception
    # @INC again contains "C /Users/..."). Without the bash wrapper (direct execute_process from
    # cmake) this boundary did not exist - it appeared with the switch to `bash -c "cmd1 && cmd2"`.
    # Finding (the BUILD step failed with "cc1.exe: fatal error: /dev/null: No such file or
    # directory" for ~23 files, without accompanying "make: ***" - compiler capability probes inside
    # PERLASM generators, invoked via system()): the earlier variant with a broad "*" (exclude ALL
    # arguments from conversion) had a side effect - it also disabled the ALWAYS-useful MSYS
    # auto-conversion "/dev/null" -> NUL for any native (non-MSYS) child process in the whole
    # process tree (MSYS2_ARG_CONV_EXCL is an ordinary env variable, inherited by nested
    # bash/perl/make calls just like PERL5LIB). Verified empirically (PowerShell): `cmake -E env
    # MSYS2_ARG_CONV_EXCL=* bash -c "gcc -c -o /dev/null -xc /dev/null"` -> "input file '/dev/null'
    # is the same as output file" (the literal is not translated); with a narrow "PERL5LIB=" instead
    # of "*" the same call succeeds (EXIT=0), and PERL5LIB via `make -p` still shows the correct
    # "/c/Users/.../perl-extra-modules" (no mangle bug). MSYS2_ARG_CONV_EXCL accepts a FILTER of
    # argument prefixes (not only "*" = all), so narrowing to "PERL5LIB=" protects EXACTLY the
    # argument that needed protection and restores /dev/null auto-conversion for all others.
    set(_ssl_build_cmd
        ${CMAKE_COMMAND}
        -E
        env
        "MSYS2_ARG_CONV_EXCL=PERL5LIB="
        ${_EP_WINDOWS_BASH}
        -c
        "${_ssl_build_sh_cmd}")
    unset(_ssl_build_sh_cmd)
else ()
    set(_ssl_build_cmd ${_EP_MAKE_PROGRAM} -j${_EP_NPROC})
    if (_EP_AUTOTOOLS_SANITIZER_ENV)
        set(_ssl_build_cmd ${_EP_MAKE_PROGRAM} -j${_EP_NPROC} build_sw)
    endif ()
endif ()

ExternalProject_Add(
    openssl_ep
    ${_ssl_download_args}
    SOURCE_DIR "${EP_SOURCES_DIR}/openssl"
    UPDATE_COMMAND ""
    ${_ssl_binary_dir_args}
    CONFIGURE_COMMAND ${_ssl_configure_cmd}
    BUILD_COMMAND ${_ssl_build_cmd}
    INSTALL_COMMAND
        ${_ssl_lock_cmd} ${_EP_MAKE_PROGRAM} ${_ssl_make_shell_arg} ${_ssl_perl5lib_make_var}
        install_sw ${_ssl_ready_cmd} INSTALL_BYPRODUCTS "${_ssl_lib}" "${_crypto_lib}" ${_ssl_dll}
        ${_crypto_dll}
    LOG_DOWNLOAD ON
    LOG_BUILD ON)

ep_imported_library_from_ep(OpenSSL::SSL openssl_ep "${_ssl_lib}" "${_ssl_inc}")
ep_imported_library_from_ep(OpenSSL::Crypto openssl_ep "${_crypto_lib}" "${_ssl_inc}")
ep_track_cmake_file(openssl_ep "${CMAKE_CURRENT_LIST_FILE}")

unset(_ssl_lib)
unset(_crypto_lib)
unset(_ssl_dll)
unset(_crypto_dll)
unset(_ssl_inc)
unset(_ssl_configure_cmd)
unset(_ssl_perl5lib_env)
unset(_ssl_cc)
unset(_ssl_perl5lib_make_var)
unset(_ssl_make_shell_arg)
unset(_ssl_binary_dir_args)
unset(_ssl_download_args)
unset(_ssl_lock_cmd)
unset(_ssl_ready_cmd)
unset(_ssl_prefix_ready)
unset(_ssl_pinned_version)
