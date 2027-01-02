# deps-build/cmake/LibBoost.cmake
#
# Provides imported targets: Boost::headers  — INTERFACE (header-only: asio, beast, ...)
# Boost::system   — INTERFACE (header-only since 1.69) Boost::json     — SHARED IMPORTED Boost::url
# — SHARED IMPORTED Boost::asio     — INTERFACE → Boost::headers + Boost::system Boost::beast    —
# INTERFACE → Boost::headers + Boost::asio
#
# Options: BOOST_SOURCE = OFF|SYSTEM|AUTO (default)|BUILD

ep_lib_source_resolve(BOOST _boost_src DEFAULT AUTO)
set(_boost_pinned_version "${BOOST_VERSION}")

if (_boost_src STREQUAL "OFF")
    message(STATUS "[Boost] BOOST_SOURCE=OFF — targets not created")
    return()
endif ()

# The compiled library Boost.JSON depends on: Boost.Container before 1.93; since 1.93 Container is
# header-only and Boost.JSON needs Boost.Charconv instead. SYSTEM mode does not use this: its
# version is whatever is installed.
if (BOOST_VERSION VERSION_LESS 1.93.0)
    set(_boost_json_dep container)
    set(_boost_json_dep_dyn_link BOOST_CONTAINER_DYN_LINK)
else ()
    set(_boost_json_dep charconv)
    set(_boost_json_dep_dyn_link BOOST_CHARCONV_DYN_LINK)
endif ()

# ---------------------------------------------------------------------------
# Paths
# ---------------------------------------------------------------------------
set(_boost_inc "${EXTERNAL_INSTALL_PREFIX}/include")
if (_EP_PLATFORM_MACOS)
    set(_boost_lib_json "${EXTERNAL_INSTALL_PREFIX}/lib/libboost_json.dylib")
    set(_boost_lib_url "${EXTERNAL_INSTALL_PREFIX}/lib/libboost_url.dylib")
    set(_boost_lib_json_dep "${EXTERNAL_INSTALL_PREFIX}/lib/libboost_${_boost_json_dep}.dylib")
elseif (_EP_ABI_FAMILY STREQUAL "MSVC")
    # --layout=system (set below) drops both the "lib" prefix and the toolset/version decoration
    # MSVC's default --layout=versioned would add - verified: b2 install produces
    # boost_json.lib/.dll directly in lib/ (no separate bin/ for the DLL either).
    set(_boost_lib_json "${EXTERNAL_INSTALL_PREFIX}/lib/boost_json.lib")
    set(_boost_lib_url "${EXTERNAL_INSTALL_PREFIX}/lib/boost_url.lib")
    set(_boost_lib_json_dep "${EXTERNAL_INSTALL_PREFIX}/lib/boost_${_boost_json_dep}.lib")
elseif (_EP_PLATFORM_WINDOWS AND _EP_WINDOWS_NATIVE)
    # Native Windows (WinLibs MCF GCC, not cross): link=shared (in the BUILD block below) +
    # --layout=system (next to it, toolset=gcc branch) give an import-library .dll.a with a flat (no
    # versioned tag) name - unlike the static .a of the cross-compile below.
    set(_boost_lib_json "${EXTERNAL_INSTALL_PREFIX}/lib/libboost_json.dll.a")
    set(_boost_lib_url "${EXTERNAL_INSTALL_PREFIX}/lib/libboost_url.dll.a")
    set(_boost_lib_json_dep "${EXTERNAL_INSTALL_PREFIX}/lib/libboost_${_boost_json_dep}.dll.a")
elseif (_EP_PLATFORM_WINDOWS)
    # Static linking for Windows cross-compile: avoids .dll.a / IMPORTED_IMPLIB complexity
    set(_boost_lib_json "${EXTERNAL_INSTALL_PREFIX}/lib/libboost_json.a")
    set(_boost_lib_url "${EXTERNAL_INSTALL_PREFIX}/lib/libboost_url.a")
    set(_boost_lib_json_dep "${EXTERNAL_INSTALL_PREFIX}/lib/libboost_${_boost_json_dep}.a")
else ()
    set(_boost_lib_json "${EXTERNAL_INSTALL_PREFIX}/lib/libboost_json.so")
    set(_boost_lib_url "${EXTERNAL_INSTALL_PREFIX}/lib/libboost_url.so")
    set(_boost_lib_json_dep "${EXTERNAL_INSTALL_PREFIX}/lib/libboost_${_boost_json_dep}.so")
endif ()

# _EP_WINDOWS_NATIVE MinGW builds always pass toolset=gcc to b2 (see below — llvm-mingw's clang is
# GCC-ABI-compatible), so built artifacts get a "-mgwNN" filename tag regardless of the actual
# compiler. BoostConfig.cmake's own variant auto-detection instead derives the EXPECTED tag from
# CMAKE_CXX_COMPILER_ID/VERSION — for Clang (llvm-mingw-asan / llvm-mingw) that's "clangNN", a
# mismatch that makes find_package(Boost ... CONFIG) report "no suitable build variant" even though
# the file exists (verified: isolated find_package repro with --debug-find-pkg=Boost showed exactly
# this "detected clang22" vs "-mgw22" file rejection). Setting Boost_COMPILER before find_package
# overrides the auto-detected tag with the one b2 actually used.
if (_EP_WINDOWS_NATIVE AND CMAKE_CXX_COMPILER_ID STREQUAL "Clang")
    string(REGEX MATCH "^[0-9]+" _boost_clang_major "${CMAKE_CXX_COMPILER_VERSION}")
    set(Boost_COMPILER "-mgw${_boost_clang_major}")
    unset(_boost_clang_major)
