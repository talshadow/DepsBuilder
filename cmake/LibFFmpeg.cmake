# deps-build/cmake/LibFFmpeg.cmake
#
# Provides: FFmpeg::avcodec FFmpeg::avformat FFmpeg::avutil FFmpeg::swresample FFmpeg::swscale
# (SHARED IMPORTED) Options:  FFMPEG_SOURCE = OFF|SYSTEM|AUTO|BUILD (default) Note:     FFmpeg uses
# its own ./configure (not CMake). Cross-compile uses --arch/--target-os/--cross-prefix, not
# autotools --host.

ep_lib_source_resolve(FFMPEG _ff_src DEFAULT BUILD)
set(_ff_pinned_version "${FFMPEG_BUILD_ID}")

# FFMPEG_WITH_LIBOPUS is the single source of truth for the libopus state of THIS FFmpeg build. It
# is computed BEFORE all early return() calls below, so it stays correct on a marker-ready prefix
# (the marker carries FFMPEG_BUILD_ID, which encodes the set of --enable-lib* flags: "prefix ready"
# implies "built with exactly this set"). OPUS_SOURCE is guaranteed to be in the cache already:
# LibOpus.cmake is include()d before LibFFmpeg.cmake (ExternalDeps.cmake), and
# ep_lib_source_resolve() puts it in the cache via CACHE ... FORCE. FFMPEG_SOURCE=SYSTEM
# deliberately yields FALSE: nothing is known about a system FFmpeg. A plain set() WITHOUT CACHE
# (must not become sticky); NOT added to the final unset(_ff_*) below, on purpose, so a later
# refactoring of this block does not sweep it away.
set(FFMPEG_WITH_LIBOPUS FALSE)
if ((NOT _ff_src STREQUAL "OFF" AND NOT _ff_src STREQUAL "SYSTEM")
    AND NOT OPUS_SOURCE STREQUAL "SYSTEM"
    AND NOT OPUS_SOURCE STREQUAL "OFF")
    set(FFMPEG_WITH_LIBOPUS TRUE)
endif ()

# FFMPEG_WITH_LIBVORBIS is the libvorbis analogue of FFMPEG_WITH_LIBOPUS: the single source of truth
# for the libvorbis state of THIS FFmpeg build, computed BEFORE the early return() below.
# VORBIS_SOURCE/OGG_SOURCE are guaranteed to be in the cache already (LibVorbis.cmake/LibOgg.cmake
# are include()d before LibFFmpeg.cmake). A plain set() WITHOUT CACHE; NOT added to the final
# unset(_ff_*).
set(FFMPEG_WITH_LIBVORBIS FALSE)
if ((NOT _ff_src STREQUAL "OFF" AND NOT _ff_src STREQUAL "SYSTEM")
    AND NOT VORBIS_SOURCE STREQUAL "SYSTEM"
    AND NOT VORBIS_SOURCE STREQUAL "OFF"
    AND NOT OGG_SOURCE STREQUAL "SYSTEM"
    AND NOT OGG_SOURCE STREQUAL "OFF")
    set(FFMPEG_WITH_LIBVORBIS TRUE)
endif ()

if (_ff_src STREQUAL "OFF")
    return()
endif ()

set(_ff_inc "${EXTERNAL_INSTALL_PREFIX}/include")

# MSVC (--toolchain=msvc, FFmpeg's own "win32|win64" configure case): SLIB_INSTALL_EXTRA_SHLIB
# installs the .lib alongside the .dll in shlibdir (=bindir), unlike the mingw32 case which ALSO
# installs a GNU-style libavcodec.dll.a to libdir (that's the one MinGW targets below use). MSVC has
# no dlltool/.dll.a equivalent, so bin/ is the only place its .lib artifacts exist.
set(_ff_libdir "lib")
if (_EP_ABI_FAMILY STREQUAL "MSVC")
    set(_ff_libdir "bin")
endif ()

set(_ff_libs "")
foreach (_ff_comp avcodec avformat avutil swresample swscale)
    list(APPEND _ff_libs
         "${EXTERNAL_INSTALL_PREFIX}/${_ff_libdir}/${_EP_LIB_PREFIX}${_ff_comp}${_EP_LIB_SUFFIX}")
endforeach ()

# ── helpers ──────────────────────────────────────────────────────────────────

