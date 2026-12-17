# deps-build/cmake/LibJack.cmake
#
# Provides: PkgConfig::JACK (IMPORTED by pkg-config, Linux + macOS) Options:  JACK_SOURCE =
# OFF|SYSTEM (default)|AUTO

ep_lib_source_resolve(JACK _jack_src DEFAULT SYSTEM)

if (_jack_src STREQUAL "OFF")
    return()
endif ()

if (NOT _EP_PLATFORM_LINUX AND NOT _EP_PLATFORM_MACOS)
    return()
endif ()

find_package(PkgConfig QUIET)
if (NOT PkgConfig_FOUND)
    return()
endif ()

pkg_check_modules(JACK IMPORTED_TARGET jack)
if (JACK_FOUND)
    message(STATUS "[JACK] Found (${JACK_VERSION})")
else ()
    message(STATUS "[JACK] Not found — JackAudioOutputPlugin will be stub-only")
endif ()

unset(_jack_src)
