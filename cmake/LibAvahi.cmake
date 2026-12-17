# deps-build/cmake/LibAvahi.cmake
#
# Provides: PkgConfig::AVAHI_CLIENT (IMPORTED by pkg-config, Linux only) Options:  AVAHI_SOURCE =
# OFF|SYSTEM (default)|AUTO
#
# Avahi is a system daemon — building it via ExternalProject is impractical. Only SYSTEM and OFF are
# supported. On macOS dns_sd is built-in; on Windows the Bonjour SDK is used separately.

ep_lib_source_resolve(AVAHI _avahi_src DEFAULT SYSTEM)

if (_avahi_src STREQUAL "OFF")
    return()
endif ()

if (NOT _EP_PLATFORM_LINUX)
    return()
endif ()

find_package(PkgConfig QUIET)
if (NOT PkgConfig_FOUND)
    message(WARNING "[Avahi] pkg-config not available — Avahi detection skipped")
    return()
endif ()

pkg_check_modules(AVAHI_CLIENT IMPORTED_TARGET avahi-client)
if (NOT AVAHI_CLIENT_FOUND)
    message(
        WARNING
            "[Avahi] avahi-client not found — P2P sync on Linux requires: apt install libavahi-client-dev"
    )
endif ()

unset(_avahi_src)