endif ()

# ---------------------------------------------------------------------------
# Helper: create INTERFACE aliases for header-only components Caller must ensure Boost::headers
# already exists.
# ---------------------------------------------------------------------------
macro (_boost_ensure_interface_targets)
    if (NOT TARGET Boost::system)
        add_library(Boost::system INTERFACE IMPORTED GLOBAL)
        target_link_libraries(Boost::system INTERFACE Boost::headers)
    endif ()
    if (NOT TARGET Boost::asio)
        add_library(Boost::asio INTERFACE IMPORTED GLOBAL)
        target_link_libraries(Boost::asio INTERFACE Boost::headers Boost::system)
    endif ()
    if (NOT TARGET Boost::beast)
        add_library(Boost::beast INTERFACE IMPORTED GLOBAL)
        target_link_libraries(Boost::beast INTERFACE Boost::headers Boost::asio)
    endif ()
endmacro ()

# ---------------------------------------------------------------------------
# Helper: create the IMPORTED targets Boost::<json dependency>, Boost::json, Boost::url (every
# platform except SYSTEM/find_package). MSVC (--layout=system) is a
# genuine SHARED library with a separate .dll - needs IMPORTED_IMPLIB. The generic Windows branch
# (MinGW-WinLibs decorated .dll.a, or the static cross-compile build) keeps its existing
# single-IMPORTED_LOCATION treatment (correctness for MinGW-WinLibs in practice comes from
# find_package(Boost CONFIG) on the ensuing reconfigure, not this fallback — see AUTO block above).
# ---------------------------------------------------------------------------
macro (_boost_make_windows_targets)
    if (_EP_ABI_FAMILY STREQUAL "MSVC")
        string(REPLACE ".lib" ".dll" _boost_dll_json_dep "${_boost_lib_json_dep}")
        string(REPLACE ".lib" ".dll" _boost_dll_json "${_boost_lib_json}")
        string(REPLACE ".lib" ".dll" _boost_dll_url "${_boost_lib_url}")

        add_library(Boost::${_boost_json_dep} SHARED IMPORTED GLOBAL)
        set_target_properties(
            Boost::${_boost_json_dep}
            PROPERTIES IMPORTED_LOCATION "${_boost_dll_json_dep}"
                       IMPORTED_IMPLIB "${_boost_lib_json_dep}"
                       INTERFACE_INCLUDE_DIRECTORIES "${_boost_inc}"
                       INTERFACE_SYSTEM_INCLUDE_DIRECTORIES "${_boost_inc}")
        add_library(Boost::json SHARED IMPORTED GLOBAL)
        set_target_properties(
            Boost::json
            PROPERTIES IMPORTED_LOCATION "${_boost_dll_json}"
                       IMPORTED_IMPLIB "${_boost_lib_json}"
                       INTERFACE_INCLUDE_DIRECTORIES "${_boost_inc}"
                       INTERFACE_SYSTEM_INCLUDE_DIRECTORIES "${_boost_inc}")
        target_link_libraries(Boost::json INTERFACE Boost::headers Boost::${_boost_json_dep})
        add_library(Boost::url SHARED IMPORTED GLOBAL)
        set_target_properties(
            Boost::url
            PROPERTIES IMPORTED_LOCATION "${_boost_dll_url}"
                       IMPORTED_IMPLIB "${_boost_lib_url}"
                       INTERFACE_INCLUDE_DIRECTORIES "${_boost_inc}"
                       INTERFACE_SYSTEM_INCLUDE_DIRECTORIES "${_boost_inc}")
        target_link_libraries(Boost::url INTERFACE Boost::headers)

        # <LIB>_DYN_LINK - CompilerSettings.cmake defines BOOST_ALL_NO_LIB (suppresses the MSVC
        # auto-link pragma), but without the paired *_DYN_LINK the Boost headers do NOT apply
        # dllimport to internal DATA symbols (BOOST_JSON_DECL/BOOST_CONTAINER_DECL/BOOST_URL_DECL
        # stay empty) - the linker looks for the "bare" symbol name instead of the __imp_ stub from
        # the import library -> undefined symbol. Reproduced when linking the application executable
        # (clang-cl-asan): boost::json::array::empty_/object::empty_/ detail::error_code_category.
        target_compile_definitions(Boost::${_boost_json_dep} INTERFACE ${_boost_json_dep_dyn_link})
        target_compile_definitions(Boost::json INTERFACE BOOST_JSON_DYN_LINK)
        target_compile_definitions(Boost::url INTERFACE BOOST_URL_DYN_LINK)

        unset(_boost_dll_json_dep)
        unset(_boost_dll_json)
        unset(_boost_dll_url)
    elseif (_EP_PLATFORM_WINDOWS AND _EP_WINDOWS_NATIVE)
        string(REPLACE ".dll.a" ".dll" _boost_dll_json_dep "${_boost_lib_json_dep}")
        string(REPLACE ".dll.a" ".dll" _boost_dll_json "${_boost_lib_json}")
        string(REPLACE ".dll.a" ".dll" _boost_dll_url "${_boost_lib_url}")

        add_library(Boost::${_boost_json_dep} SHARED IMPORTED GLOBAL)
        set_target_properties(
            Boost::${_boost_json_dep}
            PROPERTIES IMPORTED_LOCATION "${_boost_dll_json_dep}"
                       IMPORTED_IMPLIB "${_boost_lib_json_dep}"
                       INTERFACE_INCLUDE_DIRECTORIES "${_boost_inc}"
                       INTERFACE_SYSTEM_INCLUDE_DIRECTORIES "${_boost_inc}")
        add_library(Boost::json SHARED IMPORTED GLOBAL)
        set_target_properties(
            Boost::json
            PROPERTIES IMPORTED_LOCATION "${_boost_dll_json}"
                       IMPORTED_IMPLIB "${_boost_lib_json}"
                       INTERFACE_INCLUDE_DIRECTORIES "${_boost_inc}"
                       INTERFACE_SYSTEM_INCLUDE_DIRECTORIES "${_boost_inc}")
        target_link_libraries(Boost::json INTERFACE Boost::headers Boost::${_boost_json_dep})
        add_library(Boost::url SHARED IMPORTED GLOBAL)
        set_target_properties(
            Boost::url
            PROPERTIES IMPORTED_LOCATION "${_boost_dll_url}"
                       IMPORTED_IMPLIB "${_boost_lib_url}"
                       INTERFACE_INCLUDE_DIRECTORIES "${_boost_inc}"
                       INTERFACE_SYSTEM_INCLUDE_DIRECTORIES "${_boost_inc}")
        target_link_libraries(Boost::url INTERFACE Boost::headers)

        # Same class of problem with DATA symbols (BOOST_*_DECL/dllimport) as in the MSVC branch
        # above - MinGW GCC likewise implements BOOST_SYMBOL_IMPORT via __declspec(dllimport)
        # (boost/config.hpp). Not empirically confirmed for this toolchain - set by analogy,
        # verified by ci-local.ps1 windows.
        target_compile_definitions(Boost::${_boost_json_dep} INTERFACE ${_boost_json_dep_dyn_link})
        target_compile_definitions(Boost::json INTERFACE BOOST_JSON_DYN_LINK)
        target_compile_definitions(Boost::url INTERFACE BOOST_URL_DYN_LINK)

        unset(_boost_dll_json_dep)
        unset(_boost_dll_json)
        unset(_boost_dll_url)
    elseif (_EP_PLATFORM_WINDOWS)
        add_library(Boost::${_boost_json_dep} STATIC IMPORTED GLOBAL)
        set_target_properties(
            Boost::${_boost_json_dep}
            PROPERTIES IMPORTED_LOCATION "${_boost_lib_json_dep}"
                       INTERFACE_INCLUDE_DIRECTORIES "${_boost_inc}"
                       INTERFACE_SYSTEM_INCLUDE_DIRECTORIES "${_boost_inc}")
        add_library(Boost::json STATIC IMPORTED GLOBAL)
        set_target_properties(
            Boost::json
            PROPERTIES IMPORTED_LOCATION "${_boost_lib_json}"
                       INTERFACE_INCLUDE_DIRECTORIES "${_boost_inc}"
                       INTERFACE_SYSTEM_INCLUDE_DIRECTORIES "${_boost_inc}")
        target_link_libraries(Boost::json INTERFACE Boost::headers Boost::${_boost_json_dep})
        add_library(Boost::url STATIC IMPORTED GLOBAL)
        set_target_properties(
            Boost::url
            PROPERTIES IMPORTED_LOCATION "${_boost_lib_url}"
                       INTERFACE_INCLUDE_DIRECTORIES "${_boost_inc}"
                       INTERFACE_SYSTEM_INCLUDE_DIRECTORIES "${_boost_inc}")
        target_link_libraries(Boost::url INTERFACE Boost::headers)
        # Static Boost.Charconv leaves its libquadmath references to the consumer.
        if (_boost_json_dep STREQUAL "charconv")
            target_link_libraries(Boost::${_boost_json_dep} INTERFACE quadmath)
        endif ()
    else ()
        add_library(Boost::${_boost_json_dep} SHARED IMPORTED GLOBAL)
        set_target_properties(
            Boost::${_boost_json_dep}
            PROPERTIES IMPORTED_LOCATION "${_boost_lib_json_dep}"
                       INTERFACE_INCLUDE_DIRECTORIES "${_boost_inc}"
                       INTERFACE_SYSTEM_INCLUDE_DIRECTORIES "${_boost_inc}")
        add_library(Boost::json SHARED IMPORTED GLOBAL)
        set_target_properties(
            Boost::json
            PROPERTIES IMPORTED_LOCATION "${_boost_lib_json}"
                       INTERFACE_INCLUDE_DIRECTORIES "${_boost_inc}"
                       INTERFACE_SYSTEM_INCLUDE_DIRECTORIES "${_boost_inc}")
        target_link_libraries(Boost::json INTERFACE Boost::headers Boost::${_boost_json_dep})
        add_library(Boost::url SHARED IMPORTED GLOBAL)
        set_target_properties(
            Boost::url
            PROPERTIES IMPORTED_LOCATION "${_boost_lib_url}"
                       INTERFACE_INCLUDE_DIRECTORIES "${_boost_inc}"
                       INTERFACE_SYSTEM_INCLUDE_DIRECTORIES "${_boost_inc}")
        target_link_libraries(Boost::url INTERFACE Boost::headers)
    endif ()