macro (_ff_add_targets)
    foreach (_ff_comp avcodec avformat avutil swresample swscale)
        set(_ff_lib
            "${EXTERNAL_INSTALL_PREFIX}/${_ff_libdir}/${_EP_LIB_PREFIX}${_ff_comp}${_EP_LIB_SUFFIX}"
        )
        ep_imported_library(FFmpeg::${_ff_comp} "${_ff_lib}" "${_ff_inc}")
        unset(_ff_lib)
    endforeach ()
endmacro ()

macro (_ff_add_targets_from_ep)
    foreach (_ff_comp avcodec avformat avutil swresample swscale)
        set(_ff_lib
            "${EXTERNAL_INSTALL_PREFIX}/${_ff_libdir}/${_EP_LIB_PREFIX}${_ff_comp}${_EP_LIB_SUFFIX}"
        )
        ep_imported_library_from_ep(FFmpeg::${_ff_comp} ffmpeg_ep "${_ff_lib}" "${_ff_inc}")
        unset(_ff_lib)
    endforeach ()
endmacro ()

# ── resolution ───────────────────────────────────────────────────────────────

if (_ff_src STREQUAL "SYSTEM")
    find_package(FFmpeg QUIET COMPONENTS avcodec avformat avutil swresample swscale)
    if (FFmpeg_FOUND)
        message(STATUS "[FFmpeg] SYSTEM")
        return()
    endif ()
    # Fallback: Ubuntu/Debian packages ship no FFmpegConfig.cmake
    find_package(PkgConfig REQUIRED)
    foreach (_ff_pc_comp avcodec avformat avutil swresample swscale)
        pkg_check_modules(FFMPEG_${_ff_pc_comp} REQUIRED IMPORTED_TARGET lib${_ff_pc_comp})
        add_library(FFmpeg::${_ff_pc_comp} ALIAS PkgConfig::FFMPEG_${_ff_pc_comp})
    endforeach ()
    unset(_ff_pc_comp)
    message(STATUS "[FFmpeg] SYSTEM: pkg-config")
    return()
endif ()

ep_prefix_ready(ffmpeg ${_ff_pinned_version} _ff_prefix_ready)

if (_ff_src STREQUAL "AUTO" AND _ff_prefix_ready)
    find_package(FFmpeg QUIET HINTS ${_EP_HINT_DIRS} NO_DEFAULT_PATH
                 COMPONENTS avcodec avformat avutil swresample swscale)
    if (FFmpeg_FOUND)
        message(STATUS "[FFmpeg] AUTO: found in EP prefix (${FFmpeg_VERSION})")
        return()
    endif ()
    list(GET _ff_libs 0 _ff_first_lib)
    if (EXISTS "${_ff_first_lib}")
        _ff_add_targets()
        message(STATUS "[FFmpeg] AUTO: found .so artifacts")
        unset(_ff_first_lib)
        return()
    endif ()
    unset(_ff_first_lib)
endif ()

if (_ff_src STREQUAL "BUILD" AND _ff_prefix_ready)
    list(GET _ff_libs 0 _ff_first_lib)
    if (EXISTS "${_ff_first_lib}")
        _ff_add_targets()
        message(STATUS "[FFmpeg] BUILD: artifacts exist in prefix")
        unset(_ff_first_lib)
        return()
    endif ()
    unset(_ff_first_lib)
endif ()

message(STATUS "[FFmpeg] Building from source (${FFMPEG_VERSION})")

# ── configure args ───────────────────────────────────────────────────────────

set(_ff_configure_args
    --prefix=${EXTERNAL_INSTALL_PREFIX}
    --enable-shared
    --disable-static
    --disable-gpl
    --enable-libmp3lame
    --disable-doc
    --disable-avdevice
    --disable-hwaccels
    --enable-openssl
    --enable-zlib
    --extra-cflags=-I${EXTERNAL_INSTALL_PREFIX}/include
    --disable-debug
    --disable-htmlpages
    --disable-manpages
    --disable-podpages
    --disable-txtpages)

if (FFMPEG_WITH_LIBOPUS)
    # --extra-cflags is CMDLINE_APPEND (configure:2735-2739): the second occurrence is APPENDED to
    # the -I${EXTERNAL_INSTALL_PREFIX}/include above, it does not overwrite it. A separate
    # -I.../include/opus is needed for opus only (not for lame): opus installs its public headers in
    # the include/opus/ subdirectory, while configure tries #include <opus_multistream.h>.
    list(APPEND _ff_configure_args --enable-libopus
         --extra-cflags=-I${EXTERNAL_INSTALL_PREFIX}/include/opus)
