cmake_minimum_required(VERSION 3.16)
project(
    r8brain
    VERSION 7.1
    LANGUAGES C CXX)

# r8brain v7.x is header-only for the default Ooura FFT. Enable PFFFT_DOUBLE: double-precision SIMD
# FFT (SSE2/AVX/NEON) — equal quality to Ooura but faster. Requires compiling pffft_double.c as the
# only TU.
add_library(r8brain STATIC fft/pffft_double.c)
target_compile_definitions(r8brain PUBLIC R8B_PFFFT_DOUBLE=1)
target_compile_features(r8brain PUBLIC cxx_std_11)
target_include_directories(r8brain PUBLIC $<BUILD_INTERFACE:${CMAKE_CURRENT_SOURCE_DIR}>
                                          $<INSTALL_INTERFACE:include/r8brain>)

install(TARGETS r8brain ARCHIVE DESTINATION lib)
install(
    DIRECTORY ${CMAKE_CURRENT_SOURCE_DIR}/
    DESTINATION include/r8brain
    FILES_MATCHING
    PATTERN ".git" EXCLUDE
    PATTERN "bench" EXCLUDE
    PATTERN "DLL" EXCLUDE
    PATTERN "other" EXCLUDE
    PATTERN "*.h"
    PATTERN "*.inc")
