# deps-build/cmake/LibOpus.cmake
#
# Provides: Opus::opus (SHARED IMPORTED) Options:  OPUS_SOURCE = OFF|SYSTEM|AUTO|BUILD (default)

ep_lib_source_resolve(OPUS _opus_src DEFAULT BUILD)
set(_opus_pinned_version "${OPUS_VERSION}")

if (_opus_src STREQUAL "OFF")
    return()
endif ()

set(_opus_lib "${EXTERNAL_INSTALL_PREFIX}/lib/${_EP_LIB_PREFIX}opus${_EP_LIB_SUFFIX}")
set(_opus_inc "${EXTERNAL_INSTALL_PREFIX}/include")

if (_opus_src STREQUAL "SYSTEM")
    find_package(Opus QUIET)
    if (Opus_FOUND)
        message(STATUS "[Opus] SYSTEM")
        return()
    endif ()
    # Fallback: distro packages (Ubuntu/Debian) ship no OpusConfig.cmake
    find_package(PkgConfig REQUIRED)
    pkg_check_modules(OPUS_PC REQUIRED IMPORTED_TARGET opus)
    add_library(Opus::opus ALIAS PkgConfig::OPUS_PC)
    message(STATUS "[Opus] SYSTEM: pkg-config (${OPUS_PC_VERSION})")
    return()
endif ()

ep_prefix_ready(opus ${_opus_pinned_version} _opus_prefix_ready)

if (_opus_src STREQUAL "AUTO" AND _opus_prefix_ready)
    find_package(Opus QUIET HINTS ${_EP_HINT_DIRS} NO_DEFAULT_PATH)
    if (Opus_FOUND)
        message(STATUS "[Opus] AUTO: found in EP prefix")
        return()
    endif ()
    if (EXISTS "${_opus_lib}")
        ep_imported_library(Opus::opus "${_opus_lib}" "${_opus_inc}")
        message(STATUS "[Opus] AUTO: found .so artifact")
        return()
    endif ()
endif ()

if (_opus_src STREQUAL "BUILD" AND _opus_prefix_ready)
    if (EXISTS "${_opus_lib}")
        ep_imported_library(Opus::opus "${_opus_lib}" "${_opus_inc}")
        message(STATUS "[Opus] BUILD: artifact exists in prefix")
        return()
    endif ()
endif ()

message(STATUS "[Opus] Building from source (${OPUS_VERSION})")

ep_thirdparty_cmake_args(_opus_cmake_args -DOPUS_BUILD_PROGRAMS=OFF -DOPUS_BUILD_TESTING=OFF
                         -DOPUS_INSTALL_PKG_CONFIG_MODULE=OFF)

# clang-cl: opus/CMakeLists.txt gates its own -msse4.1/-mavx2/... per-file flags behind `if(NOT
# MSVC)` — CMake's MSVC variable is TRUE for clang-cl too (this project's own established clang-cl
# gotcha, CompilerSettings.cmake), so those flags never get added, but clang-cl's frontend (unlike
# real cl.exe) DOES enforce target-feature-gated intrinsics in opus's
# NSQ_sse4_1.c/VQ_WMat_EC_sse4_1.c etc — real, reproduced C1128-class build failure ("always_inline
# function '_mm_mul_epi32' requires target feature 'sse4.1'"). Real cl.exe needs no such flag
# (doesn't gate intrinsics this way), so this is clang-cl-only. Opus's own CPUID runtime dispatch
# (OPUS_X86_MAY_HAVE_*) means enabling these compile-time is safe — matches exactly what upstream
# already does for GCC/Clang, just applied to the whole target instead of per-file.
if (CMAKE_CXX_COMPILER_ID STREQUAL "Clang" AND _EP_ABI_FAMILY STREQUAL "MSVC")
    # The shared EP flags (sanitizer flags under EP_ASAN, empty otherwise) are merged in front of
    # the SIMD flags, so one -DCMAKE_<LANG>_FLAGS= carries both.
    ep_ep_lang_flags(_opus_c_base C)
    ep_ep_lang_flags(_opus_cxx_base CXX)
    ep_join_flags(_opus_c_flags "${_opus_c_base}" "-msse -msse2 -msse4.1 -mavx2 -mfma -mavx")
    ep_join_flags(_opus_cxx_flags "${_opus_cxx_base}" "-msse -msse2 -msse4.1 -mavx2 -mfma -mavx")
    list(APPEND _opus_cmake_args "-DCMAKE_C_FLAGS=${_opus_c_flags}"
         "-DCMAKE_CXX_FLAGS=${_opus_cxx_flags}")
    unset(_opus_c_base)
    unset(_opus_cxx_base)
    unset(_opus_c_flags)
    unset(_opus_cxx_flags)
endif ()

# Install lock.
ep_lock_command(_opus_lock_cmd "${EXTERNAL_INSTALL_PREFIX}/.superbuild.lock" opus_ep)
ep_mark_ready_command(_opus_ready_cmd opus ${_opus_pinned_version})

ExternalProject_Add(
    opus_ep
    GIT_REPOSITORY "https://github.com/xiph/opus.git"
    GIT_TAG "${OPUS_GIT_TAG}"
    GIT_SHALLOW ON
    UPDATE_DISCONNECTED ON
    UPDATE_COMMAND ""
    SOURCE_DIR "${EP_SOURCES_DIR}/opus"
    PATCH_COMMAND ${CMAKE_COMMAND} "-DOPUS_CMAKELISTS=<SOURCE_DIR>/CMakeLists.txt" -P
                  "${DEPS_BUILD_DIR}/patches/opus/patch_msvc_runtime.cmake"
    CMAKE_ARGS ${_opus_cmake_args}
    INSTALL_COMMAND ${_opus_lock_cmd} ${CMAKE_COMMAND} --install <BINARY_DIR> ${_opus_ready_cmd}
    BUILD_BYPRODUCTS "${_opus_lib}"
    LOG_DOWNLOAD ON
    LOG_BUILD ON)

ep_verify_git_commit_step(opus_ep "${EP_SOURCES_DIR}/opus" OPUS_GIT_COMMIT opus)

ep_imported_library_from_ep(Opus::opus opus_ep "${_opus_lib}" "${_opus_inc}")
ep_prestamp_git(opus_ep "${EP_SOURCES_DIR}/opus" "${OPUS_GIT_TAG}")
ep_track_cmake_file(opus_ep "${CMAKE_CURRENT_LIST_FILE}")

unset(_opus_lib)
unset(_opus_inc)
unset(_opus_lock_cmd)
unset(_opus_ready_cmd)
unset(_opus_prefix_ready)
unset(_opus_pinned_version)
