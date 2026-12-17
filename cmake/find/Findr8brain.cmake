# deps-build/cmake/find/Findr8brain.cmake
#
# Find r8brain-free-src (high-quality resampler by Aleksey Vaneev, MIT). r8brain v7.x ships no
# official CMake package; this module locates the PFFFT_DOUBLE static library built by
# deps-build/patches/r8brain/CMakeLists.txt.
#
# Imported target: r8brain::r8brain  (STATIC IMPORTED)
#
# Cache variables (internal use, mark_as_advanced): r8brain_LIBRARY     — path to libr8brain.a
# r8brain_INCLUDE_DIR — path to directory containing CDSPResampler.h
#
# Hint variable (set before calling find_package): r8brain_ROOT — prefix searched first (e.g.
# EXTERNAL_INSTALL_PREFIX). When set, system paths are skipped (NO_DEFAULT_PATH).

if (DEFINED r8brain_ROOT)
    find_library(
        r8brain_LIBRARY
        NAMES r8brain
        HINTS "${r8brain_ROOT}/lib"
        NO_DEFAULT_PATH)
    find_path(
        r8brain_INCLUDE_DIR
        NAMES CDSPResampler.h
        HINTS "${r8brain_ROOT}/include/r8brain"
        NO_DEFAULT_PATH)
else ()
    find_library(
        r8brain_LIBRARY
        NAMES r8brain
        PATH_SUFFIXES lib)
    find_path(
        r8brain_INCLUDE_DIR
        NAMES CDSPResampler.h
        PATH_SUFFIXES r8brain)
endif ()

include(FindPackageHandleStandardArgs)
find_package_handle_standard_args(r8brain REQUIRED_VARS r8brain_LIBRARY r8brain_INCLUDE_DIR)

if (r8brain_FOUND AND NOT TARGET r8brain::r8brain)
    add_library(r8brain::r8brain STATIC IMPORTED GLOBAL)
    set_target_properties(
        r8brain::r8brain
        PROPERTIES IMPORTED_LOCATION "${r8brain_LIBRARY}"
                   INTERFACE_INCLUDE_DIRECTORIES "${r8brain_INCLUDE_DIR}"
                   INTERFACE_SYSTEM_INCLUDE_DIRECTORIES "${r8brain_INCLUDE_DIR}"
                   INTERFACE_COMPILE_DEFINITIONS "R8B_PFFFT_DOUBLE=1")
endif ()

mark_as_advanced(r8brain_LIBRARY r8brain_INCLUDE_DIR)
