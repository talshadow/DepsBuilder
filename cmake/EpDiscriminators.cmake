# deps-build/cmake/EpDiscriminators.cmake
#
# Pure logic of the ABI/platform/tree discriminators for ExternalProject builds. No side effects
# (file(), find_program(), message()) - only set(). The file has NO include guard, so it can
# be included repeatedly for any configuration. Common.cmake includes it exactly once (itself guarded by _EP_COMMON_INCLUDED).
#
# Inputs (read, not set here): MSVC, MINGW, _EP_PLATFORM_WINDOWS, CMAKE_TOOLCHAIN_FILE,
# _EP_AUTOTOOLS_HOST, CMAKE_{IMPORT,SHARED,STATIC}_LIBRARY_{PREFIX,SUFFIX}, CMAKE_CXX_COMPILER_ID,
# CMAKE_SYSTEM_NAME, EP_ASAN, EP_QT_ASAN, EP_TSAN;
# _EP_WINDOWS_NATIVE may be set IN ADVANCE by a toolchain file (then it is not overwritten);
# _EP_TREE_ID is set in advance only by a toolchain file that pins the compiler distribution
# (WinLibs).
#
# Outputs: _EP_WINDOWS_NATIVE, _EP_AUTOTOOLS_CROSS, _EP_ABI_FAMILY, _EP_LIB_PREFIX, _EP_LIB_SUFFIX,
# _EP_STATIC_LIB_PREFIX, _EP_STATIC_LIB_SUFFIX, _EP_TREE_ID, _EP_SANITIZER_MARKER (none, asan, tsan,
# asanqt or a mix; the single owner of the marker, Common.cmake only reads it).

# ---------------------------------------------------------------------------
# _EP_WINDOWS_NATIVE - positive discriminator. Only the native Windows toolchain files set TRUE
# explicitly. Detection via `NOT DEFINED ENV{MSYSTEM}` is wrong - the Git-for-Windows bash also sets
# MSYSTEM=MINGW64.
# ---------------------------------------------------------------------------
if (NOT DEFINED _EP_WINDOWS_NATIVE)
    set(_EP_WINDOWS_NATIVE FALSE)
endif ()

# ---------------------------------------------------------------------------
# _EP_AUTOTOOLS_CROSS - TRUE only for a real autotools cross build (two-phase build with --host=).
# Invariant: _EP_AUTOTOOLS_HOST is set ONLY by cross toolchains - today these are
# deps-build/toolchains/WindowsMinGW.cmake:28 AND deps-build/toolchains/AndroidArm64.cmake:26.
# Native Windows toolchains never set it.
# ---------------------------------------------------------------------------
if (_EP_AUTOTOOLS_HOST)
    set(_EP_AUTOTOOLS_CROSS TRUE)
else ()
    set(_EP_AUTOTOOLS_CROSS FALSE)
endif ()

# ---------------------------------------------------------------------------
# _EP_ABI_FAMILY - MSVC (true for clang-cl too), MINGW, or empty.
# ---------------------------------------------------------------------------
if (MSVC)
    set(_EP_ABI_FAMILY "MSVC")
elseif (MINGW)
    set(_EP_ABI_FAMILY "MINGW")
else ()
    set(_EP_ABI_FAMILY "")
endif ()

# ---------------------------------------------------------------------------
# _EP_LIB_PREFIX / _EP_LIB_SUFFIX - for SHARED artifacts. On Windows - the import pair
# (.lib/.dll.a), otherwise - the shared pair (.so/.dylib).
# ---------------------------------------------------------------------------
if (_EP_PLATFORM_WINDOWS)
    set(_EP_LIB_PREFIX "${CMAKE_IMPORT_LIBRARY_PREFIX}")
    set(_EP_LIB_SUFFIX "${CMAKE_IMPORT_LIBRARY_SUFFIX}")
else ()
    set(_EP_LIB_PREFIX "${CMAKE_SHARED_LIBRARY_PREFIX}")
    set(_EP_LIB_SUFFIX "${CMAKE_SHARED_LIBRARY_SUFFIX}")
endif ()