endmacro ()

# ---------------------------------------------------------------------------
# SYSTEM
# ---------------------------------------------------------------------------
if (_boost_src STREQUAL "SYSTEM")
    # CMake 3.30 deprecated FindBoost (CMP0167) — Config mode first. The version floor is
    # BOOST_SYSTEM_MIN_VERSION (Versions.cmake). container is optional: boost_json's own config
    # pulls in whatever Boost.JSON of the installed version depends on. The search excludes the EP
    # prefixes (ep_find_system) and forgets cached Boost paths that point into them.
    ep_forget_prefix_cache_vars("^[Bb]oost_")
    ep_find_system(
        Boost ${BOOST_SYSTEM_MIN_VERSION}
        COMPONENTS json url
        OPTIONAL_COMPONENTS container
        CONFIG
        QUIET)
    # Same class of bug as in the AUTO branch below: a bare Boost_FOUND stays TRUE already via the
    # umbrella/headers, even if the requested COMPONENTS json/url are not found (find_package does
    # not fail on them without REQUIRED) - without an explicit TARGET check the SYSTEM branch would
    # silently consider Boost ready, and consumers would fail later at target_link_libraries(...
    # Boost::json) with an unclear error.
    if (NOT
        (Boost_FOUND
         AND TARGET Boost::json
         AND TARGET Boost::url))
        ep_find_system(
            Boost ${BOOST_SYSTEM_MIN_VERSION}
            COMPONENTS json url
            OPTIONAL_COMPONENTS container
            QUIET)
    endif ()
    if (NOT
        (Boost_FOUND
         AND TARGET Boost::json
         AND TARGET Boost::url))
        message(
            FATAL_ERROR
                "[Boost] BOOST_SOURCE=SYSTEM but Boost >= ${BOOST_SYSTEM_MIN_VERSION} not found")
    endif ()
    message(STATUS "[Boost] SYSTEM: ${Boost_VERSION}")
    if (NOT TARGET Boost::headers)
        add_library(Boost::headers INTERFACE IMPORTED GLOBAL)
        set_target_properties(
            Boost::headers PROPERTIES INTERFACE_INCLUDE_DIRECTORIES "${Boost_INCLUDE_DIRS}"
                                      INTERFACE_SYSTEM_INCLUDE_DIRECTORIES "${Boost_INCLUDE_DIRS}")
    endif ()
    _boost_ensure_interface_targets()
    return()
