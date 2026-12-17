# deps-build/cmake/LibVorbis.cmake
#
# Provides: Vorbis::vorbis Vorbis::vorbisenc Vorbis::vorbisfile (SHARED IMPORTED) Options:
# VORBIS_SOURCE = OFF|SYSTEM|AUTO|BUILD (default) Deps:     Ogg::ogg (LibOgg.cmake must be included
# first)

ep_lib_source_resolve(VORBIS _vorbis_src DEFAULT BUILD)
set(_vorbis_pinned_version "${VORBIS_VERSION}")

if (_vorbis_src STREQUAL "OFF")
    return()
endif ()

set(_vorbis_lib "${EXTERNAL_INSTALL_PREFIX}/lib/${_EP_LIB_PREFIX}vorbis${_EP_LIB_SUFFIX}")
set(_vorbisenc_lib "${EXTERNAL_INSTALL_PREFIX}/lib/${_EP_LIB_PREFIX}vorbisenc${_EP_LIB_SUFFIX}")
set(_vorbisfile_lib "${EXTERNAL_INSTALL_PREFIX}/lib/${_EP_LIB_PREFIX}vorbisfile${_EP_LIB_SUFFIX}")
set(_vorbis_inc "${EXTERNAL_INSTALL_PREFIX}/include")
# Needed for explicit OGG_LIBRARY arg to bypass FindOgg.cmake search
set(_vorbis_ogg_lib "${EXTERNAL_INSTALL_PREFIX}/lib/${_EP_LIB_PREFIX}ogg${_EP_LIB_SUFFIX}")

if (_vorbis_src STREQUAL "SYSTEM")
    find_package(Vorbis QUIET)
    if (Vorbis_FOUND)
        message(STATUS "[Vorbis] SYSTEM")
        return()
    endif ()
    # Fallback: distro packages (Ubuntu/Debian) ship no VorbisConfig.cmake
    find_package(PkgConfig REQUIRED)
    pkg_check_modules(VORBIS_PC REQUIRED IMPORTED_TARGET vorbis)
    pkg_check_modules(VORBISENC_PC REQUIRED IMPORTED_TARGET vorbisenc)
    pkg_check_modules(VORBISFILE_PC REQUIRED IMPORTED_TARGET vorbisfile)
    add_library(Vorbis::vorbis ALIAS PkgConfig::VORBIS_PC)
    add_library(Vorbis::vorbisenc ALIAS PkgConfig::VORBISENC_PC)
    add_library(Vorbis::vorbisfile ALIAS PkgConfig::VORBISFILE_PC)
    message(STATUS "[Vorbis] SYSTEM: pkg-config (${VORBIS_PC_VERSION})")
    return()
endif ()

ep_prefix_ready(vorbis ${_vorbis_pinned_version} _vorbis_prefix_ready)

if (_vorbis_src STREQUAL "AUTO" AND _vorbis_prefix_ready)
    find_package(Vorbis QUIET HINTS ${_EP_HINT_DIRS} NO_DEFAULT_PATH)
    if (Vorbis_FOUND)
        message(STATUS "[Vorbis] AUTO: found in EP prefix")
        return()
    endif ()
    if (EXISTS "${_vorbis_lib}")
        ep_imported_library(Vorbis::vorbis "${_vorbis_lib}" "${_vorbis_inc}")
        ep_imported_library(Vorbis::vorbisenc "${_vorbisenc_lib}" "${_vorbis_inc}")
        ep_imported_library(Vorbis::vorbisfile "${_vorbisfile_lib}" "${_vorbis_inc}")
        message(STATUS "[Vorbis] AUTO: found .so artifacts")
        return()
    endif ()
endif ()

if (_vorbis_src STREQUAL "BUILD" AND _vorbis_prefix_ready)
    if (EXISTS "${_vorbis_lib}")
        ep_imported_library(Vorbis::vorbis "${_vorbis_lib}" "${_vorbis_inc}")
        ep_imported_library(Vorbis::vorbisenc "${_vorbisenc_lib}" "${_vorbis_inc}")
        ep_imported_library(Vorbis::vorbisfile "${_vorbisfile_lib}" "${_vorbis_inc}")
        message(STATUS "[Vorbis] BUILD: artifacts exist in prefix")
        return()
    endif ()
endif ()

message(STATUS "[Vorbis] Building from source (${VORBIS_VERSION})")

