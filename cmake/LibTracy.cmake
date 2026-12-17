# deps-build/cmake/LibTracy.cmake
#
# Provides: Tracy::TracyClient (STATIC IMPORTED), only when EP_ENABLE_TRACY=ON. Options:
# TRACY_SOURCE = AUTO|BUILD (default BUILD; OFF/SYSTEM are fatal).

if (NOT EP_ENABLE_TRACY)
    return()
endif ()

ep_lib_source_resolve(TRACY _tracy_src DEFAULT BUILD)
set(_tracy_pinned_version "${TRACY_VERSION}")

if (_tracy_src STREQUAL "OFF" OR _tracy_src STREQUAL "SYSTEM")
    message(
        FATAL_ERROR
            "[Tracy] EP_ENABLE_TRACY=ON requires TRACY_SOURCE=AUTO|BUILD: a system Tracy is not built with TRACY_MANUAL_LIFETIME/TRACY_DELAYED_INIT"
    )
endif ()

# Tracy installs the archive into lib/$<IF:$<CONFIG:Release>,,$<CONFIG>>. Multi-config generators
# are not supported.
if (NOT EP_BUILD_TYPE OR EP_BUILD_TYPE STREQUAL "Release")
    set(_tracy_cfg_dir "")
else ()
    set(_tracy_cfg_dir "/${EP_BUILD_TYPE}")
endif ()

set(_tracy_lib
    "${EXTERNAL_INSTALL_PREFIX}/lib${_tracy_cfg_dir}/${_EP_STATIC_LIB_PREFIX}TracyClient${_EP_STATIC_LIB_SUFFIX}"
)
# Tracy installs include/tracy/{tracy,client,common}. Two include roots are needed: include/
# (consumers use <tracy/Tracy.hpp>, <tracy/client/...>) and include/tracy (the installed headers
# include each other as <common/...> / <client/...>).
set(_tracy_inc "${EXTERNAL_INSTALL_PREFIX}/include" "${EXTERNAL_INSTALL_PREFIX}/include/tracy")

# Reuse key = version + Tracy flag set (if the set changes, the prefix is not reused).
set(_tracy_ready_key "${_tracy_pinned_version}+MANUAL_LIFETIME+ON_DEMAND=OFF+ONLY_LOCALHOST")
ep_prefix_ready(tracy ${_tracy_ready_key} _tracy_prefix_ready)

if (_tracy_prefix_ready AND EXISTS "${_tracy_lib}")
    ep_imported_static_library(Tracy::TracyClient "${_tracy_lib}" "${_tracy_inc}")
    message(STATUS "[Tracy] ${_tracy_src}: artifact exists in prefix")
else ()
    message(STATUS "[Tracy] Building from source (${TRACY_VERSION})")

    # LTO off: the prefix is shared by GCC and Clang presets (GCC-LTO objects are not linkable by
    # Clang), same as libebur128.
    ep_thirdparty_cmake_args(
        _tracy_cmake_args
        -DBUILD_SHARED_LIBS=OFF
        -DTRACY_STATIC=ON
        -DTRACY_ENABLE=ON
        -DTRACY_ON_DEMAND=OFF
        -DTRACY_MANUAL_LIFETIME=ON
        -DTRACY_NO_CRASH_HANDLER=ON
        -DTRACY_ONLY_LOCALHOST=ON
        -DTRACY_LTO=OFF
        -DCMAKE_INTERPROCEDURAL_OPTIMIZATION=OFF
        "-DCMAKE_PROJECT_Tracy_INCLUDE=${CMAKE_CURRENT_LIST_DIR}/tracy/TracyProjectInclude.cmake")

    ep_lock_command(_tracy_lock_cmd "${EXTERNAL_INSTALL_PREFIX}/.superbuild.lock" tracy_ep)
    ep_mark_ready_command(_tracy_ready_cmd tracy ${_tracy_ready_key})

    ExternalProject_Add(
        tracy_ep
        GIT_REPOSITORY "https://github.com/wolfpld/tracy.git"
        GIT_TAG "${TRACY_GIT_TAG}"
        GIT_SHALLOW ON
        UPDATE_DISCONNECTED ON
        UPDATE_COMMAND ""
        SOURCE_DIR "${EP_SOURCES_DIR}/tracy"
        CMAKE_ARGS ${_tracy_cmake_args}
        INSTALL_COMMAND ${_tracy_lock_cmd} ${CMAKE_COMMAND} --install <BINARY_DIR> --config
                        ${EP_BUILD_TYPE} ${_tracy_ready_cmd}
        BUILD_BYPRODUCTS "${_tracy_lib}"
        LOG_DOWNLOAD ON
        LOG_BUILD ON)

    ep_verify_git_commit_step(tracy_ep "${EP_SOURCES_DIR}/tracy" TRACY_GIT_COMMIT tracy)

    ep_imported_static_library_from_ep(Tracy::TracyClient tracy_ep "${_tracy_lib}" "${_tracy_inc}")
    ep_prestamp_git(tracy_ep "${EP_SOURCES_DIR}/tracy" "${TRACY_GIT_TAG}")
    # One call (it defines a step): the list tracks both this file and the injected include.
    ep_track_cmake_file(
        tracy_ep
        "${CMAKE_CURRENT_LIST_FILE};${CMAKE_CURRENT_LIST_DIR}/tracy/TracyProjectInclude.cmake")
endif ()

# Shared block (EP and reuse branches): consumers need the same macros as the client library.
set_property(
    TARGET Tracy::TracyClient
    APPEND
    PROPERTY INTERFACE_COMPILE_DEFINITIONS TRACY_ENABLE TRACY_MANUAL_LIFETIME TRACY_DELAYED_INIT)
find_package(Threads REQUIRED)
set_property(
    TARGET Tracy::TracyClient
    APPEND
    PROPERTY INTERFACE_LINK_LIBRARIES Threads::Threads ${CMAKE_DL_LIBS})
if (WIN32)
    set_property(
        TARGET Tracy::TracyClient
        APPEND
        PROPERTY INTERFACE_LINK_LIBRARIES ws2_32 dbghelp secur32)
endif ()

unset(_tracy_src)
unset(_tracy_cfg_dir)
unset(_tracy_lib)
unset(_tracy_inc)
unset(_tracy_cmake_args)
unset(_tracy_lock_cmd)
unset(_tracy_ready_cmd)
unset(_tracy_prefix_ready)
unset(_tracy_pinned_version)