endif ()

# ---------------------------------------------------------------------------
# AUTO: try EP prefix first
# ---------------------------------------------------------------------------
ep_prefix_ready(boost ${_boost_pinned_version} _boost_prefix_ready)

if (_boost_prefix_ready)
    # On Windows cross-compile, skip find_package: the EP prefix may contain native Linux .so
    # artifacts from a prior build that CMake rejects as SHARED IMPORTED targets without
    # IMPORTED_IMPLIB on a Windows target.
    if (NOT (_EP_PLATFORM_WINDOWS AND CMAKE_CROSSCOMPILING))
        # Finding (msvc-rd verification): BoostConfig.cmake looks for STATIC component variants on
        # Windows by default ("static on Windows, shared otherwise" - the file's own documentation).
        # Our b2 build on MSVC-ABI produces ONLY shared (link=shared, below - doc/LICENSES.md,
        # section "Boost (Asio, Beast, JSON, URL, System)" records the SHARED architecture). Without
        # this Boost_json_FOUND/Boost_url_FOUND are silently FALSE (COMPONENTS without REQUIRED does
        # not fail find_package), while Boost_FOUND stays TRUE via the found headers/umbrella - the
        # Boost::json/Boost::url targets are simply not created, WITHOUT an error here (it fails
        # later, unclearly, in consumers' target_link_libraries).
        set(Boost_USE_STATIC_LIBS OFF)
        find_package(
            Boost ${BOOST_VERSION}
            COMPONENTS json url CONFIG
            QUIET HINTS ${_EP_HINT_DIRS} NO_DEFAULT_PATH)
        if (NOT Boost_FOUND)
            find_package(
                Boost ${BOOST_VERSION}
                COMPONENTS json url
                QUIET HINTS ${_EP_HINT_DIRS} NO_DEFAULT_PATH)
        endif ()
        # Finding (msvc-rd verification): a bare Boost_FOUND is not enough - BoostConfig.cmake sets
        # it TRUE already via the umbrella/headers alone, even if the requested COMPONENTS json/url
        # are not found (find_package does not fail on them without REQUIRED). Consequence: the
        # SuperBuild considered Boost "ready" and NEVER declared boost_ep as a dependency again, so
        # b2 (after an earlier failed attempt due to C1041, above) was not re-run - the
        # Boost::json/Boost::url targets were never created. The explicit TARGET check makes the
        # SuperBuild correctly treat Boost as not ready until the component .lib files actually
        # exist.
        if (Boost_FOUND
            AND TARGET Boost::json
            AND TARGET Boost::url)
            message(STATUS "[Boost] ${_boost_src}: found in EP prefix")
            if (NOT TARGET Boost::headers)
                add_library(Boost::headers INTERFACE IMPORTED GLOBAL)
                set_target_properties(
                    Boost::headers
                    PROPERTIES INTERFACE_INCLUDE_DIRECTORIES "${Boost_INCLUDE_DIRS}"
                               INTERFACE_SYSTEM_INCLUDE_DIRECTORIES "${Boost_INCLUDE_DIRS}")
            endif ()
            _boost_ensure_interface_targets()
            return()
        endif ()
    endif ()
    if (EXISTS "${_boost_lib_json}"
        AND EXISTS "${_boost_lib_url}"
        AND EXISTS "${_boost_lib_json_dep}")
        message(STATUS "[Boost] ${_boost_src}: found artifacts in EP prefix")
        file(MAKE_DIRECTORY "${_boost_inc}")
        # Finding: if the earlier find_package(Boost COMPONENTS json url CONFIG) above found only
        # the umbrella/headers (no json/url - the TARGET gate in the SYSTEM branch above), it may
        # have already created Boost::headers itself; a repeated add_library without a guard would
        # fail with "target already exists".
        if (NOT TARGET Boost::headers)
            add_library(Boost::headers INTERFACE IMPORTED GLOBAL)
            set_target_properties(
                Boost::headers PROPERTIES INTERFACE_INCLUDE_DIRECTORIES "${_boost_inc}"
                                          INTERFACE_SYSTEM_INCLUDE_DIRECTORIES "${_boost_inc}")
        endif ()
        _boost_ensure_interface_targets()
        _boost_make_windows_targets()
        return()
    endif ()
