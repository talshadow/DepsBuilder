# deps-build/cmake/Common.cmake
#
# Shared utilities for building third-party libraries via ExternalProject. Included automatically by
# ExternalDeps.cmake - do not include directly.
#
# Variables / cache entries: BUILD_ROOT                 - root build directory (~/build)
# EXTERNAL_INSTALL_PREFIX    - install prefix of the EP artifacts EP_SOURCES_DIR             - cache
# directory of downloaded sources EP_PREBUILT_PREFIX         - read-only prefix with prebuilt
# artifacts USE_ORIGIN_RPATH           - embed $ORIGIN rpath _EP_NPROC                  - number of
# parallel jobs _EP_MAKE_PROGRAM           - make for autotools EPs (Windows: find_program(),
# otherwise the literal "make") _EP_WINDOWS_BASH           - bash.exe by its 8.3 short name
# (Windows-native autotools; avoids a SHELL path containing a space) _EP_WINDOWS_GIT_USR_BIN    -
# directory with uname.exe/echo.exe (Git\usr\bin, ICU build step)
#
# Functions: ep_cmake_args()                  - builds CMake arguments for an EP
# ep_imported_library()            - SHARED IMPORTED target ep_imported_interface()          -
# INTERFACE IMPORTED target (header-only) ep_imported_library_from_ep()    - SHARED IMPORTED +
# dependency on the EP ep_imported_interface_from_ep()  - INTERFACE IMPORTED + dependency on the EP
# ep_lib_source_resolve()          - resolves the OFF/SYSTEM/AUTO/BUILD strategy ep_find_scope() -
# CMAKE_ARGS for the search priority ep_find_or_build()               - shared first step for
# Lib*.cmake ep_find_system()                 - find_package in the system (not in the EP prefix)
# ep_resolve_prefix()              - choice between the prebuilt and the build prefix
# ep_prefix_ready()                - readiness marker check (EpReadiness) ep_mark_ready_command() -
# generates the marker-writing command (EpReadiness) ep_forget_prefix_cache_vars()    - drops stale
# cache variables (EpReadiness) ep_target_add_compile_deps()     - ORDER_ONLY dependency of the
# compile steps ep_track_cmake_file()            - rebuild when Lib*.cmake changes ep_prestamp_git()
# - skip git fetch if the sources are up to date _ep_collect_deps(FOR)            - list of existing
# EP targets

cmake_minimum_required(VERSION 3.28)

# Directory of the recipe tree - ${CMAKE_CURRENT_LIST_DIR}/.. (deps-build/). DEPS_BUILD_DIR, if set
# externally, must point at the same tree: mixed recipe trees are forbidden.
cmake_path(NORMAL_PATH CMAKE_CURRENT_LIST_DIR OUTPUT_VARIABLE _ep_common_dir)
file(REAL_PATH "${_ep_common_dir}/.." _ep_deps_build_dir_self)
if (NOT DEFINED DEPS_BUILD_DIR)
    set(DEPS_BUILD_DIR "${_ep_deps_build_dir_self}")
else ()
    file(REAL_PATH "${DEPS_BUILD_DIR}" _ep_deps_build_dir_given)
    set(_ep_deps_build_cmp_self "${_ep_deps_build_dir_self}")
    if (CMAKE_HOST_WIN32)
        string(TOLOWER "${_ep_deps_build_dir_given}" _ep_deps_build_dir_given)
        string(TOLOWER "${_ep_deps_build_cmp_self}" _ep_deps_build_cmp_self)
    endif ()
    if (NOT "${_ep_deps_build_dir_given}" STREQUAL "${_ep_deps_build_cmp_self}")
        message(
            FATAL_ERROR
                "[ExternalDeps] DEPS_BUILD_DIR='${DEPS_BUILD_DIR}' != recipe tree '${_ep_deps_build_dir_self}' — mixed recipe trees; unset DEPS_BUILD_DIR or point it at ${_ep_deps_build_dir_self}"
        )
    endif ()
endif ()
list(APPEND CMAKE_MODULE_PATH "${DEPS_BUILD_DIR}/cmake/find")

include(ExternalProject)
include(ProcessorCount)

if (DEFINED _EP_COMMON_INCLUDED)
    return()
endif ()
set(_EP_COMMON_INCLUDED TRUE)

# Inputs read from the including project. Each has an explicit default so that deps-build can be
# included standalone; the including project sets them as plain variables before including
# ExternalDeps.cmake.
foreach (
    _ep_input
    EP_BUILD_GUI
    EP_BUILD_TESTS
    EP_BUILD_INTEGRATION_TESTS
    EP_BUILD_BENCHMARKS
    EP_ENABLE_LTO
    EP_USE_CCACHE
    EP_ENABLE_TRACY
    EP_HARDEN_ASAN_DLLS)
    if (NOT DEFINED ${_ep_input})
        # The GUI stack and LTO are on unless the including project or a configuration turns them off.
        if (_ep_input STREQUAL "EP_BUILD_GUI" OR _ep_input STREQUAL "EP_ENABLE_LTO")
            set(${_ep_input} ON)
        else ()
            set(${_ep_input} OFF)
        endif ()
    endif ()
endforeach ()
unset(_ep_input)
if (EP_USE_CCACHE AND NOT DEFINED CCACHE_PROGRAM)
    find_program(CCACHE_PROGRAM ccache)
endif ()

# Absolute path to EpLockedCommand.cmake - captured here (file scope), NOT inside ep_lock_command():
# CMAKE_CURRENT_LIST_DIR in a function body resolves relative to the CALLER's file, not the file
# that defines the function (verified empirically on CMake 4.4.2).
set(_EP_LOCKED_COMMAND_SCRIPT "${CMAKE_CURRENT_LIST_DIR}/EpLockedCommand.cmake")

# ---------------------------------------------------------------------------
# Platform detection
# ---------------------------------------------------------------------------
set(_EP_PLATFORM_LINUX FALSE)
set(_EP_PLATFORM_WINDOWS FALSE)
set(_EP_PLATFORM_MACOS FALSE)
set(_EP_PLATFORM_ANDROID FALSE)
set(_EP_PLATFORM_X86_64 FALSE)
set(_EP_PLATFORM_ARM FALSE)

if (CMAKE_SYSTEM_NAME STREQUAL "Android")
    set(_EP_PLATFORM_ANDROID TRUE)
elseif (CMAKE_SYSTEM_NAME STREQUAL "Darwin")
    set(_EP_PLATFORM_MACOS TRUE)
elseif (
    CMAKE_SYSTEM_NAME STREQUAL "Windows"
    OR MINGW
    OR WIN32)
    set(_EP_PLATFORM_WINDOWS TRUE)
else ()
    set(_EP_PLATFORM_LINUX TRUE)
endif ()

if (CMAKE_SYSTEM_PROCESSOR MATCHES "aarch64|armv[6-8]|^arm|ARM64")
    set(_EP_PLATFORM_ARM TRUE)
elseif (CMAKE_SYSTEM_PROCESSOR MATCHES "x86_64|AMD64|amd64")
    set(_EP_PLATFORM_X86_64 TRUE)
endif ()

# Declared BEFORE EpDiscriminators.cmake: there EP_TSAN and EP_ASAN affect the tree id (and thus the
# prefix).
option(EP_TSAN "TSan-instrumented third-party EPs (Linux only; separate prefix <tree>-tsan)" OFF)
option(
    EP_ASAN
    "ASan-instrumented third-party EPs (Linux gcc/clang, AppleClang, clang-cl, llvm-mingw; separate prefix <tree>-asan)"
    OFF)
if (EP_QT_TSAN)
    message(
        FATAL_ERROR
            "[ExternalDeps] EP_QT_TSAN is no longer supported, use EP_TSAN: pass -UEP_QT_TSAN -DEP_TSAN=ON"
    )
endif ()

include("${CMAKE_CURRENT_LIST_DIR}/EpIdentity.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/EpWindowsPath.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/ClangClAsanRuntime.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/EpDiscriminators.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/EpReadiness.cmake")

# Mutual exclusion of the sanitizer options: checked before the toolchain classifier, so a mixed
# marker never reaches it. Each pair has its own message; this is the only owner of the rule.
if (EP_ASAN AND EP_TSAN)
    message(
        FATAL_ERROR
            "[ExternalDeps] EP_ASAN and EP_TSAN cannot be enabled at the same time: the third-party prefix is instrumented for one sanitizer only — turn one of them off"
    )
endif ()
if (EP_ASAN AND EP_QT_ASAN)
    message(
        FATAL_ERROR
            "[ExternalDeps] EP_ASAN already instruments Qt (and every other from-source EP); EP_QT_ASAN is the MSVC-ABI Qt-only option — turn one of them off"
    )
endif ()
if (EP_TSAN AND EP_QT_ASAN)
    message(
        FATAL_ERROR
            "[ExternalDeps] EP_TSAN and EP_QT_ASAN cannot be enabled at the same time: the third-party prefix is instrumented for one sanitizer only — turn one of them off"
    )
endif ()

# Toolchain kind of the requested sanitizer (EpDiscriminators.cmake has just computed the marker and
# _EP_ABI_FAMILY, nothing has used the tree id yet). asanqt and mixed markers are classified as
# none.
ep_sanitizer_for_toolchain(_EP_TOOLCHAIN_SANITIZER "${_EP_SANITIZER_MARKER}")
ep_sanitizer_toolchain_kind(
    _EP_SANITIZER_KIND
    _ep_kind_error
    "${_EP_TOOLCHAIN_SANITIZER}"
    "${CMAKE_SYSTEM_NAME}"
    "${CMAKE_CXX_COMPILER_ID}"
    "${CMAKE_CXX_COMPILER_FRONTEND_VARIANT}"
    "${_EP_ABI_FAMILY}"
    "${CMAKE_CROSSCOMPILING}")
if (_ep_kind_error)
    message(FATAL_ERROR "[ExternalDeps] ${_ep_kind_error}")
endif ()
unset(_ep_kind_error)

# ---------------------------------------------------------------------------
# BUILD_ROOT
# ---------------------------------------------------------------------------
if (NOT DEFINED BUILD_ROOT OR BUILD_ROOT STREQUAL "")
    set(BUILD_ROOT
        "$ENV{HOME}/build"
        CACHE PATH "Build root directory")
endif ()
# Normalize backslashes to forward slashes. $env{USERPROFILE} on Windows gives C:\Users\x - corrupts
# autotools (LAME, FFmpeg, ICU) configure --prefix when passed through Git-for-Windows/MSYS2 sh
# (backslashes get stripped as escape sequences), and corrupts per-tree Boost SOURCE_DIR.
string(REPLACE "\\" "/" BUILD_ROOT "${BUILD_ROOT}")
set(BUILD_ROOT
    "${BUILD_ROOT}"
    CACHE PATH "Build root directory" FORCE)

# ---------------------------------------------------------------------------
# EP_BUILD_TYPE - sticky CACHE STRING, independent of the CMAKE_BUILD_TYPE of our code. The MSVC ABI
# is the only exception; ASan/TSan are NOT exceptions.
# ---------------------------------------------------------------------------
ep_compute_thirdparty_build_type(_ep_tp_type _ep_tp_status "${_EP_ABI_FAMILY}"
                                 "${CMAKE_BUILD_TYPE}")
