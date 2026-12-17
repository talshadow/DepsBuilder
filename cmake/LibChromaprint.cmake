# deps-build/cmake/LibChromaprint.cmake
#
# Provides: Chromaprint::chromaprint (SHARED IMPORTED) Options:  CHROMAPRINT_SOURCE =
# OFF|SYSTEM|AUTO|BUILD (default) Note:     Uses bundled kissfft (not FFmpeg fft) to avoid
# compile-time dep on FFmpeg headers — FFmpeg may not yet be built when chromaprint_ep is scheduled
# in parallel EP builds.

ep_lib_source_resolve(CHROMAPRINT _chroma_src DEFAULT BUILD)
set(_chroma_pinned_version "${CHROMAPRINT_VERSION}")

if (_chroma_src STREQUAL "OFF")
    return()
endif ()

set(_chroma_lib "${EXTERNAL_INSTALL_PREFIX}/lib/${_EP_LIB_PREFIX}chromaprint${_EP_LIB_SUFFIX}")
set(_chroma_inc "${EXTERNAL_INSTALL_PREFIX}/include")

if (_chroma_src STREQUAL "SYSTEM")
    # cmake has no built-in FindChromaprint; use pkg-config directly
    find_package(PkgConfig REQUIRED)
    pkg_check_modules(CHROMAPRINT_PC REQUIRED IMPORTED_TARGET libchromaprint)
    add_library(Chromaprint::chromaprint ALIAS PkgConfig::CHROMAPRINT_PC)
    message(STATUS "[Chromaprint] SYSTEM: pkg-config (${CHROMAPRINT_PC_VERSION})")
    return()
endif ()

ep_prefix_ready(chromaprint ${_chroma_pinned_version} _chroma_prefix_ready)

if (_chroma_src STREQUAL "AUTO" AND _chroma_prefix_ready)
    find_package(Chromaprint QUIET HINTS ${_EP_HINT_DIRS} NO_DEFAULT_PATH)
    if (Chromaprint_FOUND)
        message(STATUS "[Chromaprint] AUTO: found in EP prefix")
        return()
    endif ()
    if (EXISTS "${_chroma_lib}")
        ep_imported_library(Chromaprint::chromaprint "${_chroma_lib}" "${_chroma_inc}")
        message(STATUS "[Chromaprint] AUTO: found .so artifact")
        return()
    endif ()
endif ()

if (_chroma_src STREQUAL "BUILD" AND _chroma_prefix_ready)
    if (EXISTS "${_chroma_lib}")
        ep_imported_library(Chromaprint::chromaprint "${_chroma_lib}" "${_chroma_inc}")
        message(STATUS "[Chromaprint] BUILD: artifact exists in prefix")
        return()
    endif ()
endif ()

message(STATUS "[Chromaprint] Building from source (${CHROMAPRINT_VERSION})")

ep_thirdparty_cmake_args(
    _chroma_cmake_args
    -DBUILD_SHARED_LIBS=ON
    -DBUILD_TOOLS=OFF
    -DBUILD_TESTS=OFF
    -DFFT_LIB=kissfft
    # Bypass FindKissFFT find_path which fails with MinGW sysroot + NO_DEFAULT_PATH
    "-DKISSFFT_SOURCE_DIR=${EP_SOURCES_DIR}/chromaprint/src/3rdparty/kissfft"
    # Chromaprint 1.5.x uses cmake_minimum_required < 3.5 which CMake 3.28 removed
    -DCMAKE_POLICY_VERSION_MINIMUM=3.5
    # chromaprint's cmake_minimum_required(3.3) < 3.15 means CMP0091 defaults to OLD for its own
    # project() scope, so it silently IGNORES the CMAKE_MSVC_RUNTIME_LIBRARY=MultiThreadedDLL forced
    # by our toolchain file (WindowsClangCl.cmake/ WindowsMSVC.cmake) and falls back to CMake's
    # legacy hardcoded /MDd on MSVC-ABI Debug third-party (-DCMAKE_BUILD_TYPE=Debug /
    # -DEP_BUILD_TYPE=Debug; ASan/TSan trees are NOT exempt from Debug third-party build type).
    # Result: chromaprint.dll links ucrtbased.dll/ MSVCP140D.dll while everything else in the
    # process uses the release CRT (/MD) — mixed-CRT heap, reproduced as
    # "AddressSanitizer: attempting free on address which was not
    # malloc()-ed" in audio_pipeline_tests.exe (the only test binary whose linker keeps a live
    # reference to Chromaprint::chromaprint, confirmed via dumpbin /dependents — domain_tests.exe/
    # application_tests.exe/the application executable never load chromaprint.dll at all). Forcing
    # CMP0091= NEW here (independent of CMAKE_POLICY_VERSION_MINIMUM, which only reaches 3.5) makes
    # chromaprint honor our toolchain's CMAKE_MSVC_RUNTIME_LIBRARY like every other CMake-based
    # third-party dep.
    -DCMAKE_POLICY_DEFAULT_CMP0091=NEW)