# ---------------------------------------------------------------------------
# _EP_STATIC_LIB_PREFIX / _EP_STATIC_LIB_SUFFIX - for STATIC artifacts (fmt - always static; gtest -
# static on Windows on purpose, LibGTest.cmake:16-19).
# ---------------------------------------------------------------------------
set(_EP_STATIC_LIB_PREFIX "${CMAKE_STATIC_LIBRARY_PREFIX}")
set(_EP_STATIC_LIB_SUFFIX "${CMAKE_STATIC_LIBRARY_SUFFIX}")

# ---------------------------------------------------------------------------
# ep_compute_tree_id(<out> PRESET <id> TOOLCHAIN_FILE <path> SYSTEM_NAME <name> COMPILER_ID <id>
# ABI_FAMILY <MSVC|MINGW|""> MARKER <marker>)
#
# Pure function: the name of the third-party tree. The base is the first rule that applies:
#   1. PRESET (pinned in advance by a toolchain file);
#   2. SYSTEM_NAME Android - NAME_WE of TOOLCHAIN_FILE;
#   3. MSVC ABI - "clang-cl" for Clang with a sanitizer, otherwise "msvc" (shared by cl and
#      clang-cl);
#   4. MINGW ABI - "llvm-mingw" for Clang, "mingw-gcc" for GNU;
#   5. GNU - "gcc"; Clang or AppleClang - "clang";
#   6. NAME_WE of TOOLCHAIN_FILE, or "native".
# A MARKER other than "none" is appended as "-<marker>" unless the base already ends with it.
#
# Consumers that spell the result literally and must be updated together with these rules:
# scripts/setup-windows-*.ps1 (-TreeId), scripts/lib/QatBuild.ps1 (TreeId of the Qat descriptor),
# tests/e2e/qat/_qat_bootstrap.py (Qat home fallback), .claude/skills/e2e-qat/SKILL.md.
# ---------------------------------------------------------------------------
function (ep_compute_tree_id out)
    # Empty values are a regular input (same policy handling as ep_compute_macos_toolchain_flags).
    cmake_policy(PUSH)
    if (POLICY CMP0174)
        cmake_policy(SET CMP0174 NEW)
    endif ()
    cmake_parse_arguments(
        PARSE_ARGV 1 _ep_ti ""
        "PRESET;TOOLCHAIN_FILE;SYSTEM_NAME;COMPILER_ID;ABI_FAMILY;MARKER" "")
    cmake_policy(POP)

    if (NOT "${_ep_ti_PRESET}" STREQUAL "")
        set(_base "${_ep_ti_PRESET}")
    elseif ("${_ep_ti_SYSTEM_NAME}" STREQUAL "Android")
        get_filename_component(_base "${_ep_ti_TOOLCHAIN_FILE}" NAME_WE)
    elseif ("${_ep_ti_ABI_FAMILY}" STREQUAL "MSVC")
        if ("${_ep_ti_COMPILER_ID}" STREQUAL "Clang" AND NOT "${_ep_ti_MARKER}" STREQUAL "none")
            set(_base "clang-cl")
        else ()
            set(_base "msvc")
        endif ()
    elseif ("${_ep_ti_ABI_FAMILY}" STREQUAL "MINGW" AND "${_ep_ti_COMPILER_ID}" STREQUAL "Clang")
        set(_base "llvm-mingw")
    elseif ("${_ep_ti_ABI_FAMILY}" STREQUAL "MINGW" AND "${_ep_ti_COMPILER_ID}" STREQUAL "GNU")
        set(_base "mingw-gcc")
    elseif ("${_ep_ti_COMPILER_ID}" STREQUAL "GNU")
        set(_base "gcc")
    elseif ("${_ep_ti_COMPILER_ID}" MATCHES "^(Clang|AppleClang)$")
        set(_base "clang")
    elseif (NOT "${_ep_ti_TOOLCHAIN_FILE}" STREQUAL "")
        # by design silent: the result is reported with the install prefix
        get_filename_component(_base "${_ep_ti_TOOLCHAIN_FILE}" NAME_WE)
    else ()
        # by design silent: the result is reported with the install prefix
        set(_base "native")
    endif ()

    if (NOT "${_ep_ti_MARKER}" STREQUAL "none" AND NOT _base MATCHES "-${_ep_ti_MARKER}$")
        set(_base "${_base}-${_ep_ti_MARKER}")
    endif ()
    set(${out}
        "${_base}"
        PARENT_SCOPE)
endfunction ()