endif ()

if (FFMPEG_WITH_LIBVORBIS)
    list(APPEND _ff_configure_args --enable-libvorbis)
endif ()

if (_EP_ABI_FAMILY STREQUAL "MSVC")
    # --toolchain=msvc is FFmpeg's own shortcut for cl.exe/link.exe/lib.exe dispatch (sets cc/ld/ar
    # and sensible CFLAGS automatically). link.exe/lib.exe want /LIBPATH:, not -L (MSVC linker
    # convention).
    list(APPEND _ff_configure_args --toolchain=msvc
         "--extra-ldflags=-LIBPATH:${EXTERNAL_INSTALL_PREFIX}/lib")
else ()
    list(APPEND _ff_configure_args --extra-ldflags=-L${EXTERNAL_INSTALL_PREFIX}/lib)
endif ()

if (_EP_SANITIZER_FLAGS)
    list(APPEND _ff_configure_args "--extra-cflags=${_EP_SANITIZER_FLAGS}"
         "--extra-ldflags=${_EP_SANITIZER_LINK_FLAGS}")
endif ()

if (_EP_AUTOTOOLS_CROSS)
    # Cross-compile: FFmpeg uses its own flags (not autotools --host)
    list(APPEND _ff_configure_args --target-os=mingw32 --arch=${CMAKE_SYSTEM_PROCESSOR}
         --cross-prefix=${_EP_AUTOTOOLS_HOST}- --disable-x86asm)
endif ()

if (CMAKE_SYSROOT)
    list(APPEND _ff_configure_args --sysroot=${CMAKE_SYSROOT})
endif ()

# ── download args ─────────────────────────────────────────────────────────────

# Extraction time, not the archive dates: after a version change make compares them with the objects
# left in <BINARY_DIR> and would otherwise keep the old ones.
set(_ff_download_args URL "${FFMPEG_URL}" DOWNLOAD_EXTRACT_TIMESTAMP OFF)
ep_source_hash_args(_hash_args ffmpeg FFMPEG_SHA256)
list(APPEND _ff_download_args ${_hash_args})

# ── ExternalProject_Add ───────────────────────────────────────────────────────