# EP-FFmpeg is passed by exact paths: FindFFmpeg's own search would depend on the build order, could
# pick up a system FFmpeg and does not see bin/ (MSVC ABI). libchromaprint itself does not link
# swresample; only the Chromaprint tools/tests use it.
set(_chroma_deps "")
if (NOT FFMPEG_SOURCE STREQUAL "SYSTEM" AND NOT FFMPEG_SOURCE STREQUAL "OFF")
    list(APPEND _chroma_cmake_args -DAUDIO_PROCESSOR_LIB=swresample)
    foreach (_chroma_ff_comp avformat avcodec avutil swresample)
        get_target_property(_chroma_ff_lib FFmpeg::${_chroma_ff_comp} IMPORTED_LOCATION)
        string(TOUPPER "LIB${_chroma_ff_comp}" _chroma_ff_var)
        list(APPEND _chroma_cmake_args "-DFFMPEG_${_chroma_ff_var}_LIBRARIES=${_chroma_ff_lib}"
             "-DFFMPEG_${_chroma_ff_var}_INCLUDE_DIRS=${_chroma_inc}")
    endforeach ()
    # ffmpeg_ep exists only when FFmpeg is not marker-ready.
    _ep_collect_deps(_chroma_deps FOR chromaprint ffmpeg_ep)
    unset(_chroma_ff_comp)
    unset(_chroma_ff_lib)
    unset(_chroma_ff_var)
endif ()

# Install lock: serializes the install step against configure/install of other trees that share the
# same EXTERNAL_INSTALL_PREFIX.
ep_lock_command(_chroma_lock_cmd "${EXTERNAL_INSTALL_PREFIX}/.superbuild.lock" chromaprint_ep)
ep_mark_ready_command(_chroma_ready_cmd chromaprint ${_chroma_pinned_version})

ExternalProject_Add(
    chromaprint_ep
    GIT_REPOSITORY "https://github.com/acoustid/chromaprint.git"
    GIT_TAG "${CHROMAPRINT_GIT_TAG}"
    GIT_SHALLOW ON
    UPDATE_DISCONNECTED ON
    UPDATE_COMMAND ""
    SOURCE_DIR "${EP_SOURCES_DIR}/chromaprint"
    CMAKE_ARGS ${_chroma_cmake_args}
    DEPENDS ${_chroma_deps}
    INSTALL_COMMAND ${_chroma_lock_cmd} ${CMAKE_COMMAND} --install <BINARY_DIR> ${_chroma_ready_cmd}
    BUILD_BYPRODUCTS "${_chroma_lib}"
    LOG_DOWNLOAD ON
    LOG_BUILD ON)

ep_verify_git_commit_step(chromaprint_ep "${EP_SOURCES_DIR}/chromaprint" CHROMAPRINT_GIT_COMMIT
                          chromaprint)

ep_imported_library_from_ep(Chromaprint::chromaprint chromaprint_ep "${_chroma_lib}"
                            "${_chroma_inc}")
ep_prestamp_git(chromaprint_ep "${EP_SOURCES_DIR}/chromaprint" "${CHROMAPRINT_GIT_TAG}")
ep_track_cmake_file(chromaprint_ep "${CMAKE_CURRENT_LIST_FILE}")

unset(_chroma_lib)
unset(_chroma_inc)
unset(_chroma_lock_cmd)
unset(_chroma_ready_cmd)
unset(_chroma_prefix_ready)
unset(_chroma_pinned_version)
unset(_chroma_deps)