endif ()

# ---------------------------------------------------------------------------
# BUILD from source (AUTO fallback or explicit BUILD)
# ---------------------------------------------------------------------------
message(STATUS "[Boost] Building from source via b2 (${BOOST_VERSION})")

set(_boost_download_args URL "${BOOST_URL}" DOWNLOAD_EXTRACT_TIMESTAMP ON)
ep_source_hash_args(_hash_args boost BOOST_SHA256)
list(APPEND _boost_download_args ${_hash_args})

# b2 variant, link, threading — driven by the third-party build-type, independent of our own code's
# CMAKE_BUILD_TYPE.
set(_boost_variant "release")
if (EP_BUILD_TYPE STREQUAL "Debug")
    set(_boost_variant "debug")
endif ()

# Native Windows (WinLibs GCC, not cross) - bootstrap.bat/b2.exe, not bootstrap.sh/b2 (there is no
# --with-toolset for bootstrap.bat; the toolset argument is passed positionally, "gcc"). An import
# pair (shared), like the rest of Tier 1/2 in this tree - unlike the cross branch below, which
# deliberately stays static (avoids IMPORTED_IMPLIB for cross-built .dll.a).
if (_EP_ABI_FAMILY STREQUAL "MSVC")
    # Native MSVC. Same bare-executable-name-from-CWD issue as the gcc branch below
    # (guess_toolset.bat "not recognized" without "." on PATH) - same fix. bootstrap.bat with no
    # toolset arg failed to auto-detect VS2022 ("Could not find a suitable toolset" - reproduced);
    # passing "vc143" explicitly (VS2022's MSVC toolset per bootstrap.bat's own supported-toolset
    # list) sidesteps detection entirely. --layout=system (instead of the default
    # --layout=versioned) drops the "-vc143-mt-x64-1_91" decoration from installed filenames, giving
    # predictable plain names (boost_json.lib/.dll) instead of needing find_package's own
    # toolset-tag auto-detection (which is fragile for non-vanilla compiler setups).
    set(_boost_bootstrap_cmd
        ${CMAKE_COMMAND}
        -E
        env
        --modify
        "PATH=path_list_prepend:."
        <SOURCE_DIR>/bootstrap.bat
        vc143)
    set(_boost_link_mode "shared")
    # runtime-link=shared: DLL C++ runtime (matches CMAKE_MSVC_RUNTIME_LIBRARY=MultiThreadedDLL in
    # WindowsMSVC.cmake) — b2's own default already is "shared" on this toolset, but spelling it out
    # removes any doubt. runtime-debugging=off: `runtime-link` selects only static-vs-dynamic CRT,
    # while debug-vs-release CRT (/MD vs /MDd) is controlled by the SEPARATE b2 property
    # `runtime-debugging`, which by default follows `variant` (debug variant -> runtime-debugging=on
    # -> /MDd). On MSVC-ABI Debug third-party (-DCMAKE_BUILD_TYPE=Debug / -DEP_BUILD_TYPE=Debug,
    # _boost_variant="debug" below) this produced boost_json.dll/-url/-container built against
    # ucrtbased.dll/MSVCP140D.dll, while the rest of the tree (our code via
    # CMAKE_MSVC_RUNTIME_LIBRARY, and all other CMake-based EPs via the
    # forwarded CMAKE_TOOLCHAIN_FILE in _ep_common_cmake_args()) is invariably on /MD - mixing /MD
    # and /MDd in one process is undefined behavior (separate CRT heaps): reproduced a
    # heap-corruption crash ("AddressSanitizer: attempting free on address which was not
    # malloc()-ed", ucrtbased.dll stack, before main()) in domain_tests.exe. An explicit
    # `runtime-debugging=off` keeps the debug variant (optimization/NDEBUG semantics unchanged)
    # while forcing the CRT to /MD for BOTH variants, consistent with the rest of the project.
    set(_boost_extra_b2_args "toolset=msvc" "target-os=windows" "address-model=64"
                             "--layout=system" "runtime-link=shared" "runtime-debugging=off")
    if (_EP_SANITIZER_KIND STREQUAL "clang-cl")
        # AddressSanitizer: cl.exe ships a second ASan runtime, so the libraries are built with
        # clang-cl through the b2 clang-win toolset (user config names the compiler; precedent: the
        # clang-osp user config in the macOS branch below). bootstrap.bat vc143 above still builds
        # b2 itself with MSVC. The sanitizer flags come from the shared block after this if().
        set(_boost_clang_win_config "${CMAKE_BINARY_DIR}/_boost_user_config_clang_win.jam")
        file(WRITE "${_boost_clang_win_config}" "using clang-win : : \"${CMAKE_CXX_COMPILER}\" ;\n")
        list(TRANSFORM _boost_extra_b2_args REPLACE "^toolset=msvc$" "toolset=clang-win")
        list(APPEND _boost_extra_b2_args "--user-config=${_boost_clang_win_config}")
    endif ()
    # b2 has no native RelWithDebInfo variant (only debug/release — see _boost_variant below);
    # EP_BUILD_TYPE=RelWithDebInfo would otherwise fall into plain variant=release with no .pdb,
    # unlike the rest of the project's RelWithDebInfo builds (optimized + debug info). Emulate it
    # explicitly.
    if (EP_BUILD_TYPE STREQUAL "RelWithDebInfo")
        # /FS - without it a parallel build of one b2 target (several cl.exe with /Zi, -j24) fails
        # with C1041 "cannot open program database 'vc140.pdb'" - all processes write to the default
        # .pdb at the same time. /FS serializes access via mspdbsrv. A separate list element
        # (repeated cxxflags), not one string "/Zi /FS" - consistent with how b2 accepts repeated
        # free-feature properties in other branches of this file.
        list(APPEND _boost_extra_b2_args "cxxflags=/Zi" "cxxflags=/FS" "linkflags=/DEBUG")
    endif ()