if (_EP_WINDOWS_NATIVE)
    # _EP_WINDOWS_BASH is the 8.3 short name of bash.exe (Common.cmake): a space in the default
    # "C:\Program Files\Git" breaks the SHELL variable of the generated Makefile.
    #
    # WITHOUT MSYS2_ARG_CONV_EXCL=* (unlike LAME/ICU/OpenSSL): FFmpeg's configure itself compiles
    # test .c files in $TMPDIR (MSYS forces TMPDIR=/tmp, a POSIX path, regardless of what is passed
    # via `cmake -E env TMPDIR=...`; the MSYS runtime ignores the override even with --noprofile
    # --norc), passing their paths as arguments to native gcc.exe (WinLibs). These "/tmp/..."
    # arguments NEED bash's auto-conversion to a real Windows path; `EXCL=*` disables it TOO and
    # breaks compilation ("cc1.exe: fatal error: /tmp/... No such file or directory"). Unlike
    # LAME/ICU, `--prefix=C:/...`/`--extra-cflags=-IC:/...` need no protection for FFmpeg: MSYS
    # converts only arguments that look like a POSIX path (leading `/`); a string with a drive
    # letter (`C:/...`) does not match this pattern and passes unchanged even without `EXCL`. Second
    # finding (same class of bug as ICU): `<SOURCE_DIR>/configure` is an absolute Windows path
    # passed to bash as $0 of the configure script; MSYS converts the path to the bash script ITSELF
    # (unrelated to ARG_CONV_EXCL, which concerns configure's arguments, not the path to configure),
    # FFmpeg writes a POSIX SRC_PATH into the generated Makefile, and the native (non-MSYS)
    # `make.exe` cannot read "/c/Users/.../Makefile: No such file or directory". Fix: the same
    # pattern as ICU, BUILD_IN_SOURCE + a RELATIVE "./configure" call.
    #
    # --cc=${CMAKE_C_COMPILER} --cxx=${CMAKE_CXX_COMPILER}: unlike ICU/LAME (autoconf scripts that
    # read env CC/CXX), FFmpeg's own ./configure is not autoconf and IGNORES env CC/CXX (verified:
    # without this, ffbuild/config.mak contained literally "CC=gcc", not an absolute path). The
    # working mechanism is the --cc=/--cxx= arguments (in FFmpeg's own configure CMDLINE_SET, next
    # to --ld=). Without an explicit --cc/--cxx FFmpeg looks for "gcc" on the PATH of the build
    # step, and although here it usually resolves to the gcc-compatible wrapper of the llvm-mingw
    # toolchain, an absolute path from CMAKE_C_COMPILER removes any dependency on PATH order (the
    # same class of risk already documented in LibICU.cmake/ LibLame.cmake for the system
    # "C:\Program Files\LLVM\bin\clang.exe").
    #
    # 8.3 short name for CC/CXX if the path contains a space (e.g. the MSVC toolchain "C:/Program
    # Files (x86)/Microsoft Visual Studio/..."): reproduced: configure's internal test_cc() calls
    # `$cc ...` UNQUOTED, bash splits the path into words at the space ("C:/Program" as the command
    # + the rest as arguments) -> "./configure: line 1012: C:/Program: No such file or directory" /
    # "C compiler test failed" (same class of bug as _EP_WINDOWS_BASH above). Fix: the same
    # ep_windows_short_path that Common.cmake applies to bash.exe.
    ep_windows_short_path(_ff_cc "${CMAKE_C_COMPILER}")
    ep_windows_short_path(_ff_cxx "${CMAKE_CXX_COMPILER}")
    list(APPEND _ff_configure_args --cc=${_ff_cc} --cxx=${_ff_cxx})
    unset(_ff_cc)
    unset(_ff_cxx)
    set(_ff_configure_env "")
    if (_EP_ABI_FAMILY STREQUAL "MSVC")
        # MSYS_NO_PATHCONV=1 only on the MSVC ABI (cl.exe/clang-cl): without it Git Bash
        # auto-converts the MSVC-style slash flags of configure's own compiler test
        # (--toolchain=msvc: /nologo, /c, /Fe...) into Windows paths (e.g. "/nologo" -> "C:/Program
        # Files/Git/nologo"), and "C compiler test failed" right at the start of configure
        # (reproduced on msvc-rd and clang-cl-rd). Do NOT apply on the GCC branch
        # (mingw-rd/llvm-mingw-asan): there FFmpeg itself compiles test files with POSIX "/tmp/..."
        # paths, which need THE SAME conversion (comment above, "WITHOUT MSYS2_ARG_CONV_EXCL=*");
        # the MSVC branch never confuses slash flags with a real POSIX path in its arguments, so
        # there is no conflict here.
        set(_ff_configure_env MSYS_NO_PATHCONV=1)
    endif ()
    set(_ff_configure_cmd
        ${CMAKE_COMMAND}
        -E
        env
        ${_ff_configure_env}
        ${_EP_WINDOWS_BASH}
        ./configure
        ${_ff_configure_args})
elseif (_EP_PLATFORM_WINDOWS AND NOT CMAKE_CROSSCOMPILING)
    # Native MSYS2: cmake spawns cmd.exe for EP steps; shell scripts need bash.
    set(_ff_configure_cmd bash <SOURCE_DIR>/configure ${_ff_configure_args})
else ()
    set(_ff_configure_cmd <SOURCE_DIR>/configure ${_ff_configure_args})
endif ()

# lame_ep/opus_ep/zlib_ep exist only when their respective libs are not marker-ready (readiness gate
# of LibLame.cmake/LibOpus.cmake/LibZlib.cmake) — configure needs headers/import-libs in place
# before it probes --enable-libmp3lame/--enable-libopus/--enable-zlib (see LibLame.cmake,
# LibOpus.cmake, LibZlib.cmake).
_ep_collect_deps(_ff_deps FOR ffmpeg lame_ep opus_ep zlib_ep)
# vorbis_ep/ogg_ep only when libvorbis is actually enabled (otherwise these targets may not exist).
if (FFMPEG_WITH_LIBVORBIS)
    _ep_collect_deps(_ff_vorbis_deps FOR ffmpeg vorbis_ep ogg_ep)
    list(APPEND _ff_deps ${_ff_vorbis_deps})
endif ()

