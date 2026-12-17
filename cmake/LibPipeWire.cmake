# deps-build/cmake/LibPipeWire.cmake
#
# Provides: PkgConfig::PIPEWIRE (IMPORTED by pkg-config, Linux only) Options:  PIPEWIRE_SOURCE =
# OFF|SYSTEM (default)|AUTO
#
# PipeWire is a system daemon — system package only.

ep_lib_source_resolve(PIPEWIRE _pw_src DEFAULT SYSTEM)

if (_pw_src STREQUAL "OFF")
    return()
endif ()

if (NOT _EP_PLATFORM_LINUX)
    return()
endif ()

find_package(PkgConfig QUIET)
if (NOT PkgConfig_FOUND)
    return()
endif ()

pkg_check_modules(PIPEWIRE IMPORTED_TARGET libpipewire-0.3)
if (PIPEWIRE_FOUND)
    message(STATUS "[PipeWire] Found (${PIPEWIRE_VERSION})")
else ()
    message(STATUS "[PipeWire] Not found — PipeWireAudioOutputPlugin will be stub-only")
endif ()

unset(_pw_src)
