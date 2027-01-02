# deps-build/cmake/LibZlib.cmake
#
# Provides: Zlib::zlib (SHARED IMPORTED) Options:  ZLIB_SOURCE = OFF|SYSTEM|AUTO|BUILD (default)

ep_lib_source_resolve(ZLIB _zlib_src DEFAULT BUILD)
set(_zlib_pinned_version "${ZLIB_VERSION}")

if (_zlib_src STREQUAL "OFF")
    return()
endif ()

# zlib 1.4 sets OUTPUT_NAME of the shared target to "z" (libz.so, libz.dylib, libz.dll.a), on MSVC
# to "libz" (libz.lib; _EP_LIB_PREFIX is empty there).
if (_EP_ABI_FAMILY STREQUAL "MSVC")
    set(_zlib_name libz)
else ()
    set(_zlib_name z)
endif ()
# Name FFmpeg's configure searches for (see _zlib_ffmpeg_lib below).
if (UNIX)
    set(_zlib_ffmpeg_name z)
else ()
    set(_zlib_ffmpeg_name zlib)
endif ()
# zlib appends "d" debug postfix in Debug builds (set_target_properties DEBUG_POSTFIX) — same class
# as spdlog (LibSpdlog.cmake:13-20). Driven by the third-party build-type, independent of our own
# code's CMAKE_BUILD_TYPE; never fires on UNIX since non-MSVC-ABI third-party always builds
# RelWithDebInfo (ep_compute_thirdparty_build_type).
if (EP_BUILD_TYPE STREQUAL "Debug")
    string(APPEND _zlib_name "d")
endif ()
set(_zlib_lib "${EXTERNAL_INSTALL_PREFIX}/lib/${_EP_LIB_PREFIX}${_zlib_name}${_EP_LIB_SUFFIX}")
# "z" alias of the import library for consumers that link with -lz; it coincides with the real
# artifact everywhere except MSVC and Debug builds (then the copies below are skipped). A copy is
# enough: the import library records the real DLL name internally.
set(_zlib_alias_lib "${EXTERNAL_INSTALL_PREFIX}/lib/${_EP_LIB_PREFIX}z${_EP_LIB_SUFFIX}")
# patch_zlib_lib_name.cmake (shared ffmpeg_ep source tree — cannot itself be build-type-aware, see
# its own comment) rewrites configure's fallback to `-lzlib` on every platform; on Windows targets
# this unpostfixed "zlib" copy satisfies it. On UNIX the name is "z": the "d" alias of Debug builds.
set(_zlib_ffmpeg_lib
    "${EXTERNAL_INSTALL_PREFIX}/lib/${_EP_LIB_PREFIX}${_zlib_ffmpeg_name}${_EP_LIB_SUFFIX}")
set(_zlib_inc "${EXTERNAL_INSTALL_PREFIX}/include")

# Self-healing for the AUTO/BUILD "artifact already in prefix" shortcuts below (both branches return
# before ExternalProject_Add ever runs its INSTALL_COMMAND alias COMMAND) — a prefix built before
# this alias was introduced would otherwise still be missing it.
if (EXISTS "${_zlib_lib}" AND NOT EXISTS "${_zlib_alias_lib}")
    file(COPY_FILE "${_zlib_lib}" "${_zlib_alias_lib}")
endif ()
if (EXISTS "${_zlib_lib}"
    AND NOT _zlib_lib STREQUAL _zlib_ffmpeg_lib
    AND NOT EXISTS "${_zlib_ffmpeg_lib}")
    file(COPY_FILE "${_zlib_lib}" "${_zlib_ffmpeg_lib}")
endif ()

if (_zlib_src STREQUAL "SYSTEM")
    find_package(ZLIB QUIET)
    if (ZLIB_FOUND)
        add_library(Zlib::zlib ALIAS ZLIB::ZLIB)
        message(STATUS "[Zlib] SYSTEM")
        return()
    endif ()
    message(
        FATAL_ERROR "[Zlib] ZLIB_SOURCE=SYSTEM, but find_package(ZLIB) did not find a system zlib.")
endif ()

ep_prefix_ready(zlib ${_zlib_pinned_version} _zlib_prefix_ready)

