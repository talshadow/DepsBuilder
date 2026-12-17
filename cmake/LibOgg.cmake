# deps-build/cmake/LibOgg.cmake
#
# Provides: Ogg::ogg (SHARED IMPORTED) Options:  OGG_SOURCE = OFF|SYSTEM|AUTO|BUILD (default)

ep_lib_source_resolve(OGG _ogg_src DEFAULT BUILD)
set(_ogg_pinned_version "${OGG_VERSION}")

if (_ogg_src STREQUAL "OFF")
    return()
endif ()

set(_ogg_lib "${EXTERNAL_INSTALL_PREFIX}/lib/${_EP_LIB_PREFIX}ogg${_EP_LIB_SUFFIX}")
set(_ogg_inc "${EXTERNAL_INSTALL_PREFIX}/include")

if (_ogg_src STREQUAL "SYSTEM")
    find_package(Ogg REQUIRED)
    return()
endif ()

ep_prefix_ready(ogg ${_ogg_pinned_version} _ogg_prefix_ready)

# Upstream libogg's CMake build names the physical file after CMAKE_SHARED_LIBRARY_PREFIX
# ("libogg.dll" on MinGW, "ogg.dll" on MSVC ABI where the prefix is empty), but bakes its own name
# "ogg.dll" into its export table: consumers (Vorbis, FFmpeg, Chromaprint) linked against Ogg::ogg
# import exactly "ogg.dll" (the same fact that scripts/deploy-windows-app.ps1 already works around
# for product deployment). ctest/gtest_discover_tests sees only EXTERNAL_INSTALL_PREFIX/bin
# (cmake/TestConfig.cmake); without an alias the loader cannot resolve this import during PRE_TEST
# discovery (STATUS_DLL_NOT_FOUND). On the MSVC ABI the source and the alias coincide, so
# copy_if_different becomes a no-op.
set(_ogg_dll
    "${EXTERNAL_INSTALL_PREFIX}/bin/${CMAKE_SHARED_LIBRARY_PREFIX}ogg${CMAKE_SHARED_LIBRARY_SUFFIX}"
)
set(_ogg_dll_alias "${EXTERNAL_INSTALL_PREFIX}/bin/ogg.dll")

if (_ogg_src STREQUAL "AUTO" AND _ogg_prefix_ready)
    find_package(Ogg QUIET HINTS ${_EP_HINT_DIRS} NO_DEFAULT_PATH)
    if (Ogg_FOUND)
        message(STATUS "[Ogg] AUTO: found in EP prefix")
        if (WIN32
            AND EXISTS "${_ogg_dll}"
            AND NOT EXISTS "${_ogg_dll_alias}")
            execute_process(COMMAND ${CMAKE_COMMAND} -E copy_if_different "${_ogg_dll}"
                                    "${_ogg_dll_alias}")
        endif ()
        return()
    endif ()
    if (EXISTS "${_ogg_lib}")
        ep_imported_library(Ogg::ogg "${_ogg_lib}" "${_ogg_inc}")
        if (WIN32
            AND EXISTS "${_ogg_dll}"
            AND NOT EXISTS "${_ogg_dll_alias}")
            execute_process(COMMAND ${CMAKE_COMMAND} -E copy_if_different "${_ogg_dll}"
                                    "${_ogg_dll_alias}")
        endif ()
        return()
    endif ()
endif ()

if (_ogg_src STREQUAL "BUILD" AND _ogg_prefix_ready)
    if (EXISTS "${_ogg_lib}")
        ep_imported_library(Ogg::ogg "${_ogg_lib}" "${_ogg_inc}")
        message(STATUS "[Ogg] BUILD: artifact exists in prefix")
        if (WIN32
            AND EXISTS "${_ogg_dll}"
            AND NOT EXISTS "${_ogg_dll_alias}")
            execute_process(COMMAND ${CMAKE_COMMAND} -E copy_if_different "${_ogg_dll}"
                                    "${_ogg_dll_alias}")
        endif ()
        return()
    endif ()
endif ()

message(STATUS "[Ogg] Building from source (${OGG_VERSION})")

ep_thirdparty_cmake_args(
    _ogg_cmake_args
    -DBUILD_TESTING=OFF
    # libogg's cmake_minimum_required(3.6) < 3.15 means CMP0091 defaults to OLD for its own
    # project() scope, so it silently ignores our toolchain's
    # CMAKE_MSVC_RUNTIME_LIBRARY=MultiThreadedDLL: the same class of bug as chromaprint's bad-free
    # (LibChromaprint.cmake).
    -DCMAKE_POLICY_DEFAULT_CMP0091=NEW)

# Install lock.
ep_lock_command(_ogg_lock_cmd "${EXTERNAL_INSTALL_PREFIX}/.superbuild.lock" ogg_ep)
ep_mark_ready_command(_ogg_ready_cmd ogg ${_ogg_pinned_version})

ExternalProject_Add(
    ogg_ep
    GIT_REPOSITORY "https://github.com/xiph/ogg.git"
    GIT_TAG "${OGG_GIT_TAG}"
    GIT_SHALLOW ON
    UPDATE_DISCONNECTED ON
    UPDATE_COMMAND ""
    SOURCE_DIR "${EP_SOURCES_DIR}/libogg"
    CMAKE_ARGS ${_ogg_cmake_args}
    INSTALL_COMMAND ${_ogg_lock_cmd} ${CMAKE_COMMAND} --install <BINARY_DIR> ${_ogg_ready_cmd}
    BUILD_BYPRODUCTS "${_ogg_lib}"
    LOG_DOWNLOAD ON
    LOG_BUILD ON)

ep_verify_git_commit_step(ogg_ep "${EP_SOURCES_DIR}/libogg" OGG_GIT_COMMIT ogg)

ep_imported_library_from_ep(Ogg::ogg ogg_ep "${_ogg_lib}" "${_ogg_inc}")
ep_prestamp_git(ogg_ep "${EP_SOURCES_DIR}/libogg" "${OGG_GIT_TAG}")
ep_track_cmake_file(ogg_ep "${CMAKE_CURRENT_LIST_FILE}")

# Build-time alias (the DLL does not exist yet at this configure if built from source, see the
# comment above). Windows only: on macOS/Linux ".dll" does not exist at all
# (CMAKE_SHARED_LIBRARY_SUFFIX is .dylib/.so, and shared libs go to lib/, not bin/), so an
# unconditional step there would fail with "No such file or directory".
if (WIN32)
    ExternalProject_Add_Step(
        ogg_ep alias_dll
        COMMAND ${CMAKE_COMMAND} -E copy_if_different "${_ogg_dll}" "${_ogg_dll_alias}"
        DEPENDEES install
        BYPRODUCTS "${_ogg_dll_alias}")
endif ()

unset(_ogg_lib)
unset(_ogg_inc)
unset(_ogg_dll)
unset(_ogg_dll_alias)
unset(_ogg_lock_cmd)
unset(_ogg_ready_cmd)
unset(_ogg_prefix_ready)
unset(_ogg_pinned_version)
