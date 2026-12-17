# deps-build/cmake/LibGStreamer.cmake
#
# Provides: PkgConfig::GSTREAMER PkgConfig::GSTREAMER_APP (Linux only) Options:  GSTREAMER_SOURCE =
# OFF|SYSTEM (default)|AUTO

ep_lib_source_resolve(GSTREAMER _gst_src DEFAULT SYSTEM)

if (_gst_src STREQUAL "OFF")
    return()
endif ()

if (NOT _EP_PLATFORM_LINUX)
    return()
endif ()

find_package(PkgConfig QUIET)
if (NOT PkgConfig_FOUND)
    return()
endif ()

pkg_check_modules(GSTREAMER IMPORTED_TARGET gstreamer-1.0)
pkg_check_modules(GSTREAMER_APP IMPORTED_TARGET gstreamer-app-1.0)
if (GSTREAMER_FOUND AND GSTREAMER_APP_FOUND)
    message(STATUS "[GStreamer] Found (${GSTREAMER_VERSION})")
else ()
    message(STATUS "[GStreamer] Not found — GStreamerAudioOutputPlugin will be stub-only")
endif ()

unset(_gst_src)