set(EP_BUILD_TYPE
    "${_ep_tp_type}"
    CACHE STRING "Build type for third-party (independent of CMAKE_BUILD_TYPE; -U to reset)")
if (_ep_tp_status STREQUAL "FALLBACK_EMPTY")
    message(
        WARNING
            "[ExternalDeps] CMAKE_BUILD_TYPE is empty under the MSVC ABI — third-party build type fell back to RelWithDebInfo"
    )
endif ()
unset(_ep_tp_type)
unset(_ep_tp_status)

# The variant of this configure (<build type>[-<sanitizer>]): computed once, read by the identity
# check and by the readiness init.
ep_compute_variant(_EP_VARIANT "${EP_BUILD_TYPE}" "${_EP_SANITIZER_MARKER}")

# ---------------------------------------------------------------------------
# EXTERNAL_INSTALL_PREFIX - derived prefix, the canonical "derived cache value" pattern.
# Classification runs on EVERY configure (not only the first) by comparing the current cache value
# with the last one written by US (_EP_PREFIX_LAST_AUTOGEN, CACHE INTERNAL) - so a later
# -DEXTERNAL_INSTALL_PREFIX= on an already configured tree is not overwritten by the next configure.
# ---------------------------------------------------------------------------
set(EXTERNAL_INSTALL_PREFIX
    ""
    CACHE PATH "Install prefix of the EP artifacts")

ep_compute_external_prefix(_ep_prefix_derived "${BUILD_ROOT}" "${CMAKE_PROJECT_NAME}"
                           "${_EP_TREE_ID}" "${EP_BUILD_TYPE}")
ep_compute_legacy_prefix(_ep_prefix_legacy "${BUILD_ROOT}" "${CMAKE_PROJECT_NAME}" "${_EP_TREE_ID}"
                         "${CMAKE_BUILD_TYPE}")

# Normalize BEFORE comparing: backslashes -> forward slashes, then cmake_path(NORMAL_PATH) on both
# sides of every STREQUAL (CMake normalizes CACHE PATH entries; without this ".../gcc/" vs
# ".../gcc" would give a false EXTERNAL). Requires CMake >= 3.20; the project requires 3.28.
string(REPLACE "\\" "/" _ep_prefix_derived "${_ep_prefix_derived}")
string(REPLACE "\\" "/" _ep_prefix_legacy "${_ep_prefix_legacy}")
cmake_path(NORMAL_PATH _ep_prefix_derived)
cmake_path(NORMAL_PATH _ep_prefix_legacy)

set(_ep_prefix_cached "${EXTERNAL_INSTALL_PREFIX}")
if (NOT _ep_prefix_cached STREQUAL "")
    string(REPLACE "\\" "/" _ep_prefix_cached "${_ep_prefix_cached}")
    cmake_path(NORMAL_PATH _ep_prefix_cached)
endif ()
set(_ep_prefix_last "${_EP_PREFIX_LAST_AUTOGEN}")
if (NOT _ep_prefix_last STREQUAL "")
    string(REPLACE "\\" "/" _ep_prefix_last "${_ep_prefix_last}")
    cmake_path(NORMAL_PATH _ep_prefix_last)
endif ()

ep_classify_prefix_source(_ep_prefix_class "${_ep_prefix_cached}" "${_ep_prefix_last}"
                          "${_ep_prefix_derived}" "${_ep_prefix_legacy}")

if (_ep_prefix_class STREQUAL "LEGACY")
    # Migration code, remove after 2026-12: one-shot (after this configure _EP_PREFIX_LAST_AUTOGEN
    # is non-empty, so the LEGACY branch is no longer reachable for this tree).
    message(STATUS "[ExternalDeps] Prefix schema 1→2, old tree orphaned: ${_ep_prefix_cached}")
endif ()

if (_ep_prefix_class STREQUAL "DERIVED" OR _ep_prefix_class STREQUAL "LEGACY")
    set(EXTERNAL_INSTALL_PREFIX
        "${_ep_prefix_derived}"
        CACHE PATH "Install prefix of the EP artifacts" FORCE)
    set(_EP_PREFIX_LAST_AUTOGEN
        "${_ep_prefix_derived}"
        CACHE INTERNAL "Last auto-generated EXTERNAL_INSTALL_PREFIX")
endif ()
# EXTERNAL -> leave EXTERNAL_INSTALL_PREFIX alone and do not update _EP_PREFIX_LAST_AUTOGEN (this is
# what makes a user override survive subsequent configures).

unset(_ep_prefix_derived)
unset(_ep_prefix_legacy)
unset(_ep_prefix_cached)
unset(_ep_prefix_last)
unset(_ep_prefix_class)

file(MAKE_DIRECTORY "${EXTERNAL_INSTALL_PREFIX}")
message(STATUS "[ExternalDeps] Install prefix: ${EXTERNAL_INSTALL_PREFIX}")

# ---------------------------------------------------------------------------
# Configure lock - GUARD PROCESS without the DIRECTORY option (with DIRECTORY CMake treats the
# argument as a directory and locks <path>/cmake.lock - FATAL_ERROR on the very first configure).
# The paired release is at the end of ExternalDeps.cmake. GUARD PROCESS = RAII: an abnormal
# FATAL_ERROR in any Lib*.cmake also releases the lock.
# ---------------------------------------------------------------------------
file(
    LOCK "${EXTERNAL_INSTALL_PREFIX}/.superbuild.lock"
    GUARD PROCESS
    TIMEOUT 1800
    RESULT_VARIABLE _ep_lock_rc)
if (NOT _ep_lock_rc EQUAL 0)
    message(
        FATAL_ERROR
            "[ExternalDeps] Failed to acquire .superbuild.lock within 1800s (rc=${_ep_lock_rc}) — is another configure holding the lock for too long?"
    )
endif ()
unset(_ep_lock_rc)

# _ep_read_prefix_sanitizer(<out_s> <out_err> <prefix>)
#
# The sanitizer a prefix is instrumented for: none, tsan or asan. Only the marker names .ep-tsan,
# .ep-asan and a pre-rename marker (.<prefix>ep-tsan) count (the glob `.*ep-<s>`); each one is
# parsed. Markers of two different sanitizers are an error ("mixed"), as is any marker the parser
# rejects.
function (_ep_read_prefix_sanitizer out_s out_err prefix)
    file(GLOB _markers "${prefix}/.*ep-tsan" "${prefix}/.*ep-asan")
    set(_found "")
    set(_error "")
    foreach (_marker IN LISTS _markers)
        file(READ "${_marker}" _content)
        get_filename_component(_name "${_marker}" NAME)
        ep_parse_sanitizer_marker(_parsed _parse_error "${_name}" "${_content}")
        if (_parse_error)
            set(_error "marker error: ${_parse_error}")
            break()
        endif ()
        if (_found AND NOT _found STREQUAL _parsed)
            set(_error "mixed sanitizer markers (.ep-${_found} and .ep-${_parsed}) in the prefix")
            break()
        endif ()
        set(_found "${_parsed}")
    endforeach ()
    if (_error OR NOT _found)
        set(_found none)
    endif ()
    set(${out_s}
        "${_found}"
        PARENT_SCOPE)
    set(${out_err}
        "${_error}"
        PARENT_SCOPE)
endfunction ()

# ---------------------------------------------------------------------------
# EP_PREBUILT_PREFIX
# ---------------------------------------------------------------------------
set(EP_PREBUILT_PREFIX
    ""
    CACHE PATH "Read-only prefix with prebuilt EP artifacts (optional)")
if (EP_PREBUILT_PREFIX)
    if (NOT IS_DIRECTORY "${EP_PREBUILT_PREFIX}")
        message(
            WARNING
                "[ExternalDeps] EP_PREBUILT_PREFIX='${EP_PREBUILT_PREFIX}' does not exist — ignored"
        )
        set(EP_PREBUILT_PREFIX
            ""
            CACHE PATH "" FORCE)
    else ()
        message(STATUS "[ExternalDeps] Prebuilt prefix: ${EP_PREBUILT_PREFIX}")
    endif ()
endif ()

# Phase 1 of the prebuilt verification, in this order: a declared platform; the sanitizer marker of
# the prefix; stamps present when a sanitizer is requested; every stamp names the requested variant,
# sanitizer and platform. Phase 2 (ep_check_prebuilt_stamps) runs at the end of ExternalDeps.cmake.
# _EP_PREBUILT_VERIFIED lets the cache check in ep_lib_source_resolve() accept paths inside the
# prefix.
set(_EP_PREBUILT_VERIFIED OFF)
if (EP_PREBUILT_PREFIX)
    if ("${EP_PLATFORM}" STREQUAL "")
        message(
            FATAL_ERROR
                "[ExternalDeps] a prebuilt prefix is accepted only for a declared platform: set EP_PLATFORM or pass -UEP_PREBUILT_PREFIX (a ready ClangBuildAnalyzer binary is found on PATH with CLANG_BUILD_ANALYZER_SOURCE=SYSTEM)"
        )
    endif ()
    _ep_read_prefix_sanitizer(_ep_prebuilt_sanitizer _ep_prebuilt_marker_error
                              "${EP_PREBUILT_PREFIX}")
    if (_ep_prebuilt_marker_error)
        message(
            FATAL_ERROR
                "[ExternalDeps] EP_PREBUILT_PREFIX: ${_ep_prebuilt_marker_error}: ${EP_PREBUILT_PREFIX}"
        )
    endif ()
    file(GLOB _ep_prebuilt_stamps "${EP_PREBUILT_PREFIX}/.*ep-ready/*.stamp")
    set(_ep_prebuilt_has_stamps FALSE)
    if (_ep_prebuilt_stamps)
        set(_ep_prebuilt_has_stamps TRUE)
    endif ()
    ep_check_sanitizer_prefix(_ep_prebuilt_error "${_EP_TOOLCHAIN_SANITIZER}"
                              "${_ep_prebuilt_sanitizer}" ${_ep_prebuilt_has_stamps})
    if (_ep_prebuilt_error)
        message(
            FATAL_ERROR
                "[ExternalDeps] EP_PREBUILT_PREFIX: ${_ep_prebuilt_error}: ${EP_PREBUILT_PREFIX}")
    endif ()
    if (NOT "${_EP_SANITIZER_MARKER}" STREQUAL "none" AND NOT _ep_prebuilt_has_stamps)
        message(
            FATAL_ERROR
                "[ExternalDeps] EP_PREBUILT_PREFIX: instrumentation of the prebuilt prefix cannot be verified (no stamps): ${EP_PREBUILT_PREFIX}"
        )
    endif ()
    _ep_scan_prefix_stamps(_ep_prebuilt_diffs "${EP_PREBUILT_PREFIX}" "${_EP_SANITIZER_MARKER}"
                           REQUIRE_FIELDS ON)
    if (_ep_prebuilt_diffs)
        list(JOIN _ep_prebuilt_diffs "\n  " _ep_prebuilt_text)
        message(
            FATAL_ERROR
                "[ExternalDeps] EP_PREBUILT_PREFIX ${EP_PREBUILT_PREFIX} does not match this configure:\n  ${_ep_prebuilt_text}\nuse a prefix built for variant ${_EP_VARIANT} or pass -UEP_PREBUILT_PREFIX"
        )
    endif ()
    set(_EP_PREBUILT_VERIFIED ON)
    unset(_ep_prebuilt_sanitizer)
    unset(_ep_prebuilt_marker_error)
    unset(_ep_prebuilt_stamps)
    unset(_ep_prebuilt_has_stamps)
    unset(_ep_prebuilt_error)
    unset(_ep_prebuilt_diffs)
    unset(_ep_prebuilt_text)