ep_thirdparty_cmake_args(
    _vorbis_cmake_args
    -DBUILD_TESTING=OFF
    -DOGG_ROOT=${EXTERNAL_INSTALL_PREFIX}
    -DOgg_DIR=${EXTERNAL_INSTALL_PREFIX}/lib/cmake/Ogg
    # Explicit paths bypass FindOgg.cmake search which fails under cross-compile find_root_path ONLY
    # mode (HINTS paths get root-path prepended, mangling them)
    "-DOGG_LIBRARY=${_vorbis_ogg_lib}"
    "-DOGG_INCLUDE_DIR=${_vorbis_inc}"
    # libvorbis uses cmake_minimum_required < 3.5 which CMake 3.28 removed
    -DCMAKE_POLICY_VERSION_MINIMUM=3.5
    # libvorbis's cmake_minimum_required(2.8.12) < 3.15 means CMP0091 defaults to OLD for its own
    # project() scope, so it silently ignores our toolchain's
    # CMAKE_MSVC_RUNTIME_LIBRARY=MultiThreadedDLL: the same class of bug as chromaprint's bad-free
    # (LibChromaprint.cmake).
    -DCMAKE_POLICY_DEFAULT_CMP0091=NEW)

# ogg_ep exists only when Ogg is not marker-ready (readiness gate of LibOgg.cmake); when ogg is
# marker-ready, the dependency is by construction not needed: the artifacts are already complete.
_ep_collect_deps(_vorbis_deps FOR vorbis ogg_ep)

# Install lock + sources lock: patch_def.cmake does a read-modify-write of the DEF files in the
# SHARED EP_SOURCES_DIR/libvorbis/win32, exactly the same class of race as lame_ep/sqlite_ep.
ep_lock_command(_vorbis_lock_cmd "${EXTERNAL_INSTALL_PREFIX}/.superbuild.lock" vorbis_ep)
ep_lock_command(_vorbis_src_lock_cmd "${EP_SOURCES_DIR}/.sources.lock" vorbis_ep-patch)
ep_mark_ready_command(_vorbis_ready_cmd vorbis ${_vorbis_pinned_version})

ExternalProject_Add(
    vorbis_ep
    GIT_REPOSITORY "https://github.com/xiph/vorbis.git"
    GIT_TAG "${VORBIS_GIT_TAG}"
    GIT_SHALLOW ON
    UPDATE_DISCONNECTED ON
    UPDATE_COMMAND ""
    SOURCE_DIR "${EP_SOURCES_DIR}/libvorbis"
    PATCH_COMMAND ${_vorbis_src_lock_cmd} ${CMAKE_COMMAND} "-DWIN32_DIR=<SOURCE_DIR>/win32" -P
                  "${DEPS_BUILD_DIR}/patches/vorbis/patch_def.cmake"
    CMAKE_ARGS ${_vorbis_cmake_args}
    DEPENDS ${_vorbis_deps}
    INSTALL_COMMAND ${_vorbis_lock_cmd} ${CMAKE_COMMAND} --install <BINARY_DIR> ${_vorbis_ready_cmd}
    BUILD_BYPRODUCTS "${_vorbis_lib}" "${_vorbisenc_lib}" "${_vorbisfile_lib}"
    LOG_DOWNLOAD ON
    LOG_BUILD ON)

ep_verify_git_commit_step(vorbis_ep "${EP_SOURCES_DIR}/libvorbis" VORBIS_GIT_COMMIT vorbis)

ep_imported_library_from_ep(Vorbis::vorbis vorbis_ep "${_vorbis_lib}" "${_vorbis_inc}")
ep_imported_library_from_ep(Vorbis::vorbisenc vorbis_ep "${_vorbisenc_lib}" "${_vorbis_inc}")
ep_imported_library_from_ep(Vorbis::vorbisfile vorbis_ep "${_vorbisfile_lib}" "${_vorbis_inc}")
ep_prestamp_git(vorbis_ep "${EP_SOURCES_DIR}/libvorbis" "${VORBIS_GIT_TAG}")
ep_track_cmake_file(vorbis_ep "${CMAKE_CURRENT_LIST_FILE}")

unset(_vorbis_lib)
unset(_vorbisenc_lib)
unset(_vorbisfile_lib)
unset(_vorbis_inc)
unset(_vorbis_lock_cmd)
unset(_vorbis_src_lock_cmd)
unset(_vorbis_ready_cmd)
unset(_vorbis_prefix_ready)
unset(_vorbis_pinned_version)