# Install lock: prefixes the existing INSTALL_COMMAND.
ep_lock_command(_ff_lock_cmd "${EXTERNAL_INSTALL_PREFIX}/.superbuild.lock" ffmpeg_ep)
ep_mark_ready_command(_ff_ready_cmd ffmpeg ${_ff_pinned_version})

# SHELL=${_EP_WINDOWS_BASH} under _EP_WINDOWS_NATIVE: GNU Make recursively invokes $(SHELL) for its
# own Makefile rules and auto-detects SHELL by searching for sh.exe on PATH, finding the default
# "C:\Program Files\Git\..." (the space breaks the call). Empty outside Windows.
set(_ff_make_shell_arg "")
set(_ff_build_in_source FALSE)

# make SHELL=bash runs EVERY compile recipe (ffbuild/config.mak) through bash -c "..." - on the MSVC
# ABI this is the same slash-flag mangling bug as in CONFIGURE_COMMAND above (/nologo, /c, /Fo...),
# but now for real compilation, not only the configure test. MSYS_NO_PATHCONV=1 only here, not on
# the GCC branch (same conflict with "/tmp/..." paths as described above for configure).
set(_ff_build_env_cmd "")
if (_EP_ABI_FAMILY STREQUAL "MSVC")
    set(_ff_build_env_cmd ${CMAKE_COMMAND} -E env MSYS_NO_PATHCONV=1)
endif ()

# The libopus patch (detection without pkg-config) is applied UNCONDITIONALLY on all platforms,
# unlike the response files below (mingw-rd only): EP_SOURCES_DIR/ffmpeg is shared by ALL trees, so
# a conditional patch would make the shared source state depend on which tree was configured last.
# The lock must likewise be taken unconditionally, otherwise on non-Windows the patch would write to
# the shared directory without .sources.lock.
ep_lock_command(_ff_src_lock_cmd "${EP_SOURCES_DIR}/.sources.lock" ffmpeg_ep-patch-libopus)
set(_ff_patch_cmd ${_ff_src_lock_cmd} ${CMAKE_COMMAND} -DFFMPEG_SRC_DIR=<SOURCE_DIR> -P
                  "${DEPS_BUILD_DIR}/patches/ffmpeg/patch_libopus_no_pkgconfig.cmake")

# zlib patch (same "no pkg-config on this machine" class as libopus above): configure's
# check_pkg_config fallback for zlib fails softly (unlike require_pkg_config, so there is no
# separate die here); the next fallback check_lib call looks for `-lz`, which the patch rewrites to
# `-lzlib` (the alias LibZlib.cmake creates on Windows targets); details and the exact line are in
# the patch itself. Unconditional on all platforms for the same reason as the libopus patch above
# (shared EP_SOURCES_DIR).
ep_lock_command(_ff_zlib_lock_cmd "${EP_SOURCES_DIR}/.sources.lock" ffmpeg_ep-patch-zlib)
# libvorbis patch: same class, unconditional; the following COMMANDs go in THE SAME list(APPEND
# _ff_patch_cmd ...) call, so that the number of such calls stays 2.
ep_lock_command(_ff_vorbis_lock_cmd "${EP_SOURCES_DIR}/.sources.lock" ffmpeg_ep-patch-libvorbis)
# VERSION file vs libc++'s <version> (llvm-mingw-asan): same class, unconditional (shared
# EP_SOURCES_DIR), the third COMMAND in THE SAME call for the same reason.
ep_lock_command(_ff_verclash_lock_cmd "${EP_SOURCES_DIR}/.sources.lock" ffmpeg_ep-patch-verclash)
list(
    APPEND
    _ff_patch_cmd
    COMMAND
    ${_ff_zlib_lock_cmd}
    ${CMAKE_COMMAND}
    -DFFMPEG_SRC_DIR=<SOURCE_DIR>
    -P
    "${DEPS_BUILD_DIR}/patches/ffmpeg/patch_zlib_lib_name.cmake"
    COMMAND
    ${_ff_vorbis_lock_cmd}
    ${CMAKE_COMMAND}
    -DFFMPEG_SRC_DIR=<SOURCE_DIR>
    -P
    "${DEPS_BUILD_DIR}/patches/ffmpeg/patch_libvorbis_no_pkgconfig.cmake"
    COMMAND
    ${_ff_verclash_lock_cmd}
    ${CMAKE_COMMAND}
    -DFFMPEG_SRC_DIR=<SOURCE_DIR>
    -P
    "${DEPS_BUILD_DIR}/patches/ffmpeg/patch_remove_version_file_libcxx_clash.cmake")