endif ()

# Isolation of a sanitizer prefix - under the lock, so a parallel configure of the same prefix
# cannot slip in between the check and writing the marker. Without a requested tsan/asan nothing is
# written to the prefix. The marker globs match the current marker/stamp directory names and the
# pre-rename ones alike, so a prefix prepared by an older layout still counts as instrumented (or as
# holding stamps).
_ep_read_prefix_sanitizer(_ep_found_sanitizer _ep_marker_error "${EXTERNAL_INSTALL_PREFIX}")
if (_ep_marker_error)
    message(FATAL_ERROR "[ExternalDeps] ${_ep_marker_error}: ${EXTERNAL_INSTALL_PREFIX}")
endif ()
file(GLOB _ep_prefix_stamps "${EXTERNAL_INSTALL_PREFIX}/.*ep-ready/*.stamp")
set(_ep_prefix_has_stamps FALSE)
if (_ep_prefix_stamps)
    set(_ep_prefix_has_stamps TRUE)
endif ()
ep_check_sanitizer_prefix(_ep_prefix_error "${_EP_TOOLCHAIN_SANITIZER}" "${_ep_found_sanitizer}"
                          ${_ep_prefix_has_stamps})
if (_ep_prefix_error)
    message(FATAL_ERROR "[ExternalDeps] ${_ep_prefix_error}: ${EXTERNAL_INSTALL_PREFIX}")
endif ()
if (NOT "${_EP_TOOLCHAIN_SANITIZER}" STREQUAL "none" AND _ep_found_sanitizer STREQUAL "none")
    file(WRITE "${EXTERNAL_INSTALL_PREFIX}/.ep-${_EP_TOOLCHAIN_SANITIZER}"
         "ep-sanitizer-marker 1\nsanitizer=${_EP_TOOLCHAIN_SANITIZER}\n")
endif ()
# Stamps of an own prefix may predate the sanitizer=/platform= lines, so only what they state is
# compared.
_ep_scan_prefix_stamps(_ep_prefix_diffs "${EXTERNAL_INSTALL_PREFIX}" "${_EP_SANITIZER_MARKER}"
                       REQUIRE_FIELDS OFF)
if (_ep_prefix_diffs)
    list(JOIN _ep_prefix_diffs "\n  " _ep_prefix_text)
    message(
        FATAL_ERROR
            "[ExternalDeps] EXTERNAL_INSTALL_PREFIX ${EXTERNAL_INSTALL_PREFIX} holds stamps of another variant:\n  ${_ep_prefix_text}\nuse a separate EXTERNAL_INSTALL_PREFIX for variant ${_EP_VARIANT}"
    )
endif ()
unset(_ep_prefix_diffs)
unset(_ep_prefix_text)
unset(_ep_found_sanitizer)
unset(_ep_marker_error)
unset(_ep_prefix_stamps)
unset(_ep_prefix_has_stamps)
unset(_ep_prefix_error)

# ---------------------------------------------------------------------------
# EP_SOURCES_DIR
# ---------------------------------------------------------------------------
if (NOT DEFINED EP_SOURCES_DIR OR EP_SOURCES_DIR STREQUAL "")
    set(EP_SOURCES_DIR
        "${BUILD_ROOT}/${CMAKE_PROJECT_NAME}/external_sources"
        CACHE PATH "EP source cache directory (shared by all toolchains)")
endif ()
# Normalize backslashes to forward slashes (3.5) — SOURCE_DIR of bash-driven ffmpeg_ep/lame_ep/
# openssl_ep and per-tree Boost go through EP_SOURCES_DIR.
string(REPLACE "\\" "/" EP_SOURCES_DIR "${EP_SOURCES_DIR}")
set(EP_SOURCES_DIR
    "${EP_SOURCES_DIR}"
    CACHE PATH "EP source cache directory (shared by all toolchains)" FORCE)
file(MAKE_DIRECTORY "${EP_SOURCES_DIR}")
message(STATUS "[ExternalDeps] Sources dir: ${EP_SOURCES_DIR}")

if (EP_PREBUILT_PREFIX)
    list(PREPEND CMAKE_PREFIX_PATH "${EP_PREBUILT_PREFIX}")
    list(PREPEND CMAKE_FIND_ROOT_PATH "${EP_PREBUILT_PREFIX}")
endif ()
list(PREPEND CMAKE_PREFIX_PATH "${EXTERNAL_INSTALL_PREFIX}")
list(PREPEND CMAKE_FIND_ROOT_PATH "${EXTERNAL_INSTALL_PREFIX}")

# On macOS, EP dylibs use @rpath install names, so the host executables must have ep-cache/lib in
# their build RPATH to find them at run time.
if (APPLE)
    list(APPEND CMAKE_BUILD_RPATH "${EXTERNAL_INSTALL_PREFIX}/lib")
    # LibGTest.cmake installs gtest into a SEPARATE per-CMAKE_BUILD_TYPE prefix (not into
    # EXTERNAL_INSTALL_PREFIX) - without this line GTest-linked binaries on macOS cannot find the
    # libgtest/libgmock dylibs during build-time gtest_discover_tests (seen in a real CI log:
    # "Library not loaded: @rpath/libgtest.1.18.0.dylib").
    list(APPEND CMAKE_BUILD_RPATH "${EXTERNAL_INSTALL_PREFIX}/gtest-${CMAKE_BUILD_TYPE}/lib")
    if (EP_PREBUILT_PREFIX)
        list(APPEND CMAKE_BUILD_RPATH "${EP_PREBUILT_PREFIX}/lib")
    endif ()
endif ()

if (EP_PREBUILT_PREFIX)
    set(_EP_HINT_DIRS "${EP_PREBUILT_PREFIX}" "${EXTERNAL_INSTALL_PREFIX}")
else ()
    set(_EP_HINT_DIRS "${EXTERNAL_INSTALL_PREFIX}")
endif ()

# ---------------------------------------------------------------------------
# Options
# ---------------------------------------------------------------------------
option(USE_ORIGIN_RPATH "Embed \$ORIGIN-relative RPATH into installed binaries" ON)

# The default is derived from EP_ENABLE_LTO (not an independent ON) - third-party LTO follows our
# own code unless the user/CI sets -DEP_LTO= explicitly. option() does not overwrite an already
# cached value (an explicit -DEP_LTO= wins over this default), and on the MSVC ABI the toolchain
# files (WindowsMSVC.cmake/WindowsClangCl.cmake) force EP_LTO via FORCE regardless of this default.
ep_compute_lto_default(_ep_lto_default "${EP_ENABLE_LTO}")
option(EP_LTO "Link-Time Optimization for third-party (default = EP_ENABLE_LTO)" ${_ep_lto_default})
unset(_ep_lto_default)

# The single place of the sanitizer flags for third-party: CMake EPs, b2, FFmpeg and autotools get
# them only through these variables (ep_compute_sanitizer_flags). Without EP_TSAN/EP_ASAN all are
# empty - EP commands are unchanged. CC/CXX (rather than CFLAGS/LDFLAGS) do not clobber the autoconf
# default `-g -O2`, and libtool links through $CC.
set(_EP_SANITIZER_FLAGS "")
set(_EP_SANITIZER_LINK_FLAGS "")
set(_EP_AUTOTOOLS_SANITIZER_ENV "")
if (_EP_SANITIZER_MARKER MATCHES "^(tsan|asan)$")
    set(_ep_asan_link_items "")
    if (_EP_SANITIZER_KIND STREQUAL "clang-cl")
        ep_clang_asan_link_flags(_ep_asan_link_items)
    endif ()
    ep_compute_sanitizer_flags(
        OUT_COMPILE
        _EP_SANITIZER_FLAGS
        OUT_LINK
        _EP_SANITIZER_LINK_FLAGS
        OUT_AUTOTOOLS_OK
        _ep_sanitizer_autotools_ok
        SANITIZER
        "${_EP_SANITIZER_MARKER}"
        KIND
        "${_EP_SANITIZER_KIND}"
        ASAN_LINK_ITEMS
        "${_ep_asan_link_items}"
        ANNOTATIONS_HEADER
        "${CMAKE_CURRENT_LIST_DIR}/LibcxxAsanContainerAnnotations.hpp")
    if (_ep_sanitizer_autotools_ok)
        set(_EP_AUTOTOOLS_SANITIZER_ENV "CC=${CMAKE_C_COMPILER} ${_EP_SANITIZER_FLAGS}"
                                        "CXX=${CMAKE_CXX_COMPILER} ${_EP_SANITIZER_FLAGS}")
    endif ()
    unset(_ep_asan_link_items)
    unset(_ep_sanitizer_autotools_ok)
endif ()
# Instrumented build tools and configure probes fail on leaks: ASAN_OPTIONS must switch
# LeakSanitizer off on gnu. A strict EP_PLATFORM configure stops, a local one warns.
if (EP_ASAN)
    ep_check_asan_options(_ep_asan_options_error "${_EP_SANITIZER_KIND}" "$ENV{ASAN_OPTIONS}")
    if (_ep_asan_options_error)
        if ("${EP_PLATFORM}" STREQUAL "")
            message(WARNING "[ExternalDeps] ${_ep_asan_options_error}")
        else ()
            message(FATAL_ERROR "[ExternalDeps] ${_ep_asan_options_error}")
        endif ()
    endif ()
    unset(_ep_asan_options_error)
endif ()

# ep_ep_lang_flags(<out> <LANG>): the value of -DCMAKE_<LANG>_FLAGS= of a CMake EP (empty = do not
# pass -D).
function (ep_ep_lang_flags out lang)
    ep_compute_ep_lang_flags(
        _eel_flags
        IS_MACOS
        "${_EP_PLATFORM_MACOS}"
        FORWARDED
        "${CMAKE_${lang}_FLAGS}"
        INIT
        "${CMAKE_${lang}_FLAGS_INIT}"
        SANITIZER
        "${_EP_SANITIZER_FLAGS}")
    set(${out}
        "${_eel_flags}"
        PARENT_SCOPE)
endfunction ()

# ---------------------------------------------------------------------------
# Toolchain identity and the strict EP_PLATFORM mode
#
# EP_PLATFORM names a platform declared in the dependency graph; the configure must then match it
# (toolchain_id, toolchain_file, cross, EP_LTO, variant, and at the end the source modes - see
# ep_check_platform_sources()). EP_TOOLCHAIN_ID overrides the detected id of a local build. Without
# EP_PLATFORM nothing is compared and the graph is not loaded yet.
# ---------------------------------------------------------------------------
include("${CMAKE_CURRENT_LIST_DIR}/EpTextScan.cmake")
set(EP_PLATFORM
    ""
    CACHE STRING "Platform of the dependency graph the configure must match (strict mode)")
set(EP_TOOLCHAIN_ID
    ""
    CACHE STRING "Overrides the detected toolchain id of a local build")
set(EP_GRAPH_FILE
    "${DEPS_BUILD_DIR}/graph/ep-graph.json"
    CACHE FILEPATH "Dependency graph file")
set(EP_GRAPH_ROOT
    ""
    CACHE PATH "Root of the graph paths (empty = <directory of EP_GRAPH_FILE>/..)")