elseif (_EP_WINDOWS_NATIVE)
    # Finding: bootstrap.bat -> build.bat -> `call config_toolset.bat` - WITHOUT a ".\" prefix. On
    # this machine a bare file name from the current directory is NOT resolved via `cmd /c`
    # (verified: `cmd /c config_toolset.bat` with the right CWD fails with "not recognized", `cmd /c
    # .\config_toolset.bat` works; `Get-MpThreatDetection`/the Defender log show no detections or
    # blocks during the session - AV is ruled out). This is not Boost's own code, which we patch,
    # but a system-wide absence of "." in the executable search path (a typical security hardening,
    # e.g. NoDefaultCurrentDirectoryInExePath). Fix: temporarily prepend "." to PATH for this
    # configure call only (verified: `$env:PATH = ".;" + $env:PATH` before the same call gives exit
    # 0). Finding: manually constructing "PATH=.;$ENV{PATH}" as ONE string argument failed twice -
    # CMake splits semicolons (the PATH separator) into elements of the ExternalProject_Add COMMAND
    # LIST BEFORE the build script is generated, even when escaped (`\;`) or quoted. Fix: `cmake -E
    # env --modify` (CMake >=3.25, the project requires 3.28): the official mechanism for list-like
    # env variables (PATH), needing no manual string assembly or escaping. bootstrap.bat compiles
    # b2.exe ITSELF (a step separate from the libraries below) and writes the line "using <toolset>
    # ;" to project-config.jam VERBATIM from the positional argument - without a compiler path.
    # Therefore the toolset argument here MUST always stay "gcc" (consistent with toolset=gcc in the
    # b2 install below): if "clang" were passed under llvm-mingw-asan, project-config.jam would get
    # "using clang ;", while the install step would still use toolset=gcc - without a matching
    # "using gcc ;" Boost.Build cannot auto-detect the compiler and fails with "CreateProcessA()
    # Windows API failed: 2" (reproduced). A separate problem is the bare compiler name: under
    # llvm-mingw-asan 'gcc'/'g++' may be absent from PATH altogether (reproduced:
    # config_toolset.bat's Config_GCC looks for a bare "g++", which does not exist unless CXX is
    # set) - bootstrap fails with "Command failed: 1". CXX=${CMAKE_CXX_COMPILER} removes the
    # dependency on a bare name on PATH (the same approach as CC= for LAME above) -
    # config_toolset.bat uses the already set CXX instead of searching by name; the "gcc" toolset
    # argument does not change, only the compiler that builds b2.exe (reproduced: bootstrap.bat gcc
    # with CXX=clang++.exe successfully builds b2.exe via clang++).
    set(_boost_bootstrap_cmd
        ${CMAKE_COMMAND}
        -E
        env
        --modify
        "PATH=path_list_prepend:."
        "CXX=${CMAKE_CXX_COMPILER}"
        <SOURCE_DIR>/bootstrap.bat
        gcc)
    set(_boost_link_mode "shared")
    # toolset=gcc for b2 install (the LIBRARIES, not bootstrap.bat above) - deliberately does NOT
    # depend on the compiler (see the Boost_COMPILER comment above in this file): llvm-mingw's clang
    # is GCC-ABI-compatible, and the Boost_COMPILER override compensates for the "-mgwNN" tag in
    # file names. --layout=system: without it b2 puts headers into include/boost-<ver>/boost/...
    # (versioned layout), unreachable for Boost::headers'
    # INTERFACE_INCLUDE_DIRECTORIES=<prefix>/include - reproduced fatal error:
    # boost/asio/any_io_executor.hpp: No such file or directory.
    set(_boost_extra_b2_args "toolset=gcc" "target-os=windows" "address-model=64" "--layout=system")
