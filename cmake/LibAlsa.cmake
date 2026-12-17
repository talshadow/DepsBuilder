# deps-build/cmake/LibAlsa.cmake
#
# Provides: PkgConfig::ALSA (IMPORTED by pkg-config, Linux only) Options:  ALSA_SOURCE = OFF|SYSTEM
# (default)|AUTO

ep_lib_source_resolve(ALSA _alsa_src DEFAULT SYSTEM)

if (_alsa_src STREQUAL "OFF")
    return()
endif ()

if (NOT _EP_PLATFORM_LINUX)
    return()
endif ()

find_package(PkgConfig QUIET)
if (NOT PkgConfig_FOUND)
    return()
endif ()

pkg_check_modules(ALSA IMPORTED_TARGET alsa)
if (ALSA_FOUND)
    message(STATUS "[ALSA] Found (${ALSA_VERSION})")
else ()
    message(STATUS "[ALSA] Not found — AlsaHwOutputPlugin will be stub-only")
endif ()

unset(_alsa_src)
