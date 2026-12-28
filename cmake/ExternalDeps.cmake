# deps-build/cmake/ExternalDeps.cmake
#
# Aggregator of external dependencies. Included from CMakeLists.txt or through the
# DependencyManager.cmake shim.
#
# Controlled by the cache variables <LIB>_SOURCE = OFF|SYSTEM|AUTO|BUILD

cmake_minimum_required(VERSION 3.28)

include("${CMAKE_CURRENT_LIST_DIR}/Versions.cmake")

message(STATUS "[Versions] Checked: ${_VERSIONS_CHECKED_DATE}")
message(
    STATUS "[Versions] Boost=${BOOST_VERSION} spdlog=${SPDLOG_VERSION} FFmpeg=${FFMPEG_VERSION}")
message(STATUS "[Versions] OpenSSL=${OPENSSL_VERSION} ICU=${ICU_VERSION} Qt=${QT_VERSION}")

include("${CMAKE_CURRENT_LIST_DIR}/Common.cmake")

# Lib*.cmake files — included in dependency order. Dependencies: FFmpeg→{OpenSSL,LAME,Opus},
# TagLib→zlib, Vorbis→Ogg, Chromaprint→(kissfft bundled), ICU→(native build for cross),
# Qt→{OpenSSL,ICU,zlib} (conditional), Qt-addons→qtbase
include("${CMAKE_CURRENT_LIST_DIR}/LibBoost.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/LibSpdlog.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/LibFmt.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/LibSQLite.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/LibOpenSSL.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/LibZlib.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/LibTagLib.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/LibOgg.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/LibVorbis.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/LibOpus.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/LibLame.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/LibProtobuf.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/LibFFmpeg.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/LibMiniaudio.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/LibR8brain.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/LibChromaprint.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/LibEbur128.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/LibTracy.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/LibICU.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/LibAvahi.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/LibPipeWire.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/LibJack.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/LibGStreamer.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/LibAlsa.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/LibAsioSdk.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/LibGTest.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/LibGoogleBenchmark.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/ToolClangBuildAnalyzer.cmake")

if (EP_BUILD_GUI)
    include("${CMAKE_CURRENT_LIST_DIR}/LibQt.cmake")
endif ()

# The include order above must be a topological order of the dependency graph (the Merkle hash of a
# node relies on it). Node ids in the order of the include() lines; qtbase stands for LibQt.cmake.
set(_ed_include_order
    boost
    spdlog
    fmt
    sqlite
    openssl
    zlib
    taglib
    ogg
    vorbis
    opus
    lame
    protobuf
    ffmpeg
    miniaudio
    r8brain
    chromaprint
    ebur128
    tracy
    icu_native
    icu
    asio_sdk
    gtest
    benchmark
    clang_build_analyzer)
if (EP_BUILD_GUI)
    list(
        APPEND
        _ed_include_order
        qtbase
        qtshadertools
        qtsvg
        qtdeclarative
        qttools)
endif ()
ep_graph_check_include_order("${_ed_include_order}")
set_property(GLOBAL PROPERTY EP_INCLUDE_ORDER "${_ed_include_order}")
unset(_ed_include_order)

message(STATUS "[ExternalDeps] Configuration complete.")
message(STATUS "[ExternalDeps]   EXTERNAL_INSTALL_PREFIX = ${EXTERNAL_INSTALL_PREFIX}")
message(STATUS "[ExternalDeps]   EP_SOURCES_DIR          = ${EP_SOURCES_DIR}")
message(
    STATUS "[ExternalDeps]   EP_LTO                  = ${EP_LTO} (EP_ENABLE_LTO=${EP_ENABLE_LTO})")
message(STATUS "[ExternalDeps]   EP_TSAN                 = ${EP_TSAN}")
message(STATUS "[ExternalDeps]   EP_ASAN                 = ${EP_ASAN}")
message(STATUS "[ExternalDeps]   CMAKE_BUILD_TYPE (inner)= ${CMAKE_BUILD_TYPE}")

ep_compute_msvc_debug_info_args(_ed_dbg_args "${_EP_ABI_FAMILY}" "${EP_BUILD_TYPE}"
                                "${EP_USE_CCACHE}" "${CCACHE_PROGRAM}")
if (NOT _ed_dbg_args)
    set(_ed_dbg_args
        "(none — not the MSVC ABI, or ccache is absent, or the build type is not Debug/RelWithDebInfo)"
    )
endif ()
message(STATUS "[ExternalDeps]   EP debug-info args      = ${_ed_dbg_args}")
unset(_ed_dbg_args)

# With EP_PLATFORM: the source modes of this configure must match the platform declaration.
ep_check_platform_sources()

# Phase 2 of the prebuilt verification: every stamp of EP_PREBUILT_PREFIX matches its graph node.
ep_check_prebuilt_stamps(PREFIX "${EP_PREBUILT_PREFIX}")

# Paired release of the configure lock acquired in Common.cmake.
file(LOCK "${EXTERNAL_INSTALL_PREFIX}/.superbuild.lock" RELEASE)
