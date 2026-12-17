# deps-build/cmake/LibGTest.cmake
#
# Provides: GTest::gtest GTest::gtest_main GTest::gmock Options:  GTEST_SOURCE = OFF|SYSTEM|AUTO
# (default)|BUILD Note:     Only included when EP_BUILD_TESTS=ON
#
# GTest/GMock are the ONLY exception to the shared third-party tree (verified empirically): a
# GTest/GMock built with NDEBUG (RelWithDebInfo) combined with our test code without NDEBUG (Debug)
# gives an incompatible internal ABI — reproduced deterministically:
# `AudioEngineDsdPathTest.StopOnStrand_DsdSession_ClosesDsdDecoder` crashes with SIGSEGV in
# std::_Sp_counted_base::_M_release 3/3 with a shared RelWithDebInfo gtest, and PASSES 3/3 after
# replacing only libgtest*/libgmock*.so with a Debug build (everything else third-party stayed
# RelWithDebInfo) — isolated by A/B binary swapping. Therefore GTest is built into a SEPARATE,
# per-CMAKE_BUILD_TYPE subtree (not EP_BUILD_TYPE) — the only way to guarantee an NDEBUG match
# between GTest and the code that links it.

if (NOT EP_BUILD_TESTS AND NOT EP_BUILD_INTEGRATION_TESTS)
    return()
endif ()

ep_lib_source_resolve(GTEST _gtest_src DEFAULT AUTO)
set(_gtest_pinned_version "${GTEST_VERSION}")

if (_gtest_src STREQUAL "OFF")
    return()
endif ()

# Exception: own per-CMAKE_BUILD_TYPE prefix instead of the shared EXTERNAL_INSTALL_PREFIX.
set(_gtest_prefix "${EXTERNAL_INSTALL_PREFIX}/gtest-${CMAKE_BUILD_TYPE}")

# Windows: build as STATIC to avoid the crtexewin.o / WinMain issue. SHARED import stubs (.dll.a) do
# not provide a strong main() symbol, so MinGW-w64 v14's crtexewin.o fills the slot with a main()
# that calls WinMain() — causing an undefined reference.  A static .a links main() directly,
# resolving the symbol before crtexewin.o is considered.
if (_EP_PLATFORM_WINDOWS)
    set(_gtest_static ON)
    set(_gtest_lib "${_gtest_prefix}/lib/${_EP_STATIC_LIB_PREFIX}gtest${_EP_STATIC_LIB_SUFFIX}")
    set(_gtest_main_lib
        "${_gtest_prefix}/lib/${_EP_STATIC_LIB_PREFIX}gtest_main${_EP_STATIC_LIB_SUFFIX}")
    set(_gmock_lib "${_gtest_prefix}/lib/${_EP_STATIC_LIB_PREFIX}gmock${_EP_STATIC_LIB_SUFFIX}")
elseif (_EP_PLATFORM_MACOS)
    set(_gtest_static OFF)
    set(_gtest_lib "${_gtest_prefix}/lib/libgtest.dylib")
    set(_gtest_main_lib "${_gtest_prefix}/lib/libgtest_main.dylib")
    set(_gmock_lib "${_gtest_prefix}/lib/libgmock.dylib")
else ()
    set(_gtest_static OFF)
    set(_gtest_lib "${_gtest_prefix}/lib/libgtest.so")
    set(_gtest_main_lib "${_gtest_prefix}/lib/libgtest_main.so")
    set(_gmock_lib "${_gtest_prefix}/lib/libgmock.so")
endif ()
set(_gtest_inc "${_gtest_prefix}/include")

if (_gtest_src STREQUAL "SYSTEM")
    find_package(GTest REQUIRED)
    message(STATUS "[GTest] SYSTEM")
    return()
endif ()

# The gtest.stamp marker is shared by all CMAKE_BUILD_TYPEs, while the artifacts live in
# gtest-${CMAKE_BUILD_TYPE}/ (see above) — this is safe precisely because "the marker is a
# necessary, not a sufficient condition": the marker only allows the probe below to treat what it
# finds as ready, while the probe itself (find_package/EXISTS) still searches the per-build-type
# subtree and fails if nothing is there.
ep_prefix_ready(gtest ${_gtest_pinned_version} _gtest_prefix_ready)

if (_gtest_prefix_ready)
    find_package(GTest QUIET HINTS "${_gtest_prefix}" NO_DEFAULT_PATH)
    if (GTest_FOUND)
        message(STATUS "[GTest] ${_gtest_src}: found in EP prefix")
        return()
    endif ()
    if (EXISTS "${_gtest_lib}")
        if (_gtest_static)
            ep_imported_static_library(GTest::gtest "${_gtest_lib}" "${_gtest_inc}")
            ep_imported_static_library(GTest::gtest_main "${_gtest_main_lib}" "${_gtest_inc}")
            ep_imported_static_library(GTest::gmock "${_gmock_lib}" "${_gtest_inc}")
        else ()
            ep_imported_library(GTest::gtest "${_gtest_lib}" "${_gtest_inc}")
            ep_imported_library(GTest::gtest_main "${_gtest_main_lib}" "${_gtest_inc}")
            ep_imported_library(GTest::gmock "${_gmock_lib}" "${_gtest_inc}")
        endif ()
        message(STATUS "[GTest] ${_gtest_src}: found artifacts (static=${_gtest_static})")
        return()
    endif ()