if (_EP_WINDOWS_NATIVE)
    set(_ff_make_shell_arg "SHELL=${_EP_WINDOWS_BASH}")
    # ./configure (relative call, no drive letter in the argument, see comment above) requires
    # CWD=SOURCE_DIR.
    set(_ff_build_in_source TRUE)
    # GNU Make truncates a very long recipe line (hundreds of .o files of libavcodec/libavformat) at
    # the command-line limit before bash.exe, so makedef and the linker fail on a truncated file
    # name. The patch (details in the file itself) teaches makedef/configure/library.mak to pass the
    # object list through a response file (@file) instead of literally. The second COMMAND in
    # PATCH_COMMAND is a separate ep_lock_command() with its own STEP_NAME (so the lock timeout in
    # EpLockedCommand.cmake diagnostically tells which of the two patch commands got stuck), the
    # same .sources.lock file, taken and released independently by each process (RAII).
    ep_lock_command(_ff_winrsp_lock_cmd "${EP_SOURCES_DIR}/.sources.lock" ffmpeg_ep-patch-winrsp)
    list(
        APPEND
        _ff_patch_cmd
        COMMAND
        ${_ff_winrsp_lock_cmd}
        ${CMAKE_COMMAND}
        -DFFMPEG_SRC_DIR=<SOURCE_DIR>
        -P
        "${DEPS_BUILD_DIR}/patches/ffmpeg/patch_windows_response_files.cmake")
endif ()

ExternalProject_Add(
    ffmpeg_ep
    ${_ff_download_args}
    SOURCE_DIR "${EP_SOURCES_DIR}/ffmpeg"
    UPDATE_COMMAND ""
    BUILD_IN_SOURCE ${_ff_build_in_source}
    PATCH_COMMAND ${_ff_patch_cmd}
    CONFIGURE_COMMAND ${_ff_configure_cmd}
    DEPENDS ${_ff_deps}
    BUILD_COMMAND ${_ff_build_env_cmd} ${_EP_MAKE_PROGRAM} ${_ff_make_shell_arg} -j${_EP_NPROC}
    INSTALL_COMMAND ${_ff_lock_cmd} ${_ff_build_env_cmd} ${_EP_MAKE_PROGRAM} ${_ff_make_shell_arg}
                    install
    BUILD_BYPRODUCTS ${_ff_libs}
    LOG_DOWNLOAD ON
    LOG_BUILD ON)

set(_ff_ready_dependees install)
if (EP_HARDEN_ASAN_DLLS
    AND _EP_WINDOWS_NATIVE
    AND _EP_ABI_FAMILY STREQUAL "MSVC")
    # Same ASLR/ASan collision as for icudt*.dll/Qt6*d.dll (LibICU.cmake/LibQt.cmake), here for
    # avcodec-62.dll in the same EXTERNAL_INSTALL_PREFIX/bin.
    ep_harden_asan_dynamicbase_command(_ff_harden_cmd ffmpeg_ep-harden)
    ExternalProject_Add_Step(
        ffmpeg_ep harden_asan_dynamicbase
        COMMAND ${_ff_harden_cmd}
        DEPENDEES install)
    list(APPEND _ff_ready_dependees harden_asan_dynamicbase)
endif ()

# mark_ready is a separate step (not inline in INSTALL_COMMAND), the same ordering fix as in
# openssl_ep (LibOpenSSL.cmake): DEPENDEES install (+ harden_asan_dynamicbase under ASan) makes the
# marker the LAST action of ffmpeg_ep, not a race with the DLL hardening step (both would have only
# "DEPENDEES install", and the order of two independent steps with identical DEPENDEES in
# ExternalProject is undefined; if harden_asan_dynamicbase failed AFTER a successful mark_ready, the
# marker would lie: ffmpeg "ready" but no ASLR hardening). The step is declared AFTER
# harden_asan_dynamicbase (above), so it is not a forward reference in DEPENDEES.
ExternalProject_Add_Step(
    ffmpeg_ep mark_ready
    COMMAND ${_ff_ready_cmd}
    DEPENDEES ${_ff_ready_dependees})
unset(_ff_ready_dependees)