else ()
    set(_boost_bootstrap_cmd <SOURCE_DIR>/bootstrap.sh "--prefix=${EXTERNAL_INSTALL_PREFIX}"
                             "--with-libraries=json,url,${_boost_json_dep}")
    # Windows MinGW cross-compile: b2 needs a user-config.jam specifying the MinGW toolchain, plus
    # target-os/address-model flags.  Use static linking to avoid import-library (.dll.a) and
    # IMPORTED_IMPLIB complexity.
    if (_EP_PLATFORM_WINDOWS AND CMAKE_CROSSCOMPILING)
        set(_boost_link_mode "static")
        set(_boost_user_config "${CMAKE_BINARY_DIR}/_boost_user_config.jam")
        file(WRITE "${_boost_user_config}" "using gcc : mingw64 : ${CMAKE_CXX_COMPILER} ;\n")
        set(_boost_extra_b2_args "toolset=gcc-mingw64" "target-os=windows" "architecture=x86"
                                 "address-model=64" "--user-config=${_boost_user_config}")
    elseif (_EP_PLATFORM_MACOS)
        # macOS (Apple clang + system libc++): without an explicit toolset b2 builds Boost with the
        # default compiler without our SDK/architecture/deployment target. user-config sets our
        # compiler and flags (ep_compute_macos_toolchain_flags), toolset=clang-osp selects it. A b2
        # error fails the EP BUILD step - log in boost_ep-build-*.log (LOG_BUILD ON).
        ep_compute_macos_toolchain_flags(
            OUT_CFLAGS
            _boost_mac_cflags
            OUT_CXXFLAGS
            _boost_mac_cxxflags
            OUT_LDFLAGS
            _boost_mac_ldflags
            CFLAGS
            "${CMAKE_C_FLAGS}"
            CXXFLAGS
            "${CMAKE_CXX_FLAGS}"
            LDFLAGS
            "${CMAKE_SHARED_LINKER_FLAGS}"
            SYSROOT
            "${CMAKE_OSX_SYSROOT}"
            ARCH
            "${CMAKE_OSX_ARCHITECTURES}"
            TARGET
            "${CMAKE_OSX_DEPLOYMENT_TARGET}")
        set(_boost_link_mode "shared")
        set(_boost_user_config "${CMAKE_BINARY_DIR}/_boost_user_config.jam")
        file(WRITE "${_boost_user_config}"
             "using clang : osp : ${CMAKE_CXX_COMPILER} : <cflags>\"${_boost_mac_cflags}\" "
             "<cxxflags>\"${_boost_mac_cxxflags}\" <linkflags>\"${_boost_mac_ldflags}\" ;\n")
        set(_boost_extra_b2_args "toolset=clang-osp" "--user-config=${_boost_user_config}")
        unset(_boost_mac_cflags)
        unset(_boost_mac_cxxflags)
        unset(_boost_mac_ldflags)
    else ()
        set(_boost_link_mode "shared")
        # b2 libraries carry no RPATH and the RUNPATH of an executable is not transitive, so without
        # $ORIGIN libboost_json would load its Boost dependency from the system library path.
        set(_boost_extra_b2_args "linkflags=-Wl,-rpath,'\$ORIGIN'")
    endif ()
endif ()

if (_EP_SANITIZER_FLAGS)
    list(APPEND _boost_extra_b2_args "cflags=${_EP_SANITIZER_FLAGS}"
         "cxxflags=${_EP_SANITIZER_FLAGS}" "linkflags=${_EP_SANITIZER_LINK_FLAGS}")
endif ()

# Install lock - `b2 install` performs the install in the BUILD step (INSTALL_COMMAND is empty), so
# BUILD_COMMAND itself is locked.
ep_lock_command(_boost_lock_cmd "${EXTERNAL_INSTALL_PREFIX}/.superbuild.lock" boost_ep)
# Sources lock: the shared Boost source is patched (PATCH exists only for Boost before 1.93), and
# its bootstrap outputs (b2, project-config.jam) are deleted, regenerated and consumed by b2 install
# of every variant, so PATCH and the whole rm -> bootstrap -> b2 install sequence each hold it as
# one unit.
ep_lock_command(_boost_src_lock_cmd "${EP_SOURCES_DIR}/.sources.lock" boost_ep-build)

# Readiness marker (replaces the empty INSTALL_COMMAND - the real install already happened in the
# BUILD step above; ${CMAKE_COMMAND} -E true is a safe first command so the "install step done"
# semantics are not lost when combined with the COMMAND chain below).
ep_mark_ready_command(_boost_ready_cmd boost ${_boost_pinned_version})

# bootstrap.bat builds b2.exe (with extension) on Windows; bootstrap.sh (MSYS2/cross/POSIX) builds
# b2 without extension.
if (_EP_WINDOWS_NATIVE)
    set(_boost_b2_exe "b2.exe")
else ()
    set(_boost_b2_exe "b2")
