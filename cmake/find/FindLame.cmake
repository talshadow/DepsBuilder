# deps-build/cmake/find/FindLame.cmake
#
# Find LAME MP3 encoder library (libmp3lame).
#
# Imported target: mp3lame::mp3lame  (UNKNOWN IMPORTED — shared on Linux, static on Win/macOS)
#
# Cache variables (mark_as_advanced): Lame_LIBRARY      — path to libmp3lame Lame_INCLUDE_DIR  —
# directory containing lame/lame.h
#
# Hint variable (set before calling find_package): Lame_ROOT — prefix searched first (e.g.
# EXTERNAL_INSTALL_PREFIX). When set, system paths are skipped (NO_DEFAULT_PATH).

if (DEFINED Lame_ROOT)
    find_library(
        Lame_LIBRARY
        NAMES mp3lame
        HINTS "${Lame_ROOT}/lib"
        NO_DEFAULT_PATH)
    find_path(
        Lame_INCLUDE_DIR
        NAMES lame/lame.h
        HINTS "${Lame_ROOT}/include"
        NO_DEFAULT_PATH)
else ()
    find_library(
        Lame_LIBRARY
        NAMES mp3lame
        PATH_SUFFIXES lib)
    find_path(Lame_INCLUDE_DIR NAMES lame/lame.h)
endif ()

include(FindPackageHandleStandardArgs)
find_package_handle_standard_args(Lame REQUIRED_VARS Lame_LIBRARY Lame_INCLUDE_DIR)

if (Lame_FOUND AND NOT TARGET mp3lame::mp3lame)
    add_library(mp3lame::mp3lame UNKNOWN IMPORTED GLOBAL)
    set_target_properties(
        mp3lame::mp3lame
        PROPERTIES IMPORTED_LOCATION "${Lame_LIBRARY}"
                   INTERFACE_INCLUDE_DIRECTORIES "${Lame_INCLUDE_DIR}"
                   INTERFACE_SYSTEM_INCLUDE_DIRECTORIES "${Lame_INCLUDE_DIR}")
endif ()

mark_as_advanced(Lame_LIBRARY Lame_INCLUDE_DIR)