# _ep_detect_toolchain_id(<out>): the id of the compiler toolchain of this configure. Reads
# EP_PLATFORM (strict mode turns every doubt into FATAL_ERROR instead of WARNING).
function (_ep_detect_toolchain_id out)
    set(_strict FALSE)
    if (NOT "${EP_PLATFORM}" STREQUAL "")
        set(_strict TRUE)
    endif ()
    if ("${CMAKE_CXX_COMPILER_ID}" STREQUAL "")
        if (_strict)
            message(
                FATAL_ERROR
                    "[ExternalDeps] EP_PLATFORM='${EP_PLATFORM}' needs a C++ compiler, but CMAKE_CXX_COMPILER_ID is empty: enable the CXX language or unset EP_PLATFORM"
            )
        endif ()
        set(${out}
            unknown
            PARENT_SCOPE)
        return()
    endif ()

    if (NOT "${CMAKE_C_COMPILER_ID}" STREQUAL ""
        AND (NOT "${CMAKE_C_COMPILER_ID}" STREQUAL "${CMAKE_CXX_COMPILER_ID}"
             OR NOT "${CMAKE_C_COMPILER_VERSION}" STREQUAL "${CMAKE_CXX_COMPILER_VERSION}"))
        set(_pair
            "C compiler '${CMAKE_C_COMPILER_ID} ${CMAKE_C_COMPILER_VERSION}' differs from C++ compiler '${CMAKE_CXX_COMPILER_ID} ${CMAKE_CXX_COMPILER_VERSION}'"
        )
        if (_strict)
            message(
                FATAL_ERROR
                    "[ExternalDeps] EP_PLATFORM='${EP_PLATFORM}': ${_pair}; use one toolchain for C and CXX"
            )
        endif ()
        message(
            WARNING
                "[ExternalDeps] ${_pair}; the toolchain id is taken from the C++ compiler; set EP_TOOLCHAIN_ID or align CC/CXX"
        )
    endif ()

    set(_dist "")
    if (DEFINED _EP_GCC_DIST)
        set(_dist "${_EP_GCC_DIST}")
    endif ()

    set(_sdk "")
    set(_mt "")
    if ("${CMAKE_SYSTEM_NAME}" STREQUAL "Darwin")
        set(_sdk_json "")
        if (NOT "${CMAKE_OSX_SYSROOT}" STREQUAL "" AND EXISTS
                                                       "${CMAKE_OSX_SYSROOT}/SDKSettings.json")
            file(READ "${CMAKE_OSX_SYSROOT}/SDKSettings.json" _sdk_text)
            ep_json_get("${_sdk_text}" _sdk_json _sdk_ok Version)
        endif ()
        set(_xcrun_rc "not run")
        set(_xcrun_out "")
        if ("${_sdk_json}" STREQUAL "")
            set(_xcrun_cmd xcrun)
            if (NOT "${CMAKE_OSX_SYSROOT}" STREQUAL "")
                list(APPEND _xcrun_cmd --sdk "${CMAKE_OSX_SYSROOT}")
            endif ()
            list(APPEND _xcrun_cmd --show-sdk-version)
            execute_process(
                COMMAND ${_xcrun_cmd}
                RESULT_VARIABLE _xcrun_rc
                OUTPUT_VARIABLE _xcrun_out
                ERROR_QUIET
                TIMEOUT 30)
        endif ()
        ep_pick_macos_sdk_version(
            _sdk
            _sdk_error
            "${CMAKE_OSX_SYSROOT}"
            "${_sdk_json}"
            "${_xcrun_rc}"
            "${_xcrun_out}"
            "${CMAKE_OSX_DEPLOYMENT_TARGET}")
        if (NOT "${_sdk_error}" STREQUAL "")
            if (_strict)
                message(
                    FATAL_ERROR
                        "[ExternalDeps] EP_PLATFORM='${EP_PLATFORM}': ${_sdk_error}; fix xcrun/SDK or set EP_TOOLCHAIN_ID"
                )
            endif ()
            message(
                WARNING
                    "[ExternalDeps] ${_sdk_error}; the +sdk/+mt tokens are left out of the toolchain id; set EP_TOOLCHAIN_ID or fix xcrun/SDK"
            )
            set(_sdk "")
        else ()
            set(_mt "${CMAKE_OSX_DEPLOYMENT_TARGET}")
        endif ()
    endif ()

    ep_format_toolchain_id(
        _id
        "${CMAKE_CXX_COMPILER_ID}"
        "${CMAKE_CXX_COMPILER_VERSION}"
        DIST
        "${_dist}"
        SDK
        "${_sdk}"
        DEPLOYMENT_TARGET
        "${_mt}")
    set(${out}
        "${_id}"
        PARENT_SCOPE)
endfunction ()

# _ep_normalize_graph_path(<out> <path> <base>): absolute, forward slashes, lower case on a Windows
# host - the form two toolchain file paths are compared in.
function (_ep_normalize_graph_path out path base)
    set(_norm "")
    if (NOT "${path}" STREQUAL "")
        string(REPLACE "\\" "/" _p "${path}")
        file(REAL_PATH "${_p}" _norm BASE_DIRECTORY "${base}")
        string(REPLACE "\\" "/" _norm "${_norm}")
        if (CMAKE_HOST_WIN32)
            string(TOLOWER "${_norm}" _norm)
        endif ()
    endif ()
    set(${out}
        "${_norm}"
        PARENT_SCOPE)
endfunction ()

# _ep_check_platform_identity(<toolchain_id>): loads the graph and compares the platform EP_PLATFORM
# with this configure; every difference is listed in one FATAL_ERROR.
function (_ep_check_platform_identity toolchain_id)
    if (NOT EXISTS "${EP_GRAPH_FILE}")
        message(
            FATAL_ERROR
                "[ExternalDeps] EP_GRAPH_FILE='${EP_GRAPH_FILE}' not found; regenerate: cmake -P deps-build/scripts/ep-graph-generate.cmake"
        )
    endif ()
    file(REAL_PATH "${EP_GRAPH_FILE}" _graph)
    set(_root "${EP_GRAPH_ROOT}")
    if ("${_root}" STREQUAL "")
        get_filename_component(_graph_dir "${_graph}" DIRECTORY)
        set(_root "${_graph_dir}/..")
    endif ()
    file(REAL_PATH "${_root}" _root)

    include("${CMAKE_CURRENT_FUNCTION_LIST_DIR}/EpGraph.cmake")
    ep_graph_load("${_graph}" ROOT "${_root}")
    ep_graph_platform_record(_rec "${EP_PLATFORM}" VARIANT "${_EP_VARIANT}")

    _epg_rec(_want_tid "${_rec}" toolchain_id)
    _epg_rec(_want_cross "${_rec}" cross)
    _epg_rec(_want_lto "${_rec}" ep_lto)
    # A sanitizer variant is built without LTO whatever the platform declares (builder-leg.sh).
    if (EP_ASAN OR EP_TSAN)
        set(_want_lto OFF)
    endif ()
    _epg_rec(_want_variants "${_rec}" variants)

    # The graph does not keep the toolchain_file of a platform: read it from the JSON.
    ep_read_text_lf("${_graph}" _json)
    set(_want_tf "")
    string(
        JSON
        _tf_type
        ERROR_VARIABLE
        _tf_err
        TYPE
        "${_json}"
        platforms
        "${EP_PLATFORM}"
        toolchain_file)
    if (_tf_err STREQUAL "NOTFOUND" AND _tf_type STREQUAL "STRING")
        string(
            JSON
            _want_tf
            GET
            "${_json}"
            platforms
            "${EP_PLATFORM}"
            toolchain_file)
    endif ()
    _ep_normalize_graph_path(_want_tf_norm "${_want_tf}" "${_root}")
    _ep_normalize_graph_path(_have_tf_norm "${CMAKE_TOOLCHAIN_FILE}" "${CMAKE_SOURCE_DIR}")

    if (_EP_AUTOTOOLS_CROSS)
        set(_have_cross ON)
    else ()
        set(_have_cross OFF)
    endif ()
    set(_have_lto OFF)
    if ("${EP_LTO}")
        set(_have_lto ON)
    endif ()
    set(_have_variant "${_EP_VARIANT}")

    set(_diff "")
    if (NOT "${toolchain_id}" STREQUAL "${_want_tid}")
        string(APPEND _diff
               "\n  - toolchain_id: platform='${_want_tid}' configure='${toolchain_id}'")
    endif ()
    if (NOT "${_have_tf_norm}" STREQUAL "${_want_tf_norm}")
        string(APPEND _diff
               "\n  - toolchain_file: platform='${_want_tf_norm}' configure='${_have_tf_norm}'")
    endif ()
    if (NOT "${_have_cross}" STREQUAL "${_want_cross}")
        string(APPEND _diff "\n  - cross: platform='${_want_cross}' configure='${_have_cross}'")
    endif ()
    if (NOT "${_have_lto}" STREQUAL "${_want_lto}")
        string(APPEND _diff "\n  - ep_lto: platform='${_want_lto}' configure='${_have_lto}'")
    endif ()
    if (NOT "${_have_variant}" IN_LIST _want_variants)
        string(
            APPEND _diff
            "\n  - variant: '${_have_variant}' is not in the platform variants '${_want_variants}'")
    endif ()
    if (NOT "${_diff}" STREQUAL "")
        message(
            FATAL_ERROR
                "[ExternalDeps] EP_PLATFORM='${EP_PLATFORM}' does not match this configure:${_diff}\nupdate deps-build/platforms/${EP_PLATFORM}.json and regenerate the graph, or fix the runner image"
        )
    endif ()

    set_property(GLOBAL PROPERTY _EP_CHECK_GRAPH "${_graph}")
    set_property(GLOBAL PROPERTY _EP_CHECK_ROOT "${_root}")
    set_property(GLOBAL PROPERTY _EP_CHECK_REC "${_rec}")
endfunction ()

if (NOT "${EP_PLATFORM}" STREQUAL "" AND NOT "${EP_TOOLCHAIN_ID}" STREQUAL "")
    message(
        FATAL_ERROR
            "[ExternalDeps] EP_PLATFORM='${EP_PLATFORM}' together with EP_TOOLCHAIN_ID='${EP_TOOLCHAIN_ID}': the override would hide the platform check; pass -UEP_TOOLCHAIN_ID"
    )
endif ()
if ("${EP_TOOLCHAIN_ID}" STREQUAL "")
    _ep_detect_toolchain_id(_EP_TOOLCHAIN_ID)
    set(_ep_toolchain_id_source "detected")
else ()
    set(_EP_TOOLCHAIN_ID "${EP_TOOLCHAIN_ID}")
    set(_ep_toolchain_id_source "EP_TOOLCHAIN_ID")
endif ()
message(
    STATUS
        "[ExternalDeps]   toolchain_id            = ${_EP_TOOLCHAIN_ID} (${_ep_toolchain_id_source})"
)
unset(_ep_toolchain_id_source)

