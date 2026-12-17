# deps-build/cmake/LibEbur128.cmake
#
# Provides: Ebur128::ebur128 (STATIC IMPORTED) Options:  EBUR128_SOURCE = OFF|SYSTEM|AUTO|BUILD
# (default)
#
# IMPORTANT: this file is INTENTIONALLY written after the static form of LibFmt.cmake (the STATIC
# variants of the path-resolution and imported-target helpers from Common.cmake), NOT after the form
# for SHARED artifacts from LibChromaprint.cmake (a different, SHARED-oriented helper for path
# resolution and the imported target). libebur128 is built statically here (-DBUILD_SHARED_LIBS=OFF
# below); the SHARED form resolves a path to .dll.a/.so, which never EXISTS for a static build, so
# the target is silently not created, the application's HAS_EBUR128 definition is not defined, and
# all integration points quietly degrade into their nullptr branches without any build error. Do NOT
# "unify" with LibChromaprint.cmake.

ep_lib_source_resolve(EBUR128 _ebur128_src DEFAULT BUILD)
set(_ebur128_pinned_version "${EBUR128_VERSION}")

if (_ebur128_src STREQUAL "OFF")
    return()
endif ()

set(_ebur128_lib
    "${EXTERNAL_INSTALL_PREFIX}/lib/${_EP_STATIC_LIB_PREFIX}ebur128${_EP_STATIC_LIB_SUFFIX}")
set(_ebur128_inc "${EXTERNAL_INSTALL_PREFIX}/include")

if (_ebur128_src STREQUAL "SYSTEM")
    # cmake has no built-in FindEbur128; use pkg-config directly (matches LibChromaprint.cmake's
    # SYSTEM branch — libebur128-dev ships a libebur128.pc).
    find_package(PkgConfig REQUIRED)
    pkg_check_modules(EBUR128_PC REQUIRED IMPORTED_TARGET libebur128)
    add_library(Ebur128::ebur128 ALIAS PkgConfig::EBUR128_PC)
    message(STATUS "[Ebur128] SYSTEM: pkg-config (${EBUR128_PC_VERSION})")
    return()
endif ()

ep_prefix_ready(ebur128 ${_ebur128_pinned_version} _ebur128_prefix_ready)

if (_ebur128_src STREQUAL "AUTO" AND _ebur128_prefix_ready)
    find_package(ebur128 QUIET HINTS ${_EP_HINT_DIRS} NO_DEFAULT_PATH)
    if (ebur128_FOUND)
        message(STATUS "[Ebur128] AUTO: found in EP prefix")
        return()
    endif ()
    if (EXISTS "${_ebur128_lib}")
        ep_imported_static_library(Ebur128::ebur128 "${_ebur128_lib}" "${_ebur128_inc}")
        message(STATUS "[Ebur128] AUTO: found static artifact")
        return()
    endif ()
endif ()

if (_ebur128_src STREQUAL "BUILD" AND _ebur128_prefix_ready)
    if (EXISTS "${_ebur128_lib}")
        ep_imported_static_library(Ebur128::ebur128 "${_ebur128_lib}" "${_ebur128_inc}")
        message(STATUS "[Ebur128] BUILD: artifact exists in prefix")
        return()
    endif ()
endif ()

message(STATUS "[Ebur128] Building from source (${EBUR128_VERSION})")

# A tiny C89 project: static linking removes an extra DLL from the installer. LTO is disabled: the
# prefix is shared between GCC and Clang presets, and Clang does not link GCC-LTO objects
# (.gnu.lto_*) (`undefined reference to ebur128_destroy`), same as r8brain.
ep_thirdparty_cmake_args(
    _ebur128_cmake_args -DBUILD_SHARED_LIBS=OFF -DCMAKE_INTERPROCEDURAL_OPTIMIZATION=OFF
    # libebur128 uses cmake_minimum_required(2.8.12) which CMake 4.x removed
    -DCMAKE_POLICY_VERSION_MINIMUM=3.5)

# Install lock: serializes the install step against configure/install of other trees that share the
# same EXTERNAL_INSTALL_PREFIX.
ep_lock_command(_ebur128_lock_cmd "${EXTERNAL_INSTALL_PREFIX}/.superbuild.lock" ebur128_ep)
ep_lock_command(_ebur128_src_lock_cmd "${EP_SOURCES_DIR}/.sources.lock" ebur128_ep-patch)
ep_mark_ready_command(_ebur128_ready_cmd ebur128 ${_ebur128_pinned_version})

ExternalProject_Add(
    ebur128_ep
    GIT_REPOSITORY "https://github.com/jiixyj/libebur128.git"
    GIT_TAG "${EBUR128_GIT_TAG}"
    GIT_SHALLOW ON
    UPDATE_DISCONNECTED ON
    UPDATE_COMMAND ""
    SOURCE_DIR "${EP_SOURCES_DIR}/ebur128"
    # ebur128_init() rewrites static tables on every call (data race); the patch fills them once.
    # Read-modify-write of the SHARED EP_SOURCES_DIR/ebur128 -> under .sources.lock.
    PATCH_COMMAND ${_ebur128_src_lock_cmd} ${CMAKE_COMMAND}
                  -DEBUR128_C=<SOURCE_DIR>/ebur128/ebur128.c -P
                  "${DEPS_BUILD_DIR}/patches/ebur128/patch_init_once.cmake"
    CMAKE_ARGS ${_ebur128_cmake_args}
    INSTALL_COMMAND ${_ebur128_lock_cmd} ${CMAKE_COMMAND} --install <BINARY_DIR>
                    ${_ebur128_ready_cmd}
    BUILD_BYPRODUCTS "${_ebur128_lib}"
    LOG_DOWNLOAD ON
    LOG_BUILD ON)

ep_verify_git_commit_step(ebur128_ep "${EP_SOURCES_DIR}/ebur128" EBUR128_GIT_COMMIT ebur128)

ep_imported_static_library_from_ep(Ebur128::ebur128 ebur128_ep "${_ebur128_lib}" "${_ebur128_inc}")
ep_prestamp_git(ebur128_ep "${EP_SOURCES_DIR}/ebur128" "${EBUR128_GIT_TAG}")
ep_track_cmake_file(ebur128_ep "${CMAKE_CURRENT_LIST_FILE}")

unset(_ebur128_lib)
unset(_ebur128_inc)
unset(_ebur128_cmake_args)
unset(_ebur128_lock_cmd)
unset(_ebur128_src_lock_cmd)
unset(_ebur128_ready_cmd)
unset(_ebur128_prefix_ready)
unset(_ebur128_pinned_version)