# ---------------------------------------------------------------------------
# _EP_TREE_ID - computed by ep_compute_tree_id; a value set in advance by a toolchain file is the
# base. EP_QT_ASAN=ON isolates the ASan-instrumented Qt in one more subtree (suffix -asanqt), so it
# does not mix with the non-instrumented external/msvc/...; EP_ASAN=ON and EP_TSAN=ON likewise
# isolate the instrumented dependencies (suffixes -asan and -tsan).
# ---------------------------------------------------------------------------
include("${CMAKE_CURRENT_LIST_DIR}/EpIdentity.cmake")
ep_compute_sanitizer_marker(_EP_SANITIZER_MARKER TSAN "${EP_TSAN}" QT_ASAN "${EP_QT_ASAN}" ASAN
                            "${EP_ASAN}")
ep_compute_tree_id(
    _EP_TREE_ID
    PRESET "${_EP_TREE_ID}"
    TOOLCHAIN_FILE "${CMAKE_TOOLCHAIN_FILE}"
    SYSTEM_NAME "${CMAKE_SYSTEM_NAME}"
    COMPILER_ID "${CMAKE_CXX_COMPILER_ID}"
    ABI_FAMILY "${_EP_ABI_FAMILY}"
    MARKER "${_EP_SANITIZER_MARKER}")

# ---------------------------------------------------------------------------
# ep_compute_thirdparty_build_type(<out_type> <out_status> <abi_family> <cmake_build_type>)
#
# Pure function: input only through parameters. The MSVC ABI is the only exception from the shared
# RelWithDebInfo tree (CRT /MD vs /MDd); ASan/TSan are NOT exceptions.
# ---------------------------------------------------------------------------
function (ep_compute_thirdparty_build_type out_type out_status abi_family cmake_build_type)
    if (abi_family STREQUAL "MSVC")
        if (cmake_build_type STREQUAL "")
            set(${out_type}
                "RelWithDebInfo"
                PARENT_SCOPE)
            set(${out_status}
                "FALLBACK_EMPTY"
                PARENT_SCOPE)
        else ()
            set(${out_type}
                "${cmake_build_type}"
                PARENT_SCOPE)
            set(${out_status}
                "OK"
                PARENT_SCOPE)
        endif ()
    else ()
        set(${out_type}
            "RelWithDebInfo"
            PARENT_SCOPE)
        set(${out_status}
            "OK"
            PARENT_SCOPE)
    endif ()
endfunction ()

# ---------------------------------------------------------------------------
# ep_compute_external_prefix(<out> <build_root> <project_name> <tree_id> <thirdparty_build_type>) ->
# ${build_root}/${project_name}/external/${tree_id}/${thirdparty_build_type}
# ---------------------------------------------------------------------------
function (ep_compute_external_prefix out build_root project_name tree_id thirdparty_build_type)
    set(${out}
        "${build_root}/${project_name}/external/${tree_id}/${thirdparty_build_type}"
        PARENT_SCOPE)
endfunction ()

# ---------------------------------------------------------------------------
# ep_compute_legacy_prefix(<out> <build_root> <project_name> <toolchain_id> <cmake_build_type>) ->
# ${build_root}/${project_name}/external/${toolchain_id}/${cmake_build_type}
# ---------------------------------------------------------------------------
function (ep_compute_legacy_prefix out build_root project_name toolchain_id cmake_build_type)
    set(${out}
        "${build_root}/${project_name}/external/${toolchain_id}/${cmake_build_type}"
        PARENT_SCOPE)
endfunction ()

# ---------------------------------------------------------------------------
# ep_compute_lto_default(<out_var> <enable_lto>)
#
# Pure function: derived default for option(EP_LTO ...) - third-party LTO follows our own
# `EP_ENABLE_LTO` instead of having an independent default `ON`. `if (enable_lto)` normalizes any
# truthy/falsy CMake value (ON/OFF/TRUE/FALSE/1/0/empty) to the literal ON/OFF; an undefined or
# empty value is treated as OFF. This is only the DEFAULT for `option()` - an already cached value
# is not overwritten by `option()`, and toolchain files on the MSVC ABI (`FORCE`) override the
# result regardless of this function.
# ---------------------------------------------------------------------------
function (ep_compute_lto_default out_var enable_lto)
    if (enable_lto)
        set(${out_var}
            "ON"
            PARENT_SCOPE)
    else ()
        set(${out_var}
            "OFF"
            PARENT_SCOPE)
    endif ()
