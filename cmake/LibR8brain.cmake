# deps-build/cmake/LibR8brain.cmake
#
# Provides: r8brain::r8brain (STATIC IMPORTED) Options:  R8BRAIN_SOURCE = OFF|SYSTEM|AUTO
# (default)|BUILD
#
# r8brain v7.x ships no CMakeLists.txt; a minimal one (PFFFT_DOUBLE mode) is patched in from
# deps-build/patches/r8brain/CMakeLists.txt at EP configure time.
#
# GIT_SHALLOW must be OFF because R8BRAIN_GIT_TAG is a full commit SHA (r8brain has no stable
# release tags).

ep_lib_source_resolve(R8BRAIN _r8_src DEFAULT AUTO)
set(_r8_pinned_version "${R8BRAIN_GIT_COMMIT}")

if (_r8_src STREQUAL "OFF")
    return()
endif ()

# ---------------------------------------------------------------------------
# SYSTEM — search standard system paths (no EP hints)
# ---------------------------------------------------------------------------
if (_r8_src STREQUAL "SYSTEM")
    find_package(r8brain REQUIRED)
    message(STATUS "[r8brain] SYSTEM: ${r8brain_LIBRARY}")
    return()
endif ()

# ---------------------------------------------------------------------------
# AUTO — search EP prefix first; fall through to BUILD if not found
# ---------------------------------------------------------------------------
ep_prefix_ready(r8brain ${_r8_pinned_version} _r8_prefix_ready)

if (_r8_src STREQUAL "AUTO" AND _r8_prefix_ready)
    set(r8brain_ROOT "${EXTERNAL_INSTALL_PREFIX}")
    find_package(r8brain QUIET)
    unset(r8brain_ROOT)
    if (r8brain_FOUND)
        message(STATUS "[r8brain] AUTO: found in EP prefix (${r8brain_LIBRARY})")
        return()
    endif ()
endif ()

if (_r8_src STREQUAL "BUILD" AND _r8_prefix_ready)
    set(r8brain_ROOT "${EXTERNAL_INSTALL_PREFIX}")
    find_package(r8brain QUIET)
    unset(r8brain_ROOT)
    if (r8brain_FOUND)
        message(STATUS "[r8brain] BUILD: found in EP prefix (${r8brain_LIBRARY})")
        return()
    endif ()
endif ()

# ---------------------------------------------------------------------------
# BUILD from source via ExternalProject
# ---------------------------------------------------------------------------
message(STATUS "[r8brain] Building from source (${R8BRAIN_GIT_COMMIT})")

set(_r8_lib "${EXTERNAL_INSTALL_PREFIX}/lib/libr8brain.a")
set(_r8_inc "${EXTERNAL_INSTALL_PREFIX}/include/r8brain")

# r8brain is a static lib; Clang thin-LTO produces LLVM-IR objects that GNU ld cannot link. All
# other EP libs are shared so LTO is harmless there.
ep_thirdparty_cmake_args(_r8_cmake_args -DCMAKE_INTERPROCEDURAL_OPTIMIZATION=OFF)

# Install lock + sources lock — PATCH_COMMAND copies into the SHARED EP_SOURCES_DIR/r8brain, exactly
# the same class of race as lame_ep/sqlite_ep.
ep_lock_command(_r8_lock_cmd "${EXTERNAL_INSTALL_PREFIX}/.superbuild.lock" r8brain_ep)
ep_lock_command(_r8_src_lock_cmd "${EP_SOURCES_DIR}/.sources.lock" r8brain_ep-patch)
ep_mark_ready_command(_r8_ready_cmd r8brain ${_r8_pinned_version})

ExternalProject_Add(
    r8brain_ep
    GIT_REPOSITORY "https://github.com/avaneev/r8brain-free-src.git"
    GIT_TAG "${R8BRAIN_GIT_TAG}"
    GIT_SHALLOW OFF
    UPDATE_DISCONNECTED ON
    UPDATE_COMMAND ""
    SOURCE_DIR "${EP_SOURCES_DIR}/r8brain"
    PATCH_COMMAND ${_r8_src_lock_cmd} ${CMAKE_COMMAND} -E copy
                  "${DEPS_BUILD_DIR}/patches/r8brain/CMakeLists.txt" "<SOURCE_DIR>/CMakeLists.txt"
    CMAKE_ARGS ${_r8_cmake_args}
    INSTALL_COMMAND ${_r8_lock_cmd} ${CMAKE_COMMAND} --install <BINARY_DIR> ${_r8_ready_cmd}
    BUILD_BYPRODUCTS "${_r8_lib}"
    LOG_DOWNLOAD ON
    LOG_BUILD ON
    LOG_OUTPUT_ON_FAILURE ON)

ep_verify_git_commit_step(r8brain_ep "${EP_SOURCES_DIR}/r8brain" R8BRAIN_GIT_COMMIT r8brain)

file(MAKE_DIRECTORY "${_r8_inc}")
add_library(r8brain::r8brain STATIC IMPORTED GLOBAL)
set_target_properties(
    r8brain::r8brain
    PROPERTIES IMPORTED_LOCATION "${_r8_lib}"
               INTERFACE_INCLUDE_DIRECTORIES "${_r8_inc}"
               INTERFACE_SYSTEM_INCLUDE_DIRECTORIES "${_r8_inc}"
               INTERFACE_COMPILE_DEFINITIONS "R8B_PFFFT_DOUBLE=1")
add_dependencies(r8brain::r8brain r8brain_ep)
ep_track_cmake_file(r8brain_ep "${CMAKE_CURRENT_LIST_FILE}")

unset(_r8_lib)
unset(_r8_inc)
unset(_r8_cmake_args)
unset(_r8_lock_cmd)
unset(_r8_src_lock_cmd)
unset(_r8_ready_cmd)
unset(_r8_prefix_ready)
unset(_r8_pinned_version)
