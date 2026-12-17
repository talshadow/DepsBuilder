# CMakeLists.txt — CMake build for FFmpeg (patch overlay) Replaces autotools ./configure + make with
# pure CMake. Builds only the libraries needed by the application: libavcodec, libavformat,
# libavutil, libswresample
#
# Usage: copy this file into the FFmpeg source root, then: cmake -B build
# -DCMAKE_INSTALL_PREFIX=<prefix> cmake --build build --target install

cmake_minimum_required(VERSION 3.20)
project(ffmpeg C)

include(GNUInstallDirs)

# Build shared by default, allow override
option(BUILD_SHARED_LIBS "Build shared libraries" ON)

# ===========================================================================
# Collect sources per library
# ===========================================================================

# --- libavutil ---
file(GLOB AVUTIL_SOURCES libavutil/*.c)
# Exclude standalone programs, tests, and ALL platform-specific hwcontext files (we re-add the
# correct ones below)
list(FILTER AVUTIL_SOURCES EXCLUDE REGEX "libavutil/(eval|tests|log2_tab)_.*\\.c$")
list(
    FILTER
    AVUTIL_SOURCES
    EXCLUDE
    REGEX
    "libavutil/hwcontext_(cuda|d3d|dxva|drm|mediacodec|opencl|qsv|vaapi|vdpau|videotoolbox|vulkan).*\\.c$"
)

# Re-add only the hwcontext files relevant to this platform
if (WIN32)
    file(GLOB AVUTIL_PLATFORM libavutil/hwcontext_d3d*.c libavutil/hwcontext_dxva*.c)
elseif (APPLE)
    file(GLOB AVUTIL_PLATFORM libavutil/hwcontext_videotoolbox.c)
else ()
    file(GLOB AVUTIL_PLATFORM libavutil/hwcontext_vaapi.c libavutil/hwcontext_vdpau.c
         libavutil/hwcontext_drm.c)
endif ()
if (AVUTIL_PLATFORM)
    list(APPEND AVUTIL_SOURCES ${AVUTIL_PLATFORM})
endif ()

# --- libswresample ---
file(GLOB SWRESAMPLE_SOURCES libswresample/*.c)

# --- libavcodec ---
file(GLOB AVCODEC_SOURCES libavcodec/*.c)
# Architecture-specific codec sources (only include for matching arch)
if (CMAKE_SYSTEM_PROCESSOR MATCHES "^(x86_64|amd64|AMD64|i[3-6]86|x86)")
    file(GLOB AVCODEC_ARCH_SOURCES libavcodec/x86/*.c)
elseif (CMAKE_SYSTEM_PROCESSOR MATCHES "^(aarch64|arm64|ARM64)")
    file(GLOB AVCODEC_ARCH_SOURCES libavcodec/aarch64/*.c)
elseif (CMAKE_SYSTEM_PROCESSOR MATCHES "^(arm|ARM)")
    file(GLOB AVCODEC_ARCH_SOURCES libavcodec/arm/*.c)
endif ()
if (AVCODEC_ARCH_SOURCES)
    list(APPEND AVCODEC_SOURCES ${AVCODEC_ARCH_SOURCES})
endif ()
# Exclude hardware-specific encoders/decoders not needed
list(FILTER AVCODEC_SOURCES EXCLUDE REGEX
     "(crystalhd|cuvid|nvenc|qsv|vaapi|vdpau|videotoolbox|mediacodec|amf|mf).*\\.c$")

# --- libavformat ---
file(GLOB AVFORMAT_SOURCES libavformat/*.c)

# ===========================================================================
# Generate config.h and version headers
# ===========================================================================

# Detect architecture from CMAKE_SYSTEM_PROCESSOR FFmpeg uses #if ARCH_X86 (boolean, not #ifdef), so
# ALL architectures must be defined as 0 or 1
string(TOLOWER "${CMAKE_SYSTEM_PROCESSOR}" _arch_lower)
set(ARCH_AARCH64 0)
set(ARCH_ALPHA 0)
set(ARCH_ARM 0)
set(ARCH_IA64 0)
set(ARCH_LOONGARCH 0)
set(ARCH_LOONGARCH32 0)
set(ARCH_LOONGARCH64 0)
set(ARCH_M68K 0)
set(ARCH_MIPS 0)
set(ARCH_MIPS64 0)
set(ARCH_PARISC 0)
set(ARCH_PPC 0)
set(ARCH_PPC64 0)
set(ARCH_RISCV 0)
set(ARCH_S390 0)
set(ARCH_SH4 0)
set(ARCH_SPARC 0)
set(ARCH_SPARC64 0)
set(ARCH_X86 0)
set(ARCH_X86_32 0)
set(ARCH_X86_64 0)

if (_arch_lower MATCHES "^(x86_64|amd64)")
    set(ARCH_X86 1)
    set(ARCH_X86_64 1)
elseif (_arch_lower MATCHES "^(i[3-6]86|x86)")
    set(ARCH_X86 1)
    set(ARCH_X86_32 1)
elseif (_arch_lower MATCHES "^(aarch64|arm64)")
    set(ARCH_AARCH64 1)
elseif (_arch_lower MATCHES "^arm")
    set(ARCH_ARM 1)
elseif (_arch_lower MATCHES "^mips64")
    set(ARCH_MIPS 1)
    set(ARCH_MIPS64 1)
elseif (_arch_lower MATCHES "^mips")
    set(ARCH_MIPS 1)
elseif (_arch_lower MATCHES "^ppc64|^powerpc64")
    set(ARCH_PPC 1)
    set(ARCH_PPC64 1)
elseif (_arch_lower MATCHES "^ppc|^powerpc")
    set(ARCH_PPC 1)
elseif (_arch_lower MATCHES "^riscv")
    set(ARCH_RISCV 1)
elseif (_arch_lower MATCHES "^loongarch64")
    set(ARCH_LOONGARCH 1)
    set(ARCH_LOONGARCH64 1)
elseif (_arch_lower MATCHES "^loongarch")
    set(ARCH_LOONGARCH 1)
    set(ARCH_LOONGARCH32 1)
elseif (_arch_lower MATCHES "^s390")
    set(ARCH_S390 1)
endif ()

# Architecture-derived feature flags (from FFmpeg configure ARCH_FEATURES) fast_64bit: aarch64,
# alpha, ia64, mips64, parisc64, ppc64, riscv64, sparc64, x86_64 fast_unaligned: aarch64, ppc, x86
# fast_clz: aarch64, alpha, mips, ppc, x86
set(HAVE_FAST_64BIT 0)
set(HAVE_FAST_UNALIGNED 0)
set(HAVE_FAST_CLZ 0)
set(HAVE_THREADS 1)
if (ARCH_X86_64
    OR ARCH_AARCH64
    OR ARCH_ALPHA
    OR ARCH_IA64
    OR ARCH_MIPS64
    OR ARCH_PPC64
    OR ARCH_RISCV
    OR ARCH_SPARC64)
    set(HAVE_FAST_64BIT 1)
endif ()
if (ARCH_AARCH64
    OR ARCH_PPC
    OR ARCH_X86)
    set(HAVE_FAST_UNALIGNED 1)
endif ()
if (ARCH_AARCH64
    OR ARCH_ALPHA
    OR ARCH_MIPS
    OR ARCH_PPC
    OR ARCH_X86)
    set(HAVE_FAST_CLZ 1)
endif ()

message(STATUS "FFmpeg CMake patch: detected arch=${CMAKE_SYSTEM_PROCESSOR} "
               "X86=${ARCH_X86} X86_64=${ARCH_X86_64} AARCH64=${ARCH_AARCH64} ARM=${ARCH_ARM} "
               "FAST_64BIT=${HAVE_FAST_64BIT}")

# Write minimal config.h
file(
    WRITE "${CMAKE_CURRENT_BINARY_DIR}/config.h"
    "\
#ifndef FFMPEG_CONFIG_H
#define FFMPEG_CONFIG_H

#define FFMPEG_CONFIGURATION \"\"
#define FFMPEG_LICENSE \"GPL v2+\"

/* Architecture (all must be defined as 0 or 1) */
#define ARCH_AARCH64 ${ARCH_AARCH64}
#define ARCH_ALPHA ${ARCH_ALPHA}
#define ARCH_ARM ${ARCH_ARM}
#define ARCH_IA64 ${ARCH_IA64}
#define ARCH_LOONGARCH ${ARCH_LOONGARCH}
#define ARCH_LOONGARCH32 ${ARCH_LOONGARCH32}
#define ARCH_LOONGARCH64 ${ARCH_LOONGARCH64}
#define ARCH_M68K ${ARCH_M68K}
#define ARCH_MIPS ${ARCH_MIPS}
#define ARCH_MIPS64 ${ARCH_MIPS64}
#define ARCH_PARISC ${ARCH_PARISC}
#define ARCH_PPC ${ARCH_PPC}
#define ARCH_PPC64 ${ARCH_PPC64}
#define ARCH_RISCV ${ARCH_RISCV}
#define ARCH_S390 ${ARCH_S390}
#define ARCH_SH4 ${ARCH_SH4}
#define ARCH_SPARC ${ARCH_SPARC}
#define ARCH_SPARC64 ${ARCH_SPARC64}
#define ARCH_X86 ${ARCH_X86}
#define ARCH_X86_32 ${ARCH_X86_32}
#define ARCH_X86_64 ${ARCH_X86_64}

/* Architecture-derived features */
#define HAVE_FAST_64BIT ${HAVE_FAST_64BIT}
#define HAVE_FAST_UNALIGNED ${HAVE_FAST_UNALIGNED}
#define HAVE_FAST_CLZ ${HAVE_FAST_CLZ}
#define HAVE_THREADS ${HAVE_THREADS}

/* Features */
#define CONFIG_AVCODEC 1
#define CONFIG_AVFORMAT 1
#define CONFIG_AVUTIL 1
#define CONFIG_SWRESAMPLE 1
#define CONFIG_SWSCALE 0
#define CONFIG_AVFILTER 0
#define CONFIG_AVDEVICE 0
#define CONFIG_POSTPROC 0

/* Codec features */
#define CONFIG_GPL 1
#define CONFIG_NONFREE 0
#define CONFIG_SMALL 0
#define CONFIG_RUNTIME_CPUDETECT 1

/* Threading */
#if defined(_WIN32)
#define HAVE_PTHREADS 0
#define HAVE_W32THREADS 1
#define CONFIG_PTHREADS 0
#else
#define HAVE_PTHREADS 1
#define HAVE_W32THREADS 0
#define CONFIG_PTHREADS 1
#endif

/* I/O */
#if defined(_WIN32)
#define HAVE_UNISTD_H 0
#define HAVE_IO_H 1
#else
#define HAVE_UNISTD_H 1
#define HAVE_IO_H 0
#endif

/* Math */
#define HAVE_LRINT 1
#define HAVE_LRINTF 1
#define HAVE_ROUND 1
#define HAVE_ROUNDF 1
#define HAVE_CBRT 1
#define HAVE_CBRTF 1
#define HAVE_COPYSIGN 1
#define HAVE_ERF 1
#define HAVE_HYPOT 1
#define HAVE_RINT 1
#define HAVE_TRUNC 1
#define HAVE_TRUNCF 1
#define HAVE_ISNAN 1
#define HAVE_ISINF 1
#define HAVE_ISFINITE 1

/* Inline asm */
#define HAVE_INLINE_ASM 0
#define HAVE_X86ASM 0
#define HAVE_MMX 0
#define HAVE_SSE 0
#define HAVE_SSE2 0
#define HAVE_SSE3 0
#define HAVE_SSSE3 0
#define HAVE_SSE4 0
#define HAVE_AVX 0
#define HAVE_AVX2 0
#define HAVE_NEON 0

/* Memory */
#if defined(_WIN32)
#define HAVE_ALIGNED_MALLOC 1
#define HAVE_POSIX_MEMALIGN 0
#define HAVE_MMAP 0
#else
#define HAVE_ALIGNED_MALLOC 0
#define HAVE_POSIX_MEMALIGN 1
#define HAVE_MMAP 1
#endif
#if defined(__APPLE__)
#define HAVE_MEMALIGN 0
#else
#define HAVE_MEMALIGN 0
#endif

/* Atomics */
#if defined(_WIN32)
#define HAVE_ATOMICS_GCC 0
#define HAVE_ATOMICS_WIN32 1
#else
#define HAVE_ATOMICS_GCC 1
#define HAVE_ATOMICS_WIN32 0
#endif
#define HAVE_ATOMIC_COMPARE_EXCHANGE 1
#define HAVE_SYNC_VAL_COMPARE_AND_SWAP 1

/* Disable all external libraries by default — link separately if needed */
#define CONFIG_LIBOPUS 0
#define CONFIG_LIBVORBIS 0
#define CONFIG_ZLIB 0
#define CONFIG_BZLIB 0
#define CONFIG_LZMA 0
#define CONFIG_ICONV 0

/* Protocol */
#define CONFIG_FILE_PROTOCOL 1
#define CONFIG_PIPE_PROTOCOL 1

#endif /* FFMPEG_CONFIG_H */
")

# Write config_components.h (enable all built-in codecs and formats)
file(
    WRITE "${CMAKE_CURRENT_BINARY_DIR}/config_components.h"
    [=[
#ifndef FFMPEG_CONFIG_COMPONENTS_H
#define FFMPEG_CONFIG_COMPONENTS_H
/* Enable all compiled-in components. Individual codec/muxer/demuxer
   enablement is handled by the source files' own #if guards. */
#endif
]=])

# Write libavutil/avconfig.h (required by macros.h → intreadwrite.h)
include(TestBigEndian)
test_big_endian(AV_HAVE_BIGENDIAN_BOOL)
if (AV_HAVE_BIGENDIAN_BOOL)
    set(AV_HAVE_BIGENDIAN 1)
else ()
    set(AV_HAVE_BIGENDIAN 0)
endif ()
file(
    WRITE "${CMAKE_CURRENT_BINARY_DIR}/libavutil/avconfig.h"
    "\
/* Generated by CMake */
#ifndef AVUTIL_AVCONFIG_H
#define AVUTIL_AVCONFIG_H
#define AV_HAVE_BIGENDIAN ${AV_HAVE_BIGENDIAN}
#define AV_HAVE_FAST_UNALIGNED 1
#endif /* AVUTIL_AVCONFIG_H */
")

# Write libavutil/ffversion.h
file(
    WRITE "${CMAKE_CURRENT_BINARY_DIR}/libavutil/ffversion.h"
    [=[
#ifndef AVUTIL_FFVERSION_H
#define AVUTIL_FFVERSION_H
#define FFMPEG_VERSION "7.0.2-cmake"
#endif
]=])

# Common include directories
set(FFMPEG_INCLUDE_DIRS ${CMAKE_CURRENT_SOURCE_DIR} ${CMAKE_CURRENT_BINARY_DIR})

# Common compile definitions
set(FFMPEG_COMPILE_DEFS HAVE_AV_CONFIG_H _GNU_SOURCE)
if (BUILD_SHARED_LIBS)
    list(APPEND FFMPEG_COMPILE_DEFS BUILDING_avutil BUILDING_avcodec BUILDING_avformat
         BUILDING_swresample)
endif ()

# ===========================================================================
# Library targets
# ===========================================================================

# --- avutil ---
add_library(avutil ${AVUTIL_SOURCES})
target_include_directories(avutil PUBLIC ${FFMPEG_INCLUDE_DIRS})
target_compile_definitions(avutil PRIVATE ${FFMPEG_COMPILE_DEFS} BUILDING_avutil)
if (UNIX)
    target_link_libraries(avutil PRIVATE m pthread)
endif ()
set_target_properties(
    avutil
    PROPERTIES OUTPUT_NAME avutil
               VERSION 59.8.100
               SOVERSION 59
               C_STANDARD 11)

# --- swresample ---
add_library(swresample ${SWRESAMPLE_SOURCES})
target_include_directories(swresample PUBLIC ${FFMPEG_INCLUDE_DIRS})
target_compile_definitions(swresample PRIVATE ${FFMPEG_COMPILE_DEFS} BUILDING_swresample)
target_link_libraries(swresample PRIVATE avutil)
if (UNIX)
    target_link_libraries(swresample PRIVATE m)
endif ()
set_target_properties(
    swresample
    PROPERTIES OUTPUT_NAME swresample
               VERSION 5.1.100
               SOVERSION 5
               C_STANDARD 11)

# --- avcodec ---
add_library(avcodec ${AVCODEC_SOURCES})
target_include_directories(avcodec PUBLIC ${FFMPEG_INCLUDE_DIRS})
target_compile_definitions(avcodec PRIVATE ${FFMPEG_COMPILE_DEFS} BUILDING_avcodec)
target_link_libraries(avcodec PRIVATE avutil swresample)
if (UNIX)
    target_link_libraries(avcodec PRIVATE m pthread)
endif ()
set_target_properties(
    avcodec
    PROPERTIES OUTPUT_NAME avcodec
               VERSION 61.3.100
               SOVERSION 61
               C_STANDARD 11)

# --- avformat ---
add_library(avformat ${AVFORMAT_SOURCES})
target_include_directories(avformat PUBLIC ${FFMPEG_INCLUDE_DIRS})
target_compile_definitions(avformat PRIVATE ${FFMPEG_COMPILE_DEFS} BUILDING_avformat)
target_link_libraries(avformat PRIVATE avcodec avutil)
if (UNIX)
    target_link_libraries(avformat PRIVATE m pthread)
endif ()
set_target_properties(
    avformat
    PROPERTIES OUTPUT_NAME avformat
               VERSION 61.1.100
               SOVERSION 61
               C_STANDARD 11)

# ===========================================================================
# Install
# ===========================================================================

install(
    TARGETS avutil swresample avcodec avformat
    LIBRARY DESTINATION ${CMAKE_INSTALL_LIBDIR}
    ARCHIVE DESTINATION ${CMAKE_INSTALL_LIBDIR}
    RUNTIME DESTINATION ${CMAKE_INSTALL_BINDIR})

# Install headers
foreach (_lib avutil avcodec avformat swresample)
    file(GLOB _headers "lib${_lib}/*.h")
    install(FILES ${_headers} DESTINATION ${CMAKE_INSTALL_INCLUDEDIR}/lib${_lib})
endforeach ()

# Install generated headers
install(FILES "${CMAKE_CURRENT_BINARY_DIR}/config.h" DESTINATION ${CMAKE_INSTALL_INCLUDEDIR})
install(FILES "${CMAKE_CURRENT_BINARY_DIR}/libavutil/ffversion.h"
              "${CMAKE_CURRENT_BINARY_DIR}/libavutil/avconfig.h"
        DESTINATION ${CMAKE_INSTALL_INCLUDEDIR}/libavutil)