# Ensure OpenSSL is available before FFmpeg configures (needed for --enable-openssl). openssl_ep
# exists always when OPENSSL_SOURCE in {AUTO, BUILD} and openssl is not marker-ready; when openssl
# is marker-ready, the dependency is not needed (artifacts are already complete); when
# OPENSSL_SOURCE=SYSTEM, openssl_ep does not exist, a correct FALSE, because ffmpeg links with the
# system openssl outside our EP ordering (readiness gate).
_ep_collect_deps(_ff_ssl_dep FOR ffmpeg openssl_ep)
if (_ff_ssl_dep)
    ExternalProject_Add_StepDependencies(ffmpeg_ep configure ${_ff_ssl_dep})
endif ()

if (_EP_ABI_FAMILY STREQUAL "MSVC")
    # See deps-build/patches/ffmpeg/patch_msvc_depmak_escaping.cmake — GNU Make 4.4.1's native
    # Windows port drops one level of backslash escaping from recipe lines, breaking the MSVC-only
    # /showIncludes-based dependency-generation awk script that ./configure writes into
    # ffbuild/config.mak. Runs after configure (the file doesn't exist until then), before build.
    ExternalProject_Add_Step(
        ffmpeg_ep patch_msvc_depmak_escaping
        COMMAND ${CMAKE_COMMAND} "-DFFMPEG_CONFIG_MAK=<SOURCE_DIR>/ffbuild/config.mak" -P
                "${DEPS_BUILD_DIR}/patches/ffmpeg/patch_msvc_depmak_escaping.cmake"
        DEPENDEES configure
        DEPENDERS build)

    # See deps-build/patches/ffmpeg/patch_msvc_config_h_have_unistd.cmake — zlib's zconf.h tests
    # "#ifdef HAVE_UNISTD_H" (existence, not value); configure correctly writes "#define
    # HAVE_UNISTD_H 0" for MSVC, which still satisfies #ifdef and pulls in a non-existent
    # <unistd.h>. Runs after configure (config.h doesn't exist until then), before build.
    ExternalProject_Add_Step(
        ffmpeg_ep patch_msvc_config_h_have_unistd
        COMMAND ${CMAKE_COMMAND} "-DFFMPEG_CONFIG_H=<SOURCE_DIR>/config.h" -P
                "${DEPS_BUILD_DIR}/patches/ffmpeg/patch_msvc_config_h_have_unistd.cmake"
        DEPENDEES configure
        DEPENDERS build)

    # See deps-build/patches/ffmpeg/patch_msvc_response_files_detect.cmake — configure's own
    # RESPONSE_FILES auto-detection spuriously fails on this toolchain, leaving the shared-lib link
    # step to pass the full literal .o list to link.exe (truncated, "unresolved external"). Runs
    # after configure (config.mak doesn't exist until then), before build. DEPENDEES explicitly
    # includes patch_msvc_depmak_escaping (not just "configure"), because both steps do
    # file(READ)->string(REPLACE)->file(WRITE) on the same ffbuild/config.mak: with identical
    # DEPENDEES their relative order is undefined (same class of race as mark_ready/harden above in
    # this file), and whichever writes last silently erases the other's patch.
    ExternalProject_Add_Step(
        ffmpeg_ep patch_msvc_response_files_detect
        COMMAND ${CMAKE_COMMAND} "-DFFMPEG_CONFIG_MAK=<SOURCE_DIR>/ffbuild/config.mak" -P
                "${DEPS_BUILD_DIR}/patches/ffmpeg/patch_msvc_response_files_detect.cmake"
        DEPENDEES configure patch_msvc_depmak_escaping
        DEPENDERS build)
endif ()

_ff_add_targets_from_ep()
ep_track_cmake_file(ffmpeg_ep "${CMAKE_CURRENT_LIST_FILE}")

unset(_ff_inc)
unset(_ff_libdir)
unset(_ff_libs)
unset(_ff_configure_args)
unset(_ff_configure_cmd)
unset(_ff_download_args)
unset(_ff_lock_cmd)
unset(_ff_harden_cmd)
unset(_ff_ready_cmd)
unset(_ff_make_shell_arg)
unset(_ff_build_in_source)
unset(_ff_patch_cmd)
unset(_ff_deps)
unset(_ff_src_lock_cmd)
unset(_ff_zlib_lock_cmd)
unset(_ff_vorbis_lock_cmd)
unset(_ff_vorbis_deps)
unset(_ff_ssl_dep)
unset(_ff_winrsp_lock_cmd)
unset(_ff_prefix_ready)
unset(_ff_pinned_version)