# _ep_init_readiness(<toolchain_id>): loads the dependency graph (always, not only with EP_PLATFORM)
# and sets the identity of this configure for ep_prefix_ready()/ep_mark_ready_command(): the
# declared record of EP_PLATFORM, or a local record made from this configure.
function (_ep_init_readiness toolchain_id)
    if (NOT EXISTS "${EP_GRAPH_FILE}")
        message(
            FATAL_ERROR
                "[ExternalDeps] EP_GRAPH_FILE='${EP_GRAPH_FILE}' not found; regenerate: cmake -P deps-build/scripts/ep-graph-generate.cmake"
        )
    endif ()
    file(REAL_PATH "${EP_GRAPH_FILE}" _graph)
    _ep_graph_load_for("${_graph}" "${EP_GRAPH_ROOT}")
    set(_variant "${_EP_VARIANT}")
    if (NOT "${EP_PLATFORM}" STREQUAL "")
        ep_graph_platform_record(_rec "${EP_PLATFORM}" VARIANT "${_EP_VARIANT}")
    else ()
        set(_tf "")
        # A toolchain file that does not exist (a fixture without a real one) has no content to
        # hash.
        if (NOT "${CMAKE_TOOLCHAIN_FILE}" STREQUAL "")
            set(_tf_in "${CMAKE_TOOLCHAIN_FILE}")
            cmake_path(ABSOLUTE_PATH _tf_in BASE_DIRECTORY "${CMAKE_SOURCE_DIR}" NORMALIZE)
            if (EXISTS "${_tf_in}")
                _ep_normalize_graph_path(_tf "${_tf_in}" "${CMAKE_SOURCE_DIR}")
            endif ()
        endif ()
        if (CMAKE_CROSSCOMPILING)
            set(_cross ON)
        else ()
            set(_cross OFF)
        endif ()
        if (NOT EP_LTO)
            set(_lto OFF)
        else ()
            set(_lto ON)
        endif ()
        ep_graph_local_record(
            _rec
            TOOLCHAIN_FILE
            "${_tf}"
            TOOLCHAIN_ID
            "${toolchain_id}"
            CROSS
            ${_cross}
            EP_LTO
            ${_lto})
    endif ()
    ep_readiness_init(
        GRAPH
        "${_graph}"
        ROOT
        "${EP_GRAPH_ROOT}"
        RECORD
        "${_rec}"
        VARIANT
        "${_variant}"
        SANITIZER
        "${_EP_SANITIZER_MARKER}")

    # Every file the hashes depend on re-runs the configure when it changes.
    if (NOT CMAKE_SCRIPT_MODE_FILE)
        _epg_get(_pins_file PINS_FILE)
        _epg_get(_common COMMON_FILES)
        _epg_get(_nodes NODES)
        set(_hashed "${_graph}")
        foreach (_rel IN LISTS _pins_file _common)
            _epg_abs(_abs "${_rel}")
            list(APPEND _hashed "${_abs}")
        endforeach ()
        foreach (_node IN LISTS _nodes)
            _epg_get(_recipe N_${_node}_recipe)
            _epg_get(_files N_${_node}_files)
            foreach (_rel IN LISTS _recipe _files)
                _epg_abs(_abs "${_rel}")
                list(APPEND _hashed "${_abs}")
            endforeach ()
        endforeach ()
        list(REMOVE_DUPLICATES _hashed)
        set_property(
            DIRECTORY
            APPEND
            PROPERTY CMAKE_CONFIGURE_DEPENDS ${_hashed})
    endif ()
endfunction ()

_ep_init_readiness("${_EP_TOOLCHAIN_ID}")
if (NOT "${EP_PLATFORM}" STREQUAL "")
    _ep_check_platform_identity("${_EP_TOOLCHAIN_ID}")
endif ()

# ep_check_platform_sources(): with EP_PLATFORM, every source_var of the graph must have in this
# configure the mode the platform declares. The mode is the one ep_lib_source_resolve() stored in
# the GLOBAL property _EP_RESOLVED_<VAR> (a missing property is OFF, AUTO counts as BUILD); the
# cached <VAR> is never read. Without EP_PLATFORM nothing is compared.
function (ep_check_platform_sources)
    get_property(_rec GLOBAL PROPERTY _EP_CHECK_REC)
    if ("${_rec}" STREQUAL "")
        return()
    endif ()
    get_property(_graph GLOBAL PROPERTY _EP_CHECK_GRAPH)
    get_property(_root GLOBAL PROPERTY _EP_CHECK_ROOT)
    ep_graph_load("${_graph}" ROOT "${_root}")
    _epg_get(_vars SOURCE_VARS)
    foreach (_var IN LISTS _vars)
        _epg_source_mode(_want "${_rec}" "${_var}")
        get_property(
            _set GLOBAL
            PROPERTY "_EP_RESOLVED_${_var}"
            SET)
        set(_have OFF)
        if (_set)
            get_property(_have GLOBAL PROPERTY "_EP_RESOLVED_${_var}")
            string(TOUPPER "${_have}" _have)
            if (_have STREQUAL "AUTO")
                set(_have BUILD)
            endif ()
        endif ()
        if ("${_have}" STREQUAL "${_want}")
            continue()
        endif ()
        # A closed EP_BUILD_* gate keeps the recipe out: report the flag, not a source_var mismatch.
        set(_gate "")
        if (_var STREQUAL "QT_SOURCE" AND NOT EP_BUILD_GUI)
            set(_gate EP_BUILD_GUI)
        elseif (
            _var STREQUAL "GTEST_SOURCE"
            AND NOT EP_BUILD_TESTS
            AND NOT EP_BUILD_INTEGRATION_TESTS)
            set(_gate "EP_BUILD_TESTS/EP_BUILD_INTEGRATION_TESTS")
        elseif (_var STREQUAL "BENCHMARK_SOURCE" AND NOT EP_BUILD_BENCHMARKS)
            set(_gate EP_BUILD_BENCHMARKS)
        endif ()
        if (NOT "${_gate}" STREQUAL "" AND "${_have}" STREQUAL "OFF")
            message(
                FATAL_ERROR
                    "[ExternalDeps] EP_PLATFORM='${EP_PLATFORM}': ${_var} is '${_want}' on the platform, but ${_gate}=OFF keeps the recipe out of this configure; enable ${_gate}"
            )
        endif ()
        message(
            FATAL_ERROR
                "[ExternalDeps] EP_PLATFORM='${EP_PLATFORM}': ${_var} is '${_want}' on the platform but '${_have}' in this configure; update deps-build/platforms/${EP_PLATFORM}.json and regenerate the graph, or fix the ${_var} option"
        )
    endforeach ()
endfunction ()

# ---------------------------------------------------------------------------
# Processor count
# ---------------------------------------------------------------------------
ProcessorCount(_EP_NPROC)
if (_EP_NPROC EQUAL 0)
    set(_EP_NPROC 4)
endif ()

# ---------------------------------------------------------------------------
# _EP_AUTOTOOLS_HOST — GNU triplet for autotools --host= (set by toolchains)
# ---------------------------------------------------------------------------
if (NOT DEFINED _EP_AUTOTOOLS_HOST)
    set(_EP_AUTOTOOLS_HOST "")
endif ()

# ---------------------------------------------------------------------------
# _EP_MAKE_PROGRAM - make for autotools EPs (LAME/OpenSSL/FFmpeg/ICU). On POSIX - the literal "make"
# (always on PATH at build time). On native Windows - find_program(): a freshly installed
# `ezwinports.make` resolves in the current session only through an explicit search, not reliably
# through a bare "make" right after winget install (PATH refresh of the current session is
# unreliable). Falls back to "make" if it is not installed yet at configure time (the build step
# runs later, when PATH already contains make).
# ---------------------------------------------------------------------------
if (_EP_PLATFORM_WINDOWS)
    find_program(_EP_MAKE_PROGRAM NAMES make make.exe)
    if (NOT _EP_MAKE_PROGRAM)
        set(_EP_MAKE_PROGRAM "make")
    endif ()
else ()
    set(_EP_MAKE_PROGRAM "make")
endif ()

# ---------------------------------------------------------------------------
# _EP_WINDOWS_BASH - bash.exe for autotools configure on native Windows (ICU/LAME/OpenSSL/FFmpeg).
# Git for Windows installs into "C:\Program Files\Git" by default - the SPACE in the path breaks GNU
# Make (a Windows executable, not MSYS-aware): autoconf puts the full bash path into the `SHELL`
# variable of the generated Makefile UNESCAPED, and `make` splits "C:/Program Files/..." into
# "C:/Program" (command) + "Files/..." (argument) -> "No such file or directory". The fix is to find
# bash via find_program(), convert it to the 8.3 short name (ep_windows_short_path, no spaces) and
# use exactly that for CONFIG_SHELL/SHELL. Verified: "C:\Program Files" -> "C:\PROGRA~1", and sh.exe
# from this path runs correctly.
# ---------------------------------------------------------------------------
set(_EP_WINDOWS_BASH "")
if (_EP_PLATFORM_WINDOWS)
    find_program(_EP_WINDOWS_BASH_LONG NAMES bash bash.exe)
    if (_EP_WINDOWS_BASH_LONG)
        # The short name has forward slashes: backslashes (C:\PROGRA~1\...) break the parsing of the
        # generated ExternalProject build scripts ("Invalid character escape '\P'"), reproduced.
        ep_windows_short_path(_EP_WINDOWS_BASH "${_EP_WINDOWS_BASH_LONG}")
    endif ()
    unset(_EP_WINDOWS_BASH_LONG CACHE)
endif ()

# ---------------------------------------------------------------------------
# _EP_WINDOWS_GIT_USR_BIN - directory with uname.exe/echo.exe (Git\usr\bin - NOT Git\bin, which
# holds only bash.exe/sh.exe/git.exe) for ICU: ICU's source/config/mh-mingw64 calls `$(shell uname
# -o)` and (in recursive make rules) `echo ...` DIRECTLY, without a $(SHELL) wrapper. GNU Make
# (Windows port) bypasses SHELL= for "simple" commands without shell metacharacters and calls
# CreateProcess() directly, searching the executable on the PATH of its own process - reproduced:
# under the Qt Creator build step (make.exe is started without Git\usr\bin in PATH, unlike the
# configure step, where find_program() sees the PATH of the CMake process) both calls fail with
# "CreateProcess(...) failed" / "The system cannot find the file specified", because neither uname
# nor echo is a built-in Windows command. The fix is to find it separately via find_program (not
# derived from _EP_WINDOWS_BASH: bash.exe is in Git\bin, uname.exe/echo.exe in the neighbouring
# Git\usr\bin) and add it explicitly to PATH for the BUILD/INSTALL commands of icu_ep.
# ---------------------------------------------------------------------------
set(_EP_WINDOWS_GIT_USR_BIN "")
if (_EP_PLATFORM_WINDOWS)
    find_program(_EP_WINDOWS_UNAME NAMES uname uname.exe)
    if (_EP_WINDOWS_UNAME)
        get_filename_component(_EP_WINDOWS_GIT_USR_BIN "${_EP_WINDOWS_UNAME}" DIRECTORY)
        string(REPLACE "\\" "/" _EP_WINDOWS_GIT_USR_BIN "${_EP_WINDOWS_GIT_USR_BIN}")
    endif ()
    unset(_EP_WINDOWS_UNAME CACHE)
endif ()

