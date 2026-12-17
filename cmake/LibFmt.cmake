# deps-build/cmake/LibFmt.cmake
#
# Optional: only built when FMT_SOURCE=BUILD or fmt::fmt not found and spdlog requires external fmt
# (SPDLOG_FMT_EXTERNAL=ON, non-default). Default: stub — spdlog uses its own bundled fmt.
#
# Provides: fmt::fmt (STATIC IMPORTED) — only when FMT_SOURCE != OFF

ep_lib_source_resolve(FMT _fmt_src DEFAULT OFF)
set(_fmt_pinned_version "${FMT_VERSION}")

if (_fmt_src STREQUAL "OFF")
    return()
endif ()

set(_fmt_lib "${EXTERNAL_INSTALL_PREFIX}/lib/${_EP_STATIC_LIB_PREFIX}fmt${_EP_STATIC_LIB_SUFFIX}")
set(_fmt_inc "${EXTERNAL_INSTALL_PREFIX}/include")

if (_fmt_src STREQUAL "SYSTEM")
    find_package(fmt REQUIRED)
    return()
endif ()

ep_prefix_ready(fmt ${_fmt_pinned_version} _fmt_prefix_ready)

if (_fmt_prefix_ready)
    find_package(fmt QUIET HINTS ${_EP_HINT_DIRS} NO_DEFAULT_PATH)
    if (fmt_FOUND)
        return()
    endif ()
    if (EXISTS "${_fmt_lib}")
        ep_imported_library(fmt::fmt "${_fmt_lib}" "${_fmt_inc}")
        return()
    endif ()
endif ()

# Install lock.
ep_lock_command(_fmt_lock_cmd "${EXTERNAL_INSTALL_PREFIX}/.superbuild.lock" fmt_ep)
ep_mark_ready_command(_fmt_ready_cmd fmt ${_fmt_pinned_version})
ep_thirdparty_cmake_args(_fmt_cmake_args)

ExternalProject_Add(
    fmt_ep
    GIT_REPOSITORY "https://github.com/fmtlib/fmt.git"
    GIT_TAG "${FMT_VERSION}"
    GIT_SHALLOW ON
    UPDATE_DISCONNECTED ON
    UPDATE_COMMAND ""
    SOURCE_DIR "${EP_SOURCES_DIR}/fmt"
    CMAKE_ARGS ${_fmt_cmake_args}
    INSTALL_COMMAND ${_fmt_lock_cmd} ${CMAKE_COMMAND} --install <BINARY_DIR> ${_fmt_ready_cmd}
    BUILD_BYPRODUCTS "${_fmt_lib}"
    LOG_DOWNLOAD ON
    LOG_BUILD ON)

ep_verify_git_commit_step(fmt_ep "${EP_SOURCES_DIR}/fmt" FMT_GIT_COMMIT fmt)

ep_imported_library_from_ep(fmt::fmt fmt_ep "${_fmt_lib}" "${_fmt_inc}")
ep_track_cmake_file(fmt_ep "${CMAKE_CURRENT_LIST_FILE}")

unset(_fmt_lib)
unset(_fmt_inc)
unset(_fmt_cmake_args)
unset(_fmt_lock_cmd)
unset(_fmt_ready_cmd)
unset(_fmt_prefix_ready)
unset(_fmt_pinned_version)