endfunction ()

# ---------------------------------------------------------------------------
# ep_check_lto_archiver(<out_error> <lang>)
#
# Pure function: Clang (GNU frontend, not Android) without a found CMAKE_<lang>_COMPILER_AR cannot
# archive LTO objects in ExternalProject - returns the error text for the caller's FATAL_ERROR,
# otherwise an empty string. Reads from the caller's scope
# CMAKE_<lang>_COMPILER_{ID,FRONTEND_VARIANT,AR,VERSION} and ANDROID.
# ---------------------------------------------------------------------------
function (ep_check_lto_archiver out_error lang)
    set(${out_error}
        ""
        PARENT_SCOPE)
    if (CMAKE_${lang}_COMPILER_ID STREQUAL "Clang"
        AND NOT CMAKE_${lang}_COMPILER_FRONTEND_VARIANT STREQUAL "MSVC"
        AND NOT ANDROID
        AND NOT CMAKE_${lang}_COMPILER_AR)
        set(_version "${CMAKE_${lang}_COMPILER_VERSION}")
        string(REGEX MATCH "^[0-9]+" _major "${_version}")
        if (_major STREQUAL "")
            set(_major "<N>")
        endif ()
        set(${out_error}
            "EP_LTO=ON, but no LLVM archiver was found for Clang ${_version} (${lang}) (CMAKE_${lang}_COMPILER_AR=${CMAKE_${lang}_COMPILER_AR}): ExternalProject builds with LTO will fail with code 127. Install llvm-${_major} (Ubuntu: sudo apt install llvm-${_major}) or pass -DEP_LTO=OFF, and reconfigure with cmake --fresh (or delete CMakeCache.txt and CMakeFiles/): the archiver path is cached when the compiler is first detected."
            PARENT_SCOPE)
    endif ()
endfunction ()

# ---------------------------------------------------------------------------
# ep_compute_msvc_debug_info_args(<out_args> <abi_family> <build_type> <use_ccache>
# <ccache_program>)
#
# Pure function: forwards `CMAKE_MSVC_DEBUG_INFORMATION_FORMAT=Embedded` into third-party
# ExternalProject builds when our own code replaces `/Zi` with `/Z7` through ccache
# (CompilerSettings.cmake) - otherwise third-party stays on `/Zi` (separate shared PDB), and a mix
# of two debug-info formats ends up in one tree. `CMAKE_POLICY_DEFAULT_CMP0141=NEW` is required
# alongside: without it CMAKE_MSVC_DEBUG_INFORMATION_FORMAT is ignored for any third-party with
# `cmake_minimum_required` < 3.25 (CMP0141=OLD in the scope of its own project()) - the same class
# of problem as the one solved by passing CMAKE_POLICY_DEFAULT_CMP0091=NEW for
# CMAKE_MSVC_RUNTIME_LIBRARY (precedent: LibOgg.cmake:41-48, LibVorbis.cmake:65-80,
# LibChromaprint.cmake:60-72).
#
# The `ccache_program` gate is DELIBERATELY truthy (`if (ccache_program)`), NOT a comparison with an
# empty string: find_program() caches the sentinel "<VAR>-NOTFOUND" when ccache is absent - it is a
# NON-EMPTY string, and a comparison with "" would let it through, forwarding the Embedded format
# even without a real ccache. CMake treats any value with the "-NOTFOUND" suffix as logically false,
# so the truthy check is correct.
#
# Returns a non-empty list only when ALL four conditions hold: MSVC ABI, build_type in {Debug,
# RelWithDebInfo}, ccache enabled and actually found; otherwise - an empty list.
# ---------------------------------------------------------------------------
function (ep_compute_msvc_debug_info_args out_args abi_family build_type use_ccache ccache_program)
    set(_args "")
    if (abi_family STREQUAL "MSVC"
        AND use_ccache
        AND ccache_program
        AND (build_type STREQUAL "Debug" OR build_type STREQUAL "RelWithDebInfo"))
        set(_args -DCMAKE_MSVC_DEBUG_INFORMATION_FORMAT=Embedded -DCMAKE_POLICY_DEFAULT_CMP0141=NEW)
    endif ()
    set(${out_args}
        "${_args}"
        PARENT_SCOPE)
endfunction ()