# ---------------------------------------------------------------------------
# ep_find_scope(<out_var>)
# ---------------------------------------------------------------------------
function (ep_find_scope out_var)
    if (CMAKE_SYSROOT)
        set(${out_var}
            -DCMAKE_FIND_ROOT_PATH_MODE_LIBRARY=ONLY -DCMAKE_FIND_ROOT_PATH_MODE_INCLUDE=ONLY
            -DCMAKE_FIND_ROOT_PATH_MODE_PACKAGE=ONLY -DCMAKE_FIND_ROOT_PATH_MODE_PROGRAM=NEVER
            PARENT_SCOPE)
    else ()
        set(${out_var}
            -DCMAKE_FIND_ROOT_PATH_MODE_LIBRARY=BOTH -DCMAKE_FIND_ROOT_PATH_MODE_INCLUDE=BOTH
            -DCMAKE_FIND_ROOT_PATH_MODE_PACKAGE=BOTH -DCMAKE_FIND_ROOT_PATH_MODE_PROGRAM=BOTH
            PARENT_SCOPE)
    endif ()
endfunction ()

# ---------------------------------------------------------------------------
# ep_lock_command(<out_var> <lock_file> <step_name>)
#
# Builds the prefix of the EpLockedCommand.cmake command for build-time serialization of
# ExternalProject steps (install/patch) that mutate shared resources. Usage: ep_lock_command(_cmd
# "${EXTERNAL_INSTALL_PREFIX}/.superbuild.lock" sqlite_ep) ExternalProject_Add(... INSTALL_COMMAND
# ${_cmd} ${CMAKE_COMMAND} --install <BINARY_DIR>)
# ---------------------------------------------------------------------------
function (ep_lock_command out_var lock_file step_name)
    set(${out_var}
        ${CMAKE_COMMAND} -DLOCK_FILE=${lock_file} -DSTEP_NAME=${step_name} -P
        "${_EP_LOCKED_COMMAND_SCRIPT}" --
        PARENT_SCOPE)
endfunction ()

# ---------------------------------------------------------------------------
# ASLR/ASan address-space collision: editbin /DYNAMICBASE:NO /HIGHENTROPYVA:NO for every *.dll in
# EP_DLL_DIR (deps-build/patches/windows/ harden_asan_dynamicbase.cmake), shared by qtbase_ep, the
# Qt addon modules, ffmpeg_ep, openssl_ep, icu_ep. Guarded by the same .superbuild.lock, because it
# reads/writes the same EXTERNAL_INSTALL_PREFIX/bin in parallel with other EPs. Usage:
# ep_harden_asan_dynamicbase_command(_cmd ffmpeg_ep-harden) ExternalProject_Add_Step(ffmpeg_ep
# harden_asan_dynamicbase COMMAND ${_cmd} DEPENDEES install).
# ---------------------------------------------------------------------------
function (ep_harden_asan_dynamicbase_command out_var step_name)
    ep_lock_command(_harden_lock_cmd "${EXTERNAL_INSTALL_PREFIX}/.superbuild.lock" "${step_name}")
    set(${out_var}
        ${_harden_lock_cmd} ${CMAKE_COMMAND} "-DEP_DLL_DIR=${EXTERNAL_INSTALL_PREFIX}/bin" -P
        "${DEPS_BUILD_DIR}/patches/windows/harden_asan_dynamicbase.cmake"
        PARENT_SCOPE)
endfunction ()

# ---------------------------------------------------------------------------
# _ep_common_cmake_args(<out_var> <build_type> [extra -DKEY=VAL ...])
#
# Private - shared body. build_type is a parameter: ep_cmake_args() passes CMAKE_BUILD_TYPE (the
# only consumer is LibGTest.cmake), ep_thirdparty_cmake_args() passes EP_BUILD_TYPE (Lib*.cmake).
# ---------------------------------------------------------------------------
function (_ep_common_cmake_args out_var build_type)
    set(_args -DCMAKE_BUILD_TYPE=${build_type} -DCMAKE_INSTALL_PREFIX=${EXTERNAL_INSTALL_PREFIX}
              -DCMAKE_INSTALL_LIBDIR=lib -DBUILD_SHARED_LIBS=ON)

    ep_find_scope(_scope_args)
    list(APPEND _args ${_scope_args})

    if (CMAKE_TOOLCHAIN_FILE)
        get_filename_component(_toolchain_file_abs "${CMAKE_TOOLCHAIN_FILE}" ABSOLUTE BASE_DIR
                               "${CMAKE_SOURCE_DIR}")
        list(APPEND _args -DCMAKE_TOOLCHAIN_FILE=${_toolchain_file_abs})
    endif ()
    if (CMAKE_C_COMPILER)
        list(APPEND _args -DCMAKE_C_COMPILER=${CMAKE_C_COMPILER})
    endif ()
    if (CMAKE_CXX_COMPILER)
        list(APPEND _args -DCMAKE_CXX_COMPILER=${CMAKE_CXX_COMPILER})
    endif ()
    if (CMAKE_SYSROOT)
        list(APPEND _args -DCMAKE_SYSROOT=${CMAKE_SYSROOT})
    endif ()
    # macOS: propagate sysroot and architectures. Without CMAKE_OSX_SYSROOT, ExternalProject cmake
    # auto-detects the SDK on its own and may pick a different one than the main project; passing it
    # keeps both on the same SDK.
    if (CMAKE_OSX_SYSROOT)
        list(APPEND _args -DCMAKE_OSX_SYSROOT=${CMAKE_OSX_SYSROOT})
    endif ()
    if (CMAKE_OSX_ARCHITECTURES)
        list(APPEND _args "-DCMAKE_OSX_ARCHITECTURES=${CMAKE_OSX_ARCHITECTURES}")
    endif ()
    # macOS: propagate CXX/C flags. Excluded from non-macOS to avoid propagating coverage flags
    # (--coverage etc.) into EP builds. Invariant: -Werror/-WX and sanitizers of our own code
    # are strictly per-target (the application's warning and sanitizer helpers in
    # CompilerSettings.cmake). A sanitizer reaches third-party EPs through EP_TSAN/EP_ASAN via
    # ep_compute_sanitizer_flags, -Werror never. The value of -DCMAKE_<LANG>_FLAGS= is the single
    # ep_ep_lang_flags result (the macOS forwarded flags, the sanitizer flags, or both).
    foreach (_ep_lang IN ITEMS CXX C)
        ep_ep_lang_flags(_ep_lang_flags ${_ep_lang})
        if (NOT "${_ep_lang_flags}" STREQUAL "")
            list(APPEND _args "-DCMAKE_${_ep_lang}_FLAGS=${_ep_lang_flags}")
        endif ()
    endforeach ()
    if (CMAKE_FIND_ROOT_PATH)
        file(MAKE_DIRECTORY "${CMAKE_BINARY_DIR}/_ep_cfg")
        set(_ep_frp_file "${CMAKE_BINARY_DIR}/_ep_cfg/ep_find_root_path.cmake")
        # Normalize backslashes → forward slashes before writing into a CMake string literal. On
        # Windows, CMAKE_FIND_ROOT_PATH may contain native paths (e.g. D:\a\...) that CMake would
        # parse as escape sequences, causing a syntax error in the generated .cmake file.
        set(_ep_frp_path "${CMAKE_FIND_ROOT_PATH}")
        string(REPLACE "\\" "/" _ep_frp_path "${_ep_frp_path}")
        file(WRITE "${_ep_frp_file}"
             "set(CMAKE_FIND_ROOT_PATH \"${_ep_frp_path}\" CACHE STRING \"\" FORCE)\n")
        list(APPEND _args -C "${_ep_frp_file}")
        unset(_ep_frp_path)
    endif ()
    if (CMAKE_MAKE_PROGRAM)
        list(APPEND _args -DCMAKE_MAKE_PROGRAM=${CMAKE_MAKE_PROGRAM})
    endif ()
    if (CMAKE_AR)
        list(APPEND _args -DCMAKE_AR=${CMAKE_AR})
    endif ()
    if (CMAKE_RANLIB)
        list(APPEND _args -DCMAKE_RANLIB=${CMAKE_RANLIB})
    endif ()
    if (CMAKE_STRIP)
        list(APPEND _args -DCMAKE_STRIP=${CMAKE_STRIP})
    endif ()
    if (CMAKE_LINKER)
        list(APPEND _args -DCMAKE_LINKER=${CMAKE_LINKER})
    endif ()

    # Linker path to our artifacts. -Wl,-rpath-link is GNU ld only; Apple ld64 and the MSVC linker
    # do not support it. The MSVC ABI (cl.exe/link.exe, clang-cl/lld-link) understands only
    # /LIBPATH:, not -L.
    if (_EP_ABI_FAMILY STREQUAL "MSVC")
        set(_ep_linker_prefix "/LIBPATH:${EXTERNAL_INSTALL_PREFIX}/lib")
    elseif (_EP_PLATFORM_LINUX)
        set(_ep_linker_prefix "-L${EXTERNAL_INSTALL_PREFIX}/lib"
                              "-Wl,-rpath-link,${EXTERNAL_INSTALL_PREFIX}/lib")
    else ()
        set(_ep_linker_prefix "-L${EXTERNAL_INSTALL_PREFIX}/lib")
    endif ()
    ep_join_flags(_ep_linker_prefix ${_ep_linker_prefix} "${_EP_SANITIZER_LINK_FLAGS}")
    list(APPEND _args
         "-DCMAKE_SHARED_LINKER_FLAGS=${_ep_linker_prefix} ${CMAKE_SHARED_LINKER_FLAGS}"
         "-DCMAKE_EXE_LINKER_FLAGS=${_ep_linker_prefix} ${CMAKE_EXE_LINKER_FLAGS}")
    # MODULE libraries (plugins) are linked with their own variable, so an instrumented prefix needs
    # the sanitizer link flags there too.
    if (NOT "${_EP_SANITIZER_LINK_FLAGS}" STREQUAL "")
        list(APPEND _args
             "-DCMAKE_MODULE_LINKER_FLAGS=${_ep_linker_prefix} ${CMAKE_MODULE_LINKER_FLAGS}")
    endif ()
    # MSVC ABI: /RTC1 is incompatible with ASan, so the Debug flags go without it.
    if (_EP_ABI_FAMILY STREQUAL "MSVC"
        AND build_type STREQUAL "Debug"
        AND NOT "${_EP_SANITIZER_FLAGS}" STREQUAL "")
        foreach (_ep_lang IN ITEMS C CXX)
            ep_remove_rtc_flags(_ep_debug_flags "${CMAKE_${_ep_lang}_FLAGS_DEBUG}")
            list(APPEND _args "-DCMAKE_${_ep_lang}_FLAGS_DEBUG=${_ep_debug_flags}")
        endforeach ()
    endif ()

    if (USE_ORIGIN_RPATH)
        # macOS uses @loader_path instead of $ORIGIN (Linux/GNU convention). Windows does not use
        # RPATH at all.
        if (_EP_PLATFORM_MACOS)
            list(APPEND _args "-DCMAKE_INSTALL_RPATH=@loader_path/../lib"
                 -DCMAKE_BUILD_WITH_INSTALL_RPATH=ON -DCMAKE_INSTALL_RPATH_USE_LINK_PATH=OFF)
        elseif (_EP_PLATFORM_LINUX)
            list(APPEND _args "-DCMAKE_INSTALL_RPATH=$ORIGIN/../lib"
                 -DCMAKE_BUILD_WITH_INSTALL_RPATH=ON -DCMAKE_INSTALL_RPATH_USE_LINK_PATH=OFF)
        endif ()
    endif ()

    # MSVC ABI + ccache: our own code replaces /Zi with /Z7 (CompilerSettings.cmake), otherwise
    # third-party stays on /Zi (separate shared PDB) - a mix of two debug-info formats in one tree.
    # Forward the same Embedded format to third-party CMake EPs.
    ep_compute_msvc_debug_info_args(_ep_dbg_args "${_EP_ABI_FAMILY}" "${build_type}"
                                    "${EP_USE_CCACHE}" "${CCACHE_PROGRAM}")
    list(APPEND _args ${_ep_dbg_args})
    unset(_ep_dbg_args)

    if (EP_LTO)
        foreach (_ep_lang IN ITEMS C CXX)
            ep_check_lto_archiver(_ep_ar_err ${_ep_lang})
            if (_ep_ar_err)
                message(FATAL_ERROR "${_ep_ar_err}")
            endif ()
        endforeach ()
        list(APPEND _args -DCMAKE_INTERPROCEDURAL_OPTIMIZATION=ON
             -DCMAKE_POLICY_DEFAULT_CMP0069=NEW)
    endif ()

    # MSVC-ABI (cl.exe/clang-cl): unlike GCC/Clang-MinGW (-shared auto-exports every symbol),
    # MSVC-style link.exe/lld-link require explicit dllexport — CMake-based third-party SHARED
    # targets (r8brain/chromaprint/opus/ogg/vorbis/taglib/sqlite/spdlog) would otherwise produce a
    # DLL with no import library at all. Harmless for STATIC-only targets (gtest here, and our own
    # domain/application/adapters libs) since the flag only affects SHARED targets.
    if (_EP_ABI_FAMILY STREQUAL "MSVC")
        list(APPEND _args -DCMAKE_WINDOWS_EXPORT_ALL_SYMBOLS=ON)
    endif ()

    if (ARGN)
        list(APPEND _args ${ARGN})
    endif ()

    set(${out_var}
        ${_args}
        PARENT_SCOPE)
