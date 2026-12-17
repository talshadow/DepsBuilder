# deps-build/cmake/LibSpdlog.cmake
#
# Provides: spdlog::spdlog (SHARED IMPORTED) Options:  SPDLOG_SOURCE = OFF|SYSTEM|AUTO|BUILD
# (default)

ep_lib_source_resolve(SPDLOG _spdlog_src DEFAULT BUILD)
set(_spdlog_pinned_version "${SPDLOG_VERSION}")

if (_spdlog_src STREQUAL "OFF")
    return()
endif ()

# spdlog appends "d" debug postfix in Debug builds (set_target_properties DEBUG_POSTFIX). Use the
# correct name so the artifact-exists check and BUILD_BYPRODUCTS match reality. Driven by the
# third-party build-type, independent of our own code's CMAKE_BUILD_TYPE.
if (EP_BUILD_TYPE STREQUAL "Debug")
    set(_spdlog_dbg "d")
else ()
    set(_spdlog_dbg "")
endif ()
set(_spdlog_lib
    "${EXTERNAL_INSTALL_PREFIX}/lib/${_EP_LIB_PREFIX}spdlog${_spdlog_dbg}${_EP_LIB_SUFFIX}")
set(_spdlog_inc "${EXTERNAL_INSTALL_PREFIX}/include")

# libspdlog is built shared; without these definitions every consumer compiles spdlog header-only.
# Directory-wide, not on spdlog::spdlog: the headers sit in the shared EP prefix, so a target can
# include them without linking spdlog::spdlog and would silently get a second logger registry.
# find_package() branches get the definitions from spdlog's own exported config.
function (_ep_spdlog_use_compiled_library)
    add_compile_definitions(SPDLOG_COMPILED_LIB SPDLOG_SHARED_LIB FMT_SHARED)
endfunction ()

if (_spdlog_src STREQUAL "SYSTEM")
    find_package(spdlog REQUIRED)
    message(STATUS "[spdlog] SYSTEM: ${spdlog_VERSION}")
    return()
endif ()

ep_prefix_ready(spdlog ${_spdlog_pinned_version} _spdlog_prefix_ready)

if (_spdlog_src STREQUAL "AUTO" AND _spdlog_prefix_ready)
    find_package(spdlog QUIET HINTS ${_EP_HINT_DIRS} NO_DEFAULT_PATH)
    if (spdlog_FOUND)
        message(STATUS "[spdlog] AUTO: found in EP prefix")
        return()
    endif ()
    if (EXISTS "${_spdlog_lib}")
        ep_imported_library(spdlog::spdlog "${_spdlog_lib}" "${_spdlog_inc}")
        _ep_spdlog_use_compiled_library()
        message(STATUS "[spdlog] AUTO: found shared artifact")
        return()
    endif ()
endif ()

if (_spdlog_src STREQUAL "BUILD" AND _spdlog_prefix_ready)
    if (EXISTS "${_spdlog_lib}")
        ep_imported_library(spdlog::spdlog "${_spdlog_lib}" "${_spdlog_inc}")
        _ep_spdlog_use_compiled_library()
        message(STATUS "[spdlog] BUILD: artifact exists in prefix")
        return()
    endif ()
endif ()

message(STATUS "[spdlog] Building from source (${SPDLOG_VERSION})")

ep_thirdparty_cmake_args(_spdlog_cmake_args -DSPDLOG_BUILD_SHARED=ON -DSPDLOG_BUILD_EXAMPLE=OFF
                         -DSPDLOG_BUILD_TESTS=OFF -DSPDLOG_FMT_EXTERNAL=OFF)

# Install lock.
ep_lock_command(_spdlog_lock_cmd "${EXTERNAL_INSTALL_PREFIX}/.superbuild.lock" spdlog_ep)
ep_mark_ready_command(_spdlog_ready_cmd spdlog ${_spdlog_pinned_version})

ExternalProject_Add(
    spdlog_ep
    GIT_REPOSITORY "https://github.com/gabime/spdlog.git"
    GIT_TAG "${SPDLOG_GIT_TAG}"
    GIT_SHALLOW ON
    UPDATE_DISCONNECTED ON
    UPDATE_COMMAND ""
    SOURCE_DIR "${EP_SOURCES_DIR}/spdlog"
    CMAKE_ARGS ${_spdlog_cmake_args}
    INSTALL_COMMAND ${_spdlog_lock_cmd} ${CMAKE_COMMAND} --install <BINARY_DIR> ${_spdlog_ready_cmd}
    BUILD_BYPRODUCTS "${_spdlog_lib}"
    LOG_DOWNLOAD ON
    LOG_BUILD ON)

ep_verify_git_commit_step(spdlog_ep "${EP_SOURCES_DIR}/spdlog" SPDLOG_GIT_COMMIT spdlog)

ep_imported_library_from_ep(spdlog::spdlog spdlog_ep "${_spdlog_lib}" "${_spdlog_inc}")
_ep_spdlog_use_compiled_library()
ep_prestamp_git(spdlog_ep "${EP_SOURCES_DIR}/spdlog" "${SPDLOG_GIT_TAG}")
ep_track_cmake_file(spdlog_ep "${CMAKE_CURRENT_LIST_FILE}")

unset(_spdlog_lib)
unset(_spdlog_inc)
unset(_spdlog_lock_cmd)
unset(_spdlog_ready_cmd)
unset(_spdlog_prefix_ready)
unset(_spdlog_pinned_version)