# ---------------------------------------------------------------------------
# ep_classify_prefix_source(<out> <cached> <last_written> <derived> <legacy>)
#
# Canonical "derived cache value" pattern: classifies the current cache value of
# EXTERNAL_INSTALL_PREFIX as DERIVED (ours, recompute), LEGACY (old schema 1, migrate) or EXTERNAL
# (user override, leave alone). The call expects ALREADY normalized (forward slashes, cmake_path
# NORMAL_PATH) strings - normalization is done by the caller (Common.cmake), not here.
# ---------------------------------------------------------------------------
function (ep_classify_prefix_source out cached last_written derived legacy)
    if (cached STREQUAL "")
        set(${out}
            "DERIVED"
            PARENT_SCOPE)
        return()
    endif ()
    if (NOT last_written STREQUAL "")
        if (cached STREQUAL last_written)
            set(${out}
                "DERIVED"
                PARENT_SCOPE)
        else ()
            set(${out}
                "EXTERNAL"
                PARENT_SCOPE)
        endif ()
        return()
    endif ()
    # last_written is empty
    if (cached STREQUAL derived)
        # First configure of a clean tree: _EP_PREFIX_LAST_AUTOGEN is empty, cached matches the
        # derived value byte for byte - a silent no-op, neither LEGACY nor EXTERNAL.
        set(${out}
            "DERIVED"
            PARENT_SCOPE)
    elseif (cached STREQUAL legacy)
        set(${out}
            "LEGACY"
            PARENT_SCOPE)
    else ()
        set(${out}
            "EXTERNAL"
            PARENT_SCOPE)
    endif ()
endfunction ()

# ---------------------------------------------------------------------------
# ep_check_sanitizer_prefix(<out_error> <requested> <found> <has_stamps>)
#
# Pure function: isolation of a sanitizer prefix for all EPs. requested and found are each none, tsan
# or asan: requested is the sanitizer of this configure (asanqt is passed as none - the MSVC Qt
# prefix is isolated by the tree and ep_check_qt_sanitizer_prefix), found is the one the prefix
# marker (<prefix>/.ep-tsan or .ep-asan) denotes, has_stamps - presence of ready artifacts
# (.ep-ready/*.stamp). An error means mixing in either direction; empty output - the prefix is
# suitable (when requested is a sanitizer and found is none, the caller writes the marker).
# ---------------------------------------------------------------------------
function (ep_check_sanitizer_prefix out_error requested found has_stamps)
    set(_error "")
    set(_found_name "${found}")
    if ("${found}" STREQUAL "tsan")
        set(_found_name "TSan")
    elseif ("${found}" STREQUAL "asan")
        set(_found_name "ASan")
    endif ()
    if (NOT "${requested}" STREQUAL "none")
        string(TOUPPER "${requested}" _requested_upper)
        if ("${found}" STREQUAL "none")
            if (has_stamps)
                set(_error
                    "EP_${_requested_upper}=ON: the prefix contains non-instrumented artifacts — set a separate EXTERNAL_INSTALL_PREFIX or turn EP_${_requested_upper} off"
                )
            endif ()
        elseif (NOT "${found}" STREQUAL "${requested}")
            set(_error
                "EP_${_requested_upper}=ON: the prefix is ${_found_name}-instrumented (.ep-${found}) — set a separate EXTERNAL_INSTALL_PREFIX or turn EP_${_requested_upper} off"
            )
        endif ()
    elseif (NOT "${found}" STREQUAL "none")
        set(_error
            "the prefix is ${_found_name}-instrumented (.ep-${found}) — a regular build needs a different prefix"
        )
    endif ()
    set(${out_error}
        "${_error}"
        PARENT_SCOPE)
endfunction ()