endfunction ()

# ---------------------------------------------------------------------------
# ep_cmake_args(<out_var> [extra -DKEY=VAL ...]) - CMAKE_BUILD_TYPE of our code.
# ---------------------------------------------------------------------------
function (ep_cmake_args out_var)
    _ep_common_cmake_args(_args "${CMAKE_BUILD_TYPE}" ${ARGN})
    set(${out_var}
        ${_args}
        PARENT_SCOPE)
endfunction ()

# ---------------------------------------------------------------------------
# ep_thirdparty_cmake_args(<out_var> [extra -DKEY=VAL ...]) - EP_BUILD_TYPE, independent of the
# CMAKE_BUILD_TYPE of our code.
# ---------------------------------------------------------------------------
function (ep_thirdparty_cmake_args out_var)
    _ep_common_cmake_args(_args "${EP_BUILD_TYPE}" ${ARGN})
    set(${out_var}
        ${_args}
        PARENT_SCOPE)
endfunction ()

# ---------------------------------------------------------------------------
# _ep_apply_system_include(<target> <inc_dir>)
#
# Sets INTERFACE_SYSTEM_INCLUDE_DIRECTORIES - clang-tidy ignores headers of EP dependencies
# (zero-warning policy).
# ---------------------------------------------------------------------------
function (_ep_apply_system_include target inc_dir)
    set_target_properties(${target} PROPERTIES INTERFACE_SYSTEM_INCLUDE_DIRECTORIES "${inc_dir}")
endfunction ()

# ---------------------------------------------------------------------------
# ep_imported_library(<target> <lib_path> <inc_dir>)
# ---------------------------------------------------------------------------
function (ep_imported_library target lib_path inc_dir)
    if (TARGET ${target})
        return()
    endif ()
    file(MAKE_DIRECTORY "${inc_dir}")
    add_library(${target} SHARED IMPORTED GLOBAL)
    set_target_properties(${target} PROPERTIES IMPORTED_LOCATION "${lib_path}"
                                               INTERFACE_INCLUDE_DIRECTORIES "${inc_dir}")
    # Windows cross-compile: CMake requires IMPORTED_IMPLIB for SHARED IMPORTED. lib_path is the
    # .dll.a import library; use it for both LOCATION and IMPLIB.
    if (CMAKE_SYSTEM_NAME STREQUAL "Windows")
        set_target_properties(${target} PROPERTIES IMPORTED_IMPLIB "${lib_path}")
    endif ()
    _ep_apply_system_include(${target} "${inc_dir}")
endfunction ()

# ---------------------------------------------------------------------------
# ep_imported_interface(<target> <inc_dir>)
# ---------------------------------------------------------------------------
function (ep_imported_interface target inc_dir)
    if (TARGET ${target})
        return()
    endif ()
    file(MAKE_DIRECTORY "${inc_dir}")
    add_library(${target} INTERFACE IMPORTED GLOBAL)
    set_target_properties(${target} PROPERTIES INTERFACE_INCLUDE_DIRECTORIES "${inc_dir}")
    _ep_apply_system_include(${target} "${inc_dir}")
endfunction ()

# ---------------------------------------------------------------------------
# _ep_make_sync_target(<ep_name>)
# ---------------------------------------------------------------------------
function (_ep_make_sync_target ep_name)
    set(_sync _ep_sync_${ep_name})
    if (NOT TARGET ${_sync})
        add_library(${_sync} INTERFACE)
        add_dependencies(${_sync} ${ep_name})
        set_property(GLOBAL APPEND PROPERTY _EP_BUILD_TARGETS "${ep_name}")
    endif ()
endfunction ()

# ---------------------------------------------------------------------------
# ep_imported_library_from_ep(<target> <ep_name> <lib_path> <inc_dir>)
# ---------------------------------------------------------------------------
function (ep_imported_library_from_ep target ep_name lib_path inc_dir)
    ep_imported_library(${target} "${lib_path}" "${inc_dir}")
    _ep_make_sync_target(${ep_name})
    set_property(
        TARGET ${target}
        APPEND
        PROPERTY INTERFACE_LINK_LIBRARIES _ep_sync_${ep_name})
endfunction ()

# ---------------------------------------------------------------------------
# ep_imported_static_library(<target> <lib_path> <inc_dir>)
# ---------------------------------------------------------------------------
function (ep_imported_static_library target lib_path inc_dir)
    if (TARGET ${target})
        return()
    endif ()
    file(MAKE_DIRECTORY "${inc_dir}")
    add_library(${target} STATIC IMPORTED GLOBAL)
    set_target_properties(${target} PROPERTIES IMPORTED_LOCATION "${lib_path}"
                                               INTERFACE_INCLUDE_DIRECTORIES "${inc_dir}")
    _ep_apply_system_include(${target} "${inc_dir}")
endfunction ()

# ---------------------------------------------------------------------------
# ep_imported_static_library_from_ep(<target> <ep_name> <lib_path> <inc_dir>)
# ---------------------------------------------------------------------------
function (ep_imported_static_library_from_ep target ep_name lib_path inc_dir)
    ep_imported_static_library(${target} "${lib_path}" "${inc_dir}")
    _ep_make_sync_target(${ep_name})
    set_property(
        TARGET ${target}
        APPEND
        PROPERTY INTERFACE_LINK_LIBRARIES _ep_sync_${ep_name})
endfunction ()

# ---------------------------------------------------------------------------
# ep_imported_interface_from_ep(<target> <ep_name> <inc_dir>)
# ---------------------------------------------------------------------------
function (ep_imported_interface_from_ep target ep_name inc_dir)
    ep_imported_interface(${target} "${inc_dir}")
    _ep_make_sync_target(${ep_name})
    set_property(
        TARGET ${target}
        APPEND
        PROPERTY INTERFACE_LINK_LIBRARIES _ep_sync_${ep_name})
endfunction ()

# ---------------------------------------------------------------------------
# ep_lib_source_resolve(<lib_upper> <out_var> [DEFAULT <OFF|SYSTEM|AUTO|BUILD>])
# ---------------------------------------------------------------------------
function (ep_lib_source_resolve lib_upper out_var)
    cmake_parse_arguments(_a "" "DEFAULT" "" ${ARGN})
    if (NOT DEFINED _a_DEFAULT)
        set(_a_DEFAULT "AUTO")
    endif ()

    set(_modern "${lib_upper}_SOURCE")
    set(_legacy "USE_SYSTEM_${lib_upper}")
    set(_valid "OFF;SYSTEM;AUTO;BUILD")

    if (DEFINED ${_modern})
        set(_resolved "${${_modern}}")
    elseif (DEFINED ${_legacy})
        if (${_legacy})
            set(_resolved "SYSTEM")
        else ()
            set(_resolved "AUTO")
        endif ()
        message(
            DEPRECATION
                "[${lib_upper}] ${_legacy} is deprecated. "
                "Use ${_modern}={OFF|SYSTEM|AUTO|BUILD}. "
                "Translating: ${_legacy}=${${_legacy}} → ${_modern}=${_resolved}.")
    else ()
        set(_resolved "${_a_DEFAULT}")
    endif ()

    string(TOUPPER "${_resolved}" _resolved)
    if (NOT _resolved IN_LIST _valid)
        message(FATAL_ERROR "[${lib_upper}] Invalid value ${_modern}='${_resolved}'. "
                            "Allowed: OFF, SYSTEM, AUTO, BUILD.")
    endif ()
    if (_EP_SANITIZER_MARKER MATCHES "^(tsan|asan)$")
        ep_sanitizer_source_error(_sanitizer_error "${_EP_SANITIZER_MARKER}"
                                  "${_EP_SANITIZER_KIND}" "${lib_upper}" "${_resolved}")
        if (_sanitizer_error)
            message(FATAL_ERROR "[${lib_upper}] ${_sanitizer_error}")
        endif ()
    endif ()

    # A package cached by a configure of this tree without the sanitizer would be linked next to the
    # instrumented prefix; judged by the resolved mode, not by the raw cache value of <LIB>_SOURCE.
    if (_EP_SANITIZER_MARKER MATCHES "^(tsan|asan)$" AND "${lib_upper}" MATCHES
                                                         "^(BOOST|GTEST|QT)$")
        if ("${lib_upper}" STREQUAL "BOOST")
            set(_dir_var Boost_DIR)
        elseif ("${lib_upper}" STREQUAL "GTEST")
            set(_dir_var GTest_DIR)
        else ()
            set(_dir_var Qt6_DIR)
        endif ()
        set(_allowed_prefixes "${EXTERNAL_INSTALL_PREFIX}")
        if (_EP_PREBUILT_VERIFIED)
            list(APPEND _allowed_prefixes "${EP_PREBUILT_PREFIX}")
        endif ()
        ep_sanitizer_cache_dir_error(
            _cache_dir_error
            "${_EP_SANITIZER_MARKER}"
            "${lib_upper}"
            "${_resolved}"
            "${_dir_var}"
            "$CACHE{${_dir_var}}"
            "${_allowed_prefixes}")
        if (_cache_dir_error)
            message(FATAL_ERROR "[ExternalDeps] ${_cache_dir_error}")
        endif ()
    endif ()

    # The mode of the current configure for EpGraph: the sole owner of the resolved mode.
    set_property(GLOBAL PROPERTY _EP_RESOLVED_${_modern} "${_resolved}")

    set(${_modern}
        "${_resolved}"
        CACHE STRING "Integration strategy for ${lib_upper}: OFF|SYSTEM|AUTO|BUILD" FORCE)
    set_property(CACHE ${_modern} PROPERTY STRINGS "OFF" "SYSTEM" "AUTO" "BUILD")

    set(${out_var}
        "${_resolved}"
        PARENT_SCOPE)