endif ()

# Since 1.93 upstream renamed the patched macro and excludes clang-cl itself, so the patch would
# change nothing.
set(_boost_patch_args "")
if (BOOST_VERSION VERSION_LESS 1.93.0)
    set(_boost_patch_args
        PATCH_COMMAND ${_boost_src_lock_cmd} ${CMAKE_COMMAND} "-DBOOST_SRC_DIR=<SOURCE_DIR>" -P
        "${DEPS_BUILD_DIR}/patches/boost/patch_json_no_destroy_abi.cmake")
endif ()

ExternalProject_Add(
    boost_ep
    ${_boost_download_args}
    # One shared source for every tree/type/sanitizer variant: b2 object files go to the per-variant
    # <BINARY_DIR> (--build-dir below), so the source is written only by bootstrap (b2,
    # project-config.jam), which the BUILD step regenerates and uses under .sources.lock.
    SOURCE_DIR "${EP_SOURCES_DIR}/boost-${BOOST_VERSION}"
    UPDATE_DISCONNECTED ON
    UPDATE_COMMAND ""
    ${_boost_patch_args}
    CONFIGURE_COMMAND ""
    # Under .sources.lock as one unit (b2 and project-config.jam are toolset/prefix specific, so
    # another variant must not regenerate them between bootstrap and b2 install): delete the
    # previous variant's b2 and project-config.jam, bootstrap (requires cwd = Boost root), then
    # b2 install under the per-prefix .superbuild.lock.
    # --with-headers is mandatory: header-only modules (asio, beast, ...) are not dependencies of
    # json/url and their compiled dependency, so without it the install step does not copy them into
    # the prefix (fatal error: boost/asio/any_io_executor.hpp).
    # -a (rebuild all): b2 compares timestamps, and the release tarball's sources are older than
    # what an earlier Boost version left in <BINARY_DIR> and in the prefix, so a version change
    # would keep old object files and old headers.
    BUILD_COMMAND
        ${_boost_src_lock_cmd} ${CMAKE_COMMAND} -E rm -f <SOURCE_DIR>/${_boost_b2_exe}
        <SOURCE_DIR>/project-config.jam
        AND_THEN ${CMAKE_COMMAND} -E chdir <SOURCE_DIR> ${_boost_bootstrap_cmd}
        AND_THEN ${_boost_lock_cmd} ${CMAKE_COMMAND} -E chdir <SOURCE_DIR>
        <SOURCE_DIR>/${_boost_b2_exe}
        install -a "--build-dir=<BINARY_DIR>" "--prefix=${EXTERNAL_INSTALL_PREFIX}" "--with-headers"
        "--with-json" "--with-url" "--with-${_boost_json_dep}" variant=${_boost_variant}
        link=${_boost_link_mode} threading=multi ${_boost_extra_b2_args} -j${_EP_NPROC}
    INSTALL_COMMAND ${CMAKE_COMMAND} -E true ${_boost_ready_cmd}
    BUILD_BYPRODUCTS "${_boost_lib_json}" "${_boost_lib_url}" "${_boost_lib_json_dep}"
    LOG_DOWNLOAD ON
    LOG_CONFIGURE ON
    LOG_BUILD ON)

file(MAKE_DIRECTORY "${_boost_inc}")
# Finding: if find_package(Boost COMPONENTS json url CONFIG) in the AUTO branch above found only the
# umbrella/headers (no json/url - the TARGET gate in the SYSTEM branch above), it may have already
# created Boost::headers itself; a repeated add_library without a guard would fail with "target
# already exists".
if (NOT TARGET Boost::headers)
    add_library(Boost::headers INTERFACE IMPORTED GLOBAL)
    set_target_properties(
        Boost::headers PROPERTIES INTERFACE_INCLUDE_DIRECTORIES "${_boost_inc}"
                                  INTERFACE_SYSTEM_INCLUDE_DIRECTORIES "${_boost_inc}")
endif ()
_ep_make_sync_target(boost_ep)
set_property(
    TARGET Boost::headers
    APPEND
    PROPERTY INTERFACE_LINK_LIBRARIES _ep_sync_boost_ep)

_boost_ensure_interface_targets()
_boost_make_windows_targets()

# Ensure boost_ep actually builds before anything consumes these targets (same sync mechanism as
# Boost::headers above).
foreach (_boost_target Boost::${_boost_json_dep} Boost::json Boost::url)
    set_property(
        TARGET ${_boost_target}
        APPEND
        PROPERTY INTERFACE_LINK_LIBRARIES _ep_sync_boost_ep)
endforeach ()
unset(_boost_target)

ep_track_cmake_file(boost_ep "${CMAKE_CURRENT_LIST_FILE}")

unset(_boost_inc)
unset(_boost_lib_json)
unset(_boost_lib_url)
unset(_boost_lib_json_dep)
unset(_boost_json_dep)
unset(_boost_json_dep_dyn_link)
unset(_boost_patch_args)
unset(_boost_variant)
unset(_boost_bootstrap_cmd)
unset(_boost_download_args)
unset(_boost_link_mode)
unset(_boost_extra_b2_args)
unset(_boost_user_config)
unset(_boost_lock_cmd)
unset(_boost_src_lock_cmd)
unset(_boost_ready_cmd)
unset(_boost_prefix_ready)
unset(_boost_pinned_version)