if (_zlib_src STREQUAL "AUTO" AND _zlib_prefix_ready)
    find_package(ZLIB QUIET HINTS ${_EP_HINT_DIRS} NO_DEFAULT_PATH)
    if (ZLIB_FOUND)
        add_library(Zlib::zlib ALIAS ZLIB::ZLIB)
        message(STATUS "[Zlib] AUTO: found in EP prefix")
        return()
    endif ()
    if (EXISTS "${_zlib_lib}")
        ep_imported_library(Zlib::zlib "${_zlib_lib}" "${_zlib_inc}")
        message(STATUS "[Zlib] AUTO: found .so artifact")
        return()
    endif ()
endif ()

if (_zlib_src STREQUAL "BUILD" AND _zlib_prefix_ready)
    if (EXISTS "${_zlib_lib}")
        ep_imported_library(Zlib::zlib "${_zlib_lib}" "${_zlib_inc}")
        message(STATUS "[Zlib] BUILD: artifact exists in prefix")
        return()
    endif ()
endif ()

message(STATUS "[Zlib] Building from source (${ZLIB_VERSION})")

ep_thirdparty_cmake_args(_zlib_cmake_args -DZLIB_BUILD_TESTING=OFF)

# Install lock.
ep_lock_command(_zlib_lock_cmd "${EXTERNAL_INSTALL_PREFIX}/.superbuild.lock" zlib_ep)
ep_mark_ready_command(_zlib_ready_cmd zlib ${_zlib_pinned_version})

set(_zlib_alias_cmd)
set(_zlib_byproducts "${_zlib_lib}")
if (NOT _zlib_lib STREQUAL _zlib_alias_lib)
    set(_zlib_alias_cmd COMMAND ${CMAKE_COMMAND} -E copy "${_zlib_lib}" "${_zlib_alias_lib}")
    list(APPEND _zlib_byproducts "${_zlib_alias_lib}")
endif ()
if (NOT _zlib_lib STREQUAL _zlib_ffmpeg_lib)
    list(
        APPEND
        _zlib_alias_cmd
        COMMAND
        ${CMAKE_COMMAND}
        -E
        copy
        "${_zlib_lib}"
        "${_zlib_ffmpeg_lib}")
    list(APPEND _zlib_byproducts "${_zlib_ffmpeg_lib}")
endif ()

ExternalProject_Add(
    zlib_ep
    GIT_REPOSITORY "https://github.com/madler/zlib.git"
    GIT_TAG "${ZLIB_GIT_TAG}"
    GIT_SHALLOW ON
    UPDATE_DISCONNECTED ON
    UPDATE_COMMAND ""
    SOURCE_DIR "${EP_SOURCES_DIR}/zlib"
    CMAKE_ARGS ${_zlib_cmake_args}
    INSTALL_COMMAND ${_zlib_lock_cmd} ${CMAKE_COMMAND} --install <BINARY_DIR> ${_zlib_alias_cmd}
                    ${_zlib_ready_cmd}
    BUILD_BYPRODUCTS ${_zlib_byproducts}
    LOG_DOWNLOAD ON
    LOG_BUILD ON)

ep_verify_git_commit_step(zlib_ep "${EP_SOURCES_DIR}/zlib" ZLIB_GIT_COMMIT zlib)

ep_imported_library_from_ep(Zlib::zlib zlib_ep "${_zlib_lib}" "${_zlib_inc}")
ep_prestamp_git(zlib_ep "${EP_SOURCES_DIR}/zlib" "${ZLIB_GIT_TAG}")
ep_track_cmake_file(zlib_ep "${CMAKE_CURRENT_LIST_FILE}")

unset(_zlib_lib)
unset(_zlib_alias_lib)
unset(_zlib_ffmpeg_lib)
unset(_zlib_alias_cmd)
unset(_zlib_byproducts)
unset(_zlib_name)
unset(_zlib_ffmpeg_name)
unset(_zlib_inc)
unset(_zlib_lock_cmd)
unset(_zlib_ready_cmd)
unset(_zlib_prefix_ready)
unset(_zlib_pinned_version)