endfunction ()

# ---------------------------------------------------------------------------
# ep_find_system(<PackageName> [find_package args...])
# ---------------------------------------------------------------------------
macro (ep_find_system _efs_pkg)
    set(_efs_saved_prefix "${CMAKE_PREFIX_PATH}")
    set(_efs_saved_root "${CMAKE_FIND_ROOT_PATH}")
    if (EXTERNAL_INSTALL_PREFIX)
        list(REMOVE_ITEM CMAKE_PREFIX_PATH "${EXTERNAL_INSTALL_PREFIX}")
        list(REMOVE_ITEM CMAKE_FIND_ROOT_PATH "${EXTERNAL_INSTALL_PREFIX}")
    endif ()
    if (EP_PREBUILT_PREFIX)
        list(REMOVE_ITEM CMAKE_PREFIX_PATH "${EP_PREBUILT_PREFIX}")
        list(REMOVE_ITEM CMAKE_FIND_ROOT_PATH "${EP_PREBUILT_PREFIX}")
    endif ()
    find_package(${_efs_pkg} ${ARGN})
    set(CMAKE_PREFIX_PATH "${_efs_saved_prefix}")
    set(CMAKE_FIND_ROOT_PATH "${_efs_saved_root}")
    unset(_efs_saved_prefix)
    unset(_efs_saved_root)
    unset(_efs_pkg)
endmacro ()

# ---------------------------------------------------------------------------
# ep_find_or_build(<target> <package_name> <lib_path> <inc_dir> [...])
# ---------------------------------------------------------------------------
function (ep_find_or_build target package_name lib_path inc_dir)
    find_package(${package_name} QUIET HINTS ${_EP_HINT_DIRS} NO_DEFAULT_PATH ${ARGN})
    if (${package_name}_FOUND)
        set(${package_name}_FROM
            "find_package"
            PARENT_SCOPE)
        return()
    endif ()
    if (EXISTS "${lib_path}")
        ep_imported_library(${target} "${lib_path}" "${inc_dir}")
        set(${package_name}_FROM
            "imported"
            PARENT_SCOPE)
        return()
    endif ()
    set(${package_name}_FROM
        "build"
        PARENT_SCOPE)
endfunction ()

# ---------------------------------------------------------------------------
# ep_resolve_prefix(<out_var> <check_relpath>)
# ---------------------------------------------------------------------------
function (ep_resolve_prefix out_var check_relpath)
    if (EP_PREBUILT_PREFIX AND EXISTS "${EP_PREBUILT_PREFIX}/${check_relpath}")
        set(${out_var}
            "${EP_PREBUILT_PREFIX}"
            PARENT_SCOPE)
    else ()
        set(${out_var}
            "${EXTERNAL_INSTALL_PREFIX}"
            PARENT_SCOPE)
    endif ()
endfunction ()

# ---------------------------------------------------------------------------
# ep_target_add_compile_deps(<target>)
# ---------------------------------------------------------------------------
function (ep_target_add_compile_deps main_target)
    get_property(_ep_targets GLOBAL PROPERTY _EP_BUILD_TARGETS)
    foreach (_ep IN LISTS _ep_targets)
        if (TARGET "${_ep}")
            add_dependencies("${main_target}" "${_ep}")
        endif ()
    endforeach ()
endfunction ()

# ---------------------------------------------------------------------------
# _ep_collect_deps(<out_var> FOR <node> [ep_target1 ...])
#
# FOR <node> is required (node id = target stem). Only declared targets are returned. Every
# candidate <y>_ep is checked against the edge node -> y of the dependency graph, whether or not its
# target is declared: an edge missing from the graph would leave the Merkle hash of <node> blind to
# <y>. With EP_PLATFORM that is a FATAL_ERROR, otherwise a WARNING.
# ---------------------------------------------------------------------------
function (_ep_collect_deps out_var)
    if (NOT "${ARGV1}" STREQUAL "FOR" OR "${ARGV2}" STREQUAL "")
        message(FATAL_ERROR "[_ep_collect_deps] FOR <node> is required (node id = target stem)")
    endif ()
    set(_ep_list ${ARGN})
    list(POP_FRONT _ep_list _for_kw _node)
    set(_existing "")
    get_property(_graph GLOBAL PROPERTY _EP_READY_GRAPH)
    get_property(_root GLOBAL PROPERTY _EP_READY_ROOT)
    foreach (_ep ${_ep_list})
        string(REGEX REPLACE "_ep$" "" _dep "${_ep}")
        _ep_graph_load_for("${_graph}" "${_root}")
        _epg_get(_node_present N_${_node}_present)
        set(_edge FALSE)
        if (_node_present)
            ep_graph_has_edge(_edge ${_node} ${_dep})
        endif ()
        if (NOT _edge)
            set(_edge_text
                "[${_node}] edge ${_node} -> ${_dep} is not in ${_graph} — regenerate: cmake -P deps-build/scripts/ep-graph-generate.cmake"
            )
            if (EP_PLATFORM)
                message(FATAL_ERROR "${_edge_text}")
            else ()
                message(WARNING "${_edge_text}")
            endif ()
        endif ()
        if (TARGET ${_ep})
            list(APPEND _existing ${_ep})
        endif ()
    endforeach ()
    set(${out_var}
        ${_existing}
        PARENT_SCOPE)
endfunction ()

# ---------------------------------------------------------------------------
# Source pins (SHA256 for archives, commit for git tags)
#
# EP_VERIFY_SOURCES=ON turns a missing/TODO pin into a configure error; OFF only warns. The pin
# policy itself is ep_source_pin_status() in EpIdentity.cmake.
# ---------------------------------------------------------------------------
option(EP_VERIFY_SOURCES "A missing or TODO source pin (SHA256, git commit) is a configure error"
       OFF)

# Captured at file scope: CMAKE_CURRENT_LIST_DIR inside a function body is the caller's directory.
set(_EP_VERIFY_GIT_COMMIT_SCRIPT "${CMAKE_CURRENT_LIST_DIR}/EpVerifyGitCommit.cmake")

# ep_source_hash_args(<out_var> <ep> <sha_var>) Sets <out_var> to `URL_HASH;SHA256=<value>` for
# ExternalProject_Add, or to nothing when the pin <sha_var> is TODO/empty and EP_VERIFY_SOURCES is
# OFF (with a warning).
function (ep_source_hash_args out_var ep sha_var)
    ep_source_pin_status(_status "${${sha_var}}" "${EP_VERIFY_SOURCES}")
    set(_args "")
    if (_status STREQUAL "OK")
        set(_args URL_HASH "SHA256=${${sha_var}}")
    elseif (_status STREQUAL "SKIP")
        message(
            WARNING
                "[${ep}] ${sha_var} is TODO/empty — URL_HASH skipped; fill it in Versions.cmake (EP_VERIFY_SOURCES=ON forbids this)"
        )
    else ()
        message(
            FATAL_ERROR
                "[${ep}] ${sha_var} missing/TODO with EP_VERIFY_SOURCES=ON — fill the pin or -DEP_VERIFY_SOURCES=OFF"
        )
    endif ()
    set(${out_var}
        "${_args}"
        PARENT_SCOPE)
endfunction ()

# ep_verify_git_commit_step(<target> <source_dir> <commit_var> <name>) Adds a verify_commit step
# (patch -> configure) that compares the checkout HEAD with the pinned commit <commit_var>
# (EpVerifyGitCommit.cmake). A TODO/empty pin is a warning, or an error with EP_VERIFY_SOURCES=ON.
function (ep_verify_git_commit_step target source_dir commit_var name)
    ep_source_pin_status(_status "${${commit_var}}" "${EP_VERIFY_SOURCES}")
    if (_status STREQUAL "OK")
        ExternalProject_Add_Step(
            ${target} verify_commit
            COMMAND
                ${CMAKE_COMMAND} "-DSOURCE_DIR=${source_dir}" "-DEXPECTED_COMMIT=${${commit_var}}"
                "-DEP_NAME=${name}" -P "${_EP_VERIFY_GIT_COMMIT_SCRIPT}"
            DEPENDEES patch
            DEPENDERS configure)
    elseif (_status STREQUAL "SKIP")
        message(
            WARNING
                "[${name}] ${commit_var} is TODO/empty — commit verification skipped; fill it in Versions.cmake (EP_VERIFY_SOURCES=ON forbids this)"
        )
    else ()
        message(
            FATAL_ERROR
                "[${name}] ${commit_var} missing/TODO with EP_VERIFY_SOURCES=ON — fill the pin or -DEP_VERIFY_SOURCES=OFF"
        )
    endif ()
endfunction ()

# ---------------------------------------------------------------------------
# ep_prestamp_git(<ep_name> <source_dir> <git_tag>)
# ---------------------------------------------------------------------------
function (ep_prestamp_git ep_name source_dir git_tag)
    if (NOT EXISTS "${source_dir}/.git")
        return()
    endif ()
    execute_process(
        COMMAND git describe --tags --exact-match HEAD
        WORKING_DIRECTORY "${source_dir}"
        OUTPUT_VARIABLE _current_tag
        ERROR_QUIET OUTPUT_STRIP_TRAILING_WHITESPACE)
    if (NOT _current_tag STREQUAL git_tag)
        execute_process(
            COMMAND git log -1 --format=%D HEAD
            WORKING_DIRECTORY "${source_dir}"
            OUTPUT_VARIABLE _current_refs
            ERROR_QUIET OUTPUT_STRIP_TRAILING_WHITESPACE)
        if (NOT _current_refs MATCHES "${git_tag}")
            return()
        endif ()
    endif ()
    set(_stamp_dir "${CMAKE_BINARY_DIR}/${ep_name}-prefix/src/${ep_name}-stamp")
    set(_dl_stamp "${_stamp_dir}/${ep_name}-download")
    if (NOT EXISTS "${_dl_stamp}")
        file(MAKE_DIRECTORY "${_stamp_dir}")
        file(WRITE "${_dl_stamp}" "")
        message(
            STATUS "[${ep_name}] Sources already at tag ${git_tag} — download stamp (fetch skipped)"
        )
    endif ()
endfunction ()

# ---------------------------------------------------------------------------
# ep_track_cmake_file(<ep_name> <cmake_file>)
# ---------------------------------------------------------------------------
function (ep_track_cmake_file ep_name cmake_file)
    ExternalProject_Add_Step(
        ${ep_name} reconfigure_on_cmake_change
        DEPENDERS configure
        DEPENDS ${cmake_file})
    ExternalProject_Get_Property(${ep_name} stamp_dir)
    add_custom_target(
        ${ep_name}-reset
        COMMAND ${CMAKE_COMMAND} -E remove_directory "${stamp_dir}"
        COMMENT "[${ep_name}] All stamp files removed"
        VERBATIM)
    add_custom_target(
        ${ep_name}-rebuild
        COMMAND ${CMAKE_COMMAND} -E rm -f "${stamp_dir}/${ep_name}-configure"
                "${stamp_dir}/${ep_name}-build" "${stamp_dir}/${ep_name}-install"
        COMMENT "[${ep_name}] Configure+build+install stamps removed"
        VERBATIM)
endfunction ()