# ---------------------------------------------------------------------------
# ep_check_qt_sanitizer_prefix(<out_error> <sanitizer> <prefix> <last_autogen> <tree_id>)
#
# Pure function: validation of the prefix isolation of the Qt EP under ASan - the call expects
# ALREADY normalized (forward slashes, cmake_path NORMAL_PATH) prefix/last_autogen (normalization is
# done by the caller, LibQt.cmake, not here - the same pattern as ep_classify_prefix_source above).
# `sanitizer` - "address" is checked, any other value - no check (the function is total; TSan
# isolation is held by ep_check_sanitizer_prefix).
#
# "address" (ASan - derived ASan prefix with the -asanqt suffix) - BOTH conditions must hold at
# once: (1) prefix must EXACTLY equal last_autogen, and (2) the tree directory extracted from the
# last_autogen path (the segment right before the build type, the same scheme as
# ep_compute_external_prefix) must literally equal tree_id - checking the tree_id string alone is
# not enough, because it does not catch an inconsistency between tree_id and the actual path.
# ---------------------------------------------------------------------------
function (ep_check_qt_sanitizer_prefix out_error sanitizer prefix last_autogen tree_id)
    set(${out_error}
        ""
        PARENT_SCOPE)
    if (sanitizer STREQUAL "address")
        if (prefix STREQUAL ""
            OR last_autogen STREQUAL ""
            OR NOT prefix STREQUAL last_autogen)
            set(${out_error}
                "EP_QT_ASAN=ON requires EXTERNAL_INSTALL_PREFIX to match the derived ASan prefix (suffix -asanqt)."
                PARENT_SCOPE)
            return()
        endif ()
        get_filename_component(_ep_qt_san_parent_dir "${last_autogen}" DIRECTORY)
        get_filename_component(_ep_qt_san_tree_dir "${_ep_qt_san_parent_dir}" NAME)
        if (NOT _ep_qt_san_tree_dir STREQUAL tree_id)
            set(${out_error}
                "EP_QT_ASAN=ON requires a tree-id with the -asanqt suffix (see EpDiscriminators.cmake)."
                PARENT_SCOPE)
        endif ()
        return()
    endif ()
endfunction ()

# ---------------------------------------------------------------------------
# ep_compute_macos_toolchain_flags( OUT_CFLAGS <var> OUT_CXXFLAGS <var> OUT_LDFLAGS <var> [CFLAGS
# <str>] [CXXFLAGS <str>] [LDFLAGS <str>] [SYSROOT <path>] [ARCH <one arch>] [TARGET <deployment
# target>])
#
# Pure function: builds CFLAGS/CXXFLAGS/LDFLAGS for NON-CMake ExternalProject builds on macOS (Boost
# b2, ICU configure), which would otherwise be built with the defaults of the system compiler
# without our SDK/architecture/deployment target. CMake EPs get this through -DCMAKE_OSX_*
# (Common.cmake) and the toolchain file, so the function is not needed for them. Every output =
# `-isysroot <SYSROOT> -arch <ARCH> -mmacosx-version-min=<TARGET> <corresponding flags>`; empty
# SYSROOT/ARCH/TARGET -> the corresponding key is skipped, empty flags -> no extra spaces.
# ---------------------------------------------------------------------------
function (ep_compute_macos_toolchain_flags)
    # Empty values (CFLAGS "") are a regular input; NEW stops cmake_parse_arguments from warning.
    # PUSH/POP: the policy does not leak into the caller's scope.
    cmake_policy(PUSH)
    if (POLICY CMP0174)
        cmake_policy(SET CMP0174 NEW)
    endif ()
    cmake_parse_arguments(
        PARSE_ARGV 0 _ep_mf ""
        "OUT_CFLAGS;OUT_CXXFLAGS;OUT_LDFLAGS;CFLAGS;CXXFLAGS;LDFLAGS;SYSROOT;ARCH;TARGET" "")

    set(_ep_mf_prefix "")
    if (_ep_mf_SYSROOT)
        list(APPEND _ep_mf_prefix -isysroot "${_ep_mf_SYSROOT}")
    endif ()
    if (_ep_mf_ARCH)
        list(APPEND _ep_mf_prefix -arch "${_ep_mf_ARCH}")
    endif ()
    if (_ep_mf_TARGET)
        list(APPEND _ep_mf_prefix "-mmacosx-version-min=${_ep_mf_TARGET}")
    endif ()

    foreach (_ep_mf_kind IN ITEMS CFLAGS CXXFLAGS LDFLAGS)
        set(_ep_mf_parts ${_ep_mf_prefix})
        if (_ep_mf_${_ep_mf_kind})
            list(APPEND _ep_mf_parts "${_ep_mf_${_ep_mf_kind}}")
        endif ()
        ep_join_flags(_ep_mf_joined ${_ep_mf_parts})
        set(${_ep_mf_OUT_${_ep_mf_kind}}
            "${_ep_mf_joined}"
            PARENT_SCOPE)
    endforeach ()
    cmake_policy(POP)
endfunction ()
