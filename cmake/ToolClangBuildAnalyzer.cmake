# deps-build/cmake/ToolClangBuildAnalyzer.cmake
#
# ClangBuildAnalyzer (CBA) — optional HOST utility for -ftime-trace analysis for tools/build_metrics
# (deep mode). NOT a library: the Tool prefix does not fall under the Lib* invariants.
#
# Gates: ENABLE_BUILD_METRICS=ON and Clang with the GNU frontend (CBA reads only clang traces; GCC
# and clang-cl/MSVC do not need it). Strategy CLANG_BUILD_ANALYZER_SOURCE = OFF|SYSTEM|AUTO
# (default)|BUILD: OFF — no EP; SYSTEM — find_program (HINTS EP_PREBUILT_PREFIX/bin), mandatory;
# AUTO — find_program, otherwise EP; BUILD — always EP.
#
# Sets (plain variables): EP_CLANG_BUILD_ANALYZER_EXECUTABLE — path to the binary (found or the one
# the EP will build; empty if CBA is not used); EP_CLANG_BUILD_ANALYZER_EP_TARGET —
# clang_build_analyzer_ep, if the EP is created.
#
# Deliberate exception (as with icu_native_ep): built by the host compiler without a toolchain file
# into the private ${CMAKE_BINARY_DIR}/_host_tools, NOT into the shared EXTERNAL_INSTALL_PREFIX
# (target ABI). Hence no ep_lock_command and no readiness marker. EXCLUDE_FROM_ALL: CBA does not
# pollute the metrics of the main build, the orchestrator builds it with a separate command before
# it.

if (NOT ENABLE_BUILD_METRICS)
    # by design silent: ENABLE_BUILD_METRICS=OFF — zero footprint (no messages in ordinary builds)
    return()
endif ()

if (NOT CMAKE_CXX_COMPILER_ID MATCHES "^(Apple)?Clang$" OR NOT CMAKE_CXX_COMPILER_FRONTEND_VARIANT
                                                           STREQUAL "GNU")
    message(
        STATUS
            "[ClangBuildAnalyzer] Not needed: compiler ${CMAKE_CXX_COMPILER_ID} (frontend '${CMAKE_CXX_COMPILER_FRONTEND_VARIANT}') — CBA reads only clang -ftime-trace (GNU frontend)"
    )
    return()
endif ()

ep_lib_source_resolve(CLANG_BUILD_ANALYZER _cba_src DEFAULT AUTO)

set(EP_CLANG_BUILD_ANALYZER_EXECUTABLE "")
set(EP_CLANG_BUILD_ANALYZER_EP_TARGET "")

if (_cba_src STREQUAL "OFF")
    message(STATUS "[ClangBuildAnalyzer] CLANG_BUILD_ANALYZER_SOURCE=OFF — CBA is not used")
    return()
endif ()

if (NOT _cba_src STREQUAL "BUILD")
    set(_cba_hints "")
    if (EP_PREBUILT_PREFIX)
        set(_cba_hints HINTS "${EP_PREBUILT_PREFIX}/bin")
    endif ()
    find_program(_cba_found NAMES ClangBuildAnalyzer ${_cba_hints} NO_CACHE)
    if (_cba_found)
        message(STATUS "[ClangBuildAnalyzer] ${_cba_src}: found ${_cba_found}")
        set(EP_CLANG_BUILD_ANALYZER_EXECUTABLE "${_cba_found}")
        return()
    endif ()
    if (_cba_src STREQUAL "SYSTEM")
        message(
            FATAL_ERROR
                "[ClangBuildAnalyzer] CLANG_BUILD_ANALYZER_SOURCE=SYSTEM, but ClangBuildAnalyzer was not found in PATH/EP_PREBUILT_PREFIX/bin. Install it or use AUTO|BUILD|OFF."
        )
    endif ()
endif ()

message(
    STATUS
        "[ClangBuildAnalyzer] Built as host EP clang_build_analyzer_ep (${CLANG_BUILD_ANALYZER_VERSION}, ${_cba_src}); build with: cmake --build <dir> --target clang_build_analyzer_ep"
)

set(_cba_host_dir "${CMAKE_BINARY_DIR}/_host_tools")
set(_cba_exe "${_cba_host_dir}/bin/ClangBuildAnalyzer${CMAKE_HOST_EXECUTABLE_SUFFIX}")

# Argument order matters: BUILD_BYPRODUCTS goes right before EXCLUDE_FROM_ALL (cmake_parse_arguments
# does not mix the list with the following keywords). The preset compilers are passed explicitly: in
# the Docker image PATH leads to a ccache symlink.
ExternalProject_Add(
    clang_build_analyzer_ep
    URL "${CLANG_BUILD_ANALYZER_URL}"
    URL_HASH SHA256=${CLANG_BUILD_ANALYZER_SHA256}
    DOWNLOAD_EXTRACT_TIMESTAMP ON
    SOURCE_DIR "${_cba_host_dir}/cba-src"
    UPDATE_COMMAND ""
    BINARY_DIR "${_cba_host_dir}/cba-build"
    INSTALL_COMMAND
        ${CMAKE_COMMAND} -E copy "<BINARY_DIR>/ClangBuildAnalyzer${CMAKE_HOST_EXECUTABLE_SUFFIX}"
        "${_cba_host_dir}/bin/"
    CMAKE_ARGS -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX=${_cba_host_dir}/cba-install
               -DCMAKE_C_COMPILER=${CMAKE_C_COMPILER} -DCMAKE_CXX_COMPILER=${CMAKE_CXX_COMPILER}
    BUILD_BYPRODUCTS "${_cba_exe}"
    EXCLUDE_FROM_ALL ON
    LOG_DOWNLOAD ON
    LOG_BUILD ON
    LOG_OUTPUT_ON_FAILURE ON)

ep_track_cmake_file(clang_build_analyzer_ep "${CMAKE_CURRENT_LIST_FILE}")

set(EP_CLANG_BUILD_ANALYZER_EXECUTABLE "${_cba_exe}")
set(EP_CLANG_BUILD_ANALYZER_EP_TARGET clang_build_analyzer_ep)
