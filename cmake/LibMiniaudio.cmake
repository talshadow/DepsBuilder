# deps-build/cmake/LibMiniaudio.cmake
#
# miniaudio — header-only audio I/O library. Provides: miniaudio::miniaudio (INTERFACE IMPORTED)
# Options:  MINIAUDIO_SOURCE = OFF|SYSTEM|AUTO (default)|BUILD

ep_lib_source_resolve(MINIAUDIO _ma_src DEFAULT AUTO)
set(_ma_pinned_version "${MINIAUDIO_VERSION}")

if (_ma_src STREQUAL "OFF")
    return()
endif ()

set(_ma_inc "${EXTERNAL_INSTALL_PREFIX}/include")
set(_ma_header "${_ma_inc}/miniaudio.h")

if (_ma_src STREQUAL "SYSTEM")
    if (NOT EXISTS "${_ma_header}")
        message(FATAL_ERROR "[miniaudio] MINIAUDIO_SOURCE=SYSTEM but miniaudio.h not found")
    endif ()
    add_library(miniaudio::miniaudio INTERFACE IMPORTED GLOBAL)
    set_target_properties(
        miniaudio::miniaudio PROPERTIES INTERFACE_INCLUDE_DIRECTORIES "${_ma_inc}"
                                        INTERFACE_SYSTEM_INCLUDE_DIRECTORIES "${_ma_inc}")
    return()
endif ()

ep_prefix_ready(miniaudio ${_ma_pinned_version} _ma_prefix_ready)

if (_ma_src STREQUAL "AUTO" AND _ma_prefix_ready)
    if (EXISTS "${_ma_header}")
        add_library(miniaudio::miniaudio INTERFACE IMPORTED GLOBAL)
        set_target_properties(
            miniaudio::miniaudio PROPERTIES INTERFACE_INCLUDE_DIRECTORIES "${_ma_inc}"
                                            INTERFACE_SYSTEM_INCLUDE_DIRECTORIES "${_ma_inc}")
        message(STATUS "[miniaudio] AUTO: found header in EP prefix")
        return()
    endif ()
endif ()

if (_ma_src STREQUAL "BUILD" AND _ma_prefix_ready)
    if (EXISTS "${_ma_header}")
        add_library(miniaudio::miniaudio INTERFACE IMPORTED GLOBAL)
        set_target_properties(
            miniaudio::miniaudio PROPERTIES INTERFACE_INCLUDE_DIRECTORIES "${_ma_inc}"
                                            INTERFACE_SYSTEM_INCLUDE_DIRECTORIES "${_ma_inc}")
        message(STATUS "[miniaudio] BUILD: found header in EP prefix")
        return()
    endif ()
endif ()

message(STATUS "[miniaudio] Fetching header (${MINIAUDIO_VERSION})")

# Install lock — wraps the existing INSTALL_COMMAND; `cmake --install` is not applicable here
# (CONFIGURE_COMMAND "" — there is no cmake_install.cmake).
ep_lock_command(_ma_lock_cmd "${EXTERNAL_INSTALL_PREFIX}/.superbuild.lock" miniaudio_ep)
ep_mark_ready_command(_ma_ready_cmd miniaudio ${_ma_pinned_version})

ExternalProject_Add(
    miniaudio_ep
    GIT_REPOSITORY "https://github.com/mackron/miniaudio.git"
    GIT_TAG "${MINIAUDIO_GIT_TAG}"
    GIT_SHALLOW ON
    UPDATE_DISCONNECTED ON
    UPDATE_COMMAND ""
    SOURCE_DIR "${EP_SOURCES_DIR}/miniaudio"
    CONFIGURE_COMMAND ""
    BUILD_COMMAND ""
    INSTALL_COMMAND ${_ma_lock_cmd} ${CMAKE_COMMAND} -E copy <SOURCE_DIR>/miniaudio.h
                    "${_ma_inc}/miniaudio.h" ${_ma_ready_cmd}
    LOG_DOWNLOAD ON)

ep_verify_git_commit_step(miniaudio_ep "${EP_SOURCES_DIR}/miniaudio" MINIAUDIO_GIT_COMMIT miniaudio)

ep_imported_interface_from_ep(miniaudio::miniaudio miniaudio_ep "${_ma_inc}")
ep_prestamp_git(miniaudio_ep "${EP_SOURCES_DIR}/miniaudio" "${MINIAUDIO_GIT_TAG}")
ep_track_cmake_file(miniaudio_ep "${CMAKE_CURRENT_LIST_FILE}")

unset(_ma_inc)
unset(_ma_header)
unset(_ma_lock_cmd)
unset(_ma_ready_cmd)
unset(_ma_prefix_ready)
unset(_ma_pinned_version)