endif ()

message(STATUS "[GTest] Building from source (${GTEST_VERSION})")

if (_gtest_static)
    set(_gtest_shared_libs OFF)
else ()
    set(_gtest_shared_libs ON)
endif ()

# ep_cmake_args() (CMAKE_BUILD_TYPE of our code), NOT ep_thirdparty_cmake_args() — GTest must match
# the code that links it on NDEBUG, not the shared third-party build type. CMAKE_CXX_STANDARD is
# forced explicitly: ep_cmake_args() does not pass it, so without this gtest_ep configures under
# googletest's own default standard (lower than our C++23). On MSVC this leaves the gtest library
# without the char8_t branch `testing::internal::PrintU8StringTo` (the symbol is not emitted into
# the .lib when compiled without char8_t), while our C++23 code references it — LNK2001 when linking
# domain_tests, regardless of how "fresh" the gtest EP is.
ep_cmake_args(
    _gtest_cmake_args "-DBUILD_SHARED_LIBS=${_gtest_shared_libs}" -DINSTALL_GTEST=ON
    "-DCMAKE_INSTALL_PREFIX=${_gtest_prefix}" "-DCMAKE_CXX_STANDARD=${CMAKE_CXX_STANDARD}"
    -DCMAKE_CXX_STANDARD_REQUIRED=ON)
# Disable LTO on Windows: GTest's LTO IR objects mixed with Boost's non-LTO static library causes
# GCC to discard COMDAT sections during the LTO pass, leading to undefined reference errors at link
# time.
if (_EP_PLATFORM_WINDOWS)
    list(APPEND _gtest_cmake_args -DCMAKE_INTERPROCEDURAL_OPTIMIZATION=OFF)
endif ()

file(MAKE_DIRECTORY "${_gtest_prefix}")

# Install lock — the same .superbuild.lock as the rest of the tree (_gtest_prefix is a subdirectory
# of EXTERNAL_INSTALL_PREFIX, the same configure lock already covers it).
ep_lock_command(_gtest_lock_cmd "${EXTERNAL_INSTALL_PREFIX}/.superbuild.lock" gtest_ep)
ep_mark_ready_command(_gtest_ready_cmd gtest ${_gtest_pinned_version})

ExternalProject_Add(
    gtest_ep
    GIT_REPOSITORY "https://github.com/google/googletest.git"
    GIT_TAG "${GTEST_GIT_TAG}"
    GIT_SHALLOW ON
    UPDATE_DISCONNECTED ON
    UPDATE_COMMAND ""
    SOURCE_DIR "${EP_SOURCES_DIR}/googletest"
    INSTALL_DIR "${_gtest_prefix}"
    CMAKE_ARGS ${_gtest_cmake_args}
    INSTALL_COMMAND ${_gtest_lock_cmd} ${CMAKE_COMMAND} --install <BINARY_DIR> ${_gtest_ready_cmd}
    BUILD_BYPRODUCTS "${_gtest_lib}" "${_gtest_main_lib}" "${_gmock_lib}"
    LOG_DOWNLOAD ON
    LOG_BUILD ON)

ep_verify_git_commit_step(gtest_ep "${EP_SOURCES_DIR}/googletest" GTEST_GIT_COMMIT gtest)

if (_gtest_static)
    ep_imported_static_library_from_ep(GTest::gtest gtest_ep "${_gtest_lib}" "${_gtest_inc}")
    ep_imported_static_library_from_ep(GTest::gtest_main gtest_ep "${_gtest_main_lib}"
                                       "${_gtest_inc}")
    ep_imported_static_library_from_ep(GTest::gmock gtest_ep "${_gmock_lib}" "${_gtest_inc}")
else ()
    ep_imported_library_from_ep(GTest::gtest gtest_ep "${_gtest_lib}" "${_gtest_inc}")
    ep_imported_library_from_ep(GTest::gtest_main gtest_ep "${_gtest_main_lib}" "${_gtest_inc}")
    ep_imported_library_from_ep(GTest::gmock gtest_ep "${_gmock_lib}" "${_gtest_inc}")
endif ()
ep_prestamp_git(gtest_ep "${EP_SOURCES_DIR}/googletest" "${GTEST_GIT_TAG}")
ep_track_cmake_file(gtest_ep "${CMAKE_CURRENT_LIST_FILE}")

unset(_gtest_lib)
unset(_gtest_main_lib)
unset(_gmock_lib)
unset(_gtest_inc)
unset(_gtest_static)
unset(_gtest_shared_libs)
unset(_gtest_lock_cmd)
unset(_gtest_ready_cmd)
unset(_gtest_prefix)
unset(_gtest_prefix_ready)
unset(_gtest_pinned_version)
