# deps-build/toolchains/common.cmake
#
# Shared utilities for all toolchain files. Included via include() at the top of each toolchain.
#
# Usage: include("${CMAKE_CURRENT_LIST_DIR}/common.cmake")

cmake_minimum_required(VERSION 3.28)

# ---------------------------------------------------------------------------
# cross_toolchain_find_compiler
#
# Looks up the compiler by prefix. On failure it prints a clear message with installation
# instructions.
#
# Arguments: PREFIX   — toolchain prefix (e.g. aarch64-linux-gnu) INSTALL  — package to install
# (e.g. gcc-aarch64-linux-gnu)
# ---------------------------------------------------------------------------
macro (cross_toolchain_find_compiler PREFIX INSTALL)
    find_program(_CC "${PREFIX}-gcc" HINTS ENV PATH)
    find_program(_CXX "${PREFIX}-g++" HINTS ENV PATH)

    if (NOT _CC OR NOT _CXX)
        message(
            FATAL_ERROR
                "\n[Toolchain] Compiler '${PREFIX}-gcc' not found.\n" "Install the package with:\n"
                "  sudo apt install ${INSTALL}\n"
                "Or specify your own prefix via -D${_TOOLCHAIN_PREFIX_VAR}=<prefix>\n")
    endif ()

    set(CMAKE_C_COMPILER
        "${_CC}"
        CACHE FILEPATH "C compiler" FORCE)
    set(CMAKE_CXX_COMPILER
        "${_CXX}"
        CACHE FILEPATH "C++ compiler" FORCE)

    find_program(_AR "${PREFIX}-ar")
    find_program(_STRIP "${PREFIX}-strip")
    find_program(_RANLIB "${PREFIX}-ranlib")

    if (_AR)
        set(CMAKE_AR
            "${_AR}"
            CACHE FILEPATH "Archiver" FORCE)
    endif ()
    if (_STRIP)
        set(CMAKE_STRIP
            "${_STRIP}"
            CACHE FILEPATH "Strip" FORCE)
    endif ()
    if (_RANLIB)
        set(CMAKE_RANLIB
            "${_RANLIB}"
            CACHE FILEPATH "Ranlib" FORCE)
    endif ()

    unset(_CC)
    unset(_CXX)
    unset(_AR)
    unset(_STRIP)
    unset(_RANLIB)
endmacro ()

# ---------------------------------------------------------------------------
# cross_toolchain_setup_sysroot
#
# Configures the sysroot and library search modes. Call after setting CMAKE_SYSROOT.
# ---------------------------------------------------------------------------
macro (cross_toolchain_setup_sysroot)
    # Programs (cmake, python, etc.) are always taken from the host system
    set(CMAKE_FIND_ROOT_PATH_MODE_PROGRAM NEVER)
    # Libraries, headers and packages — only from the sysroot
    set(CMAKE_FIND_ROOT_PATH_MODE_LIBRARY ONLY)
    set(CMAKE_FIND_ROOT_PATH_MODE_INCLUDE ONLY)
    set(CMAKE_FIND_ROOT_PATH_MODE_PACKAGE ONLY)
endmacro ()

# ---------------------------------------------------------------------------
# cross_toolchain_no_sysroot
#
# No-sysroot mode: native build or a build not tied to a specific target system image.
# ---------------------------------------------------------------------------
macro (cross_toolchain_no_sysroot)
    set(CMAKE_FIND_ROOT_PATH_MODE_PROGRAM BOTH)
    set(CMAKE_FIND_ROOT_PATH_MODE_LIBRARY BOTH)
    set(CMAKE_FIND_ROOT_PATH_MODE_INCLUDE BOTH)
    set(CMAKE_FIND_ROOT_PATH_MODE_PACKAGE BOTH)
endmacro ()

# ---------------------------------------------------------------------------
# cross_toolchain_find_versioned_native_gcc
#
# Looks up a versioned native GCC (gcc-N / g++-N) and the LTO utilities (gcc-ar/ranlib/nm). On
# failure it emits FATAL_ERROR with installation advice.
#
# Arguments: VERSION     — GCC version (e.g. "13") VERSION_VAR — cache variable name (hint in the
# message, e.g. UBUNTU2404_GCC_VERSION)
# ---------------------------------------------------------------------------
macro (cross_toolchain_find_versioned_native_gcc VERSION VERSION_VAR)
    find_program(CMAKE_C_COMPILER "gcc-${VERSION}")
    find_program(CMAKE_CXX_COMPILER "g++-${VERSION}")
    if (NOT CMAKE_C_COMPILER OR NOT CMAKE_CXX_COMPILER)
        message(
            FATAL_ERROR
                "\n[Toolchain] GCC ${VERSION} not found.\n"
                "Install: sudo apt install gcc-${VERSION} g++-${VERSION}\n"
                "Or specify another version: -D${VERSION_VAR}=<version>\n")
    endif ()
    set(CMAKE_C_COMPILER
        "${CMAKE_C_COMPILER}"
        CACHE FILEPATH "C compiler" FORCE)
    set(CMAKE_CXX_COMPILER
        "${CMAKE_CXX_COMPILER}"
        CACHE FILEPATH "C++ compiler" FORCE)
    find_program(_vng_ar "gcc-ar-${VERSION}")
    find_program(_vng_ranlib "gcc-ranlib-${VERSION}")
    find_program(_vng_nm "gcc-nm-${VERSION}")
    if (_vng_ar)
        set(CMAKE_AR
            "${_vng_ar}"
            CACHE FILEPATH "Archiver (LTO-aware)" FORCE)
    endif ()
    if (_vng_ranlib)
        set(CMAKE_RANLIB
            "${_vng_ranlib}"
            CACHE FILEPATH "Ranlib (LTO-aware)" FORCE)
    endif ()
    if (_vng_nm)
        set(CMAKE_NM
            "${_vng_nm}"
            CACHE FILEPATH "NM (LTO-aware)" FORCE)
    endif ()
    unset(_vng_ar)
    unset(_vng_ranlib)
    unset(_vng_nm)
endmacro ()

# ---------------------------------------------------------------------------
# cross_toolchain_find_versioned_cross_compiler
#
# Looks up a versioned cross-GCC (<PREFIX>-gcc-<VERSION>) and binutils. Sets CMAKE_C_COMPILER,
# CMAKE_CXX_COMPILER, CMAKE_AR/STRIP/RANLIB and sets <PREFIX>_VERSIONED_FOUND to TRUE/FALSE for the
# caller's fallback logic.
#
# Arguments: PREFIX  — toolchain prefix (e.g. aarch64-linux-gnu) VERSION — GCC version (e.g. "12")
macro (cross_toolchain_find_versioned_cross_compiler PREFIX VERSION)
    find_program(_vcc_cc "${PREFIX}-gcc-${VERSION}" HINTS ENV PATH)
    find_program(_vcc_cxx "${PREFIX}-g++-${VERSION}" HINTS ENV PATH)
    if (_vcc_cc AND _vcc_cxx)
        set(CMAKE_C_COMPILER
            "${_vcc_cc}"
            CACHE FILEPATH "C compiler" FORCE)
        set(CMAKE_CXX_COMPILER
            "${_vcc_cxx}"
            CACHE FILEPATH "C++ compiler" FORCE)
        find_program(_vcc_ar "${PREFIX}-ar")
        find_program(_vcc_strip "${PREFIX}-strip")
        find_program(_vcc_ranlib "${PREFIX}-ranlib")
        if (_vcc_ar)
            set(CMAKE_AR
                "${_vcc_ar}"
                CACHE FILEPATH "Archiver" FORCE)
        endif ()
        if (_vcc_strip)
            set(CMAKE_STRIP
                "${_vcc_strip}"
                CACHE FILEPATH "Strip" FORCE)
        endif ()
        if (_vcc_ranlib)
            set(CMAKE_RANLIB
                "${_vcc_ranlib}"
                CACHE FILEPATH "Ranlib" FORCE)
        endif ()
        unset(_vcc_ar)
        unset(_vcc_strip)
        unset(_vcc_ranlib)
        set(_vcc_found TRUE)
    else ()
        set(_vcc_found FALSE)
    endif ()
    unset(_vcc_cc)
    unset(_vcc_cxx)
endmacro ()

# ---------------------------------------------------------------------------
# cross_toolchain_setup_linux_multiarch
#
# Configures a Debian multiarch sysroot: adds -L/-B/-isystem flags for correct linking against a
# sysroot whose libraries live in the lib/<triple>/ subdirectory (Debian/Ubuntu multiarch layout).
#
# Arguments: TOOLCHAIN_PREFIX — toolchain prefix (e.g. aarch64-linux-gnu) SYSROOT          — path to
# the sysroot TOOLCHAIN_NAME   — name for diagnostic messages (e.g. RaspberryPi4) ARGN — additional
# fallback triples for auto-detection (e.g. "aarch64-linux-gnu" "aarch64-linux-gnueabi")
#
# If the multiarch triple differs from TOOLCHAIN_PREFIX, it also sets RPI_SYSROOT_MULTIARCH in the
# cache (for non-CMake sub-builds: OpenSSL, Meson).
#
# Usage: cross_toolchain_setup_linux_multiarch( "${RPI4_TOOLCHAIN_PREFIX}" "${RPI_SYSROOT}"
# "RaspberryPi4" "aarch64-linux-gnu" "aarch64-linux-gnueabi")
# ---------------------------------------------------------------------------
macro (cross_toolchain_setup_linux_multiarch TOOLCHAIN_PREFIX SYSROOT TOOLCHAIN_NAME)
    # Auto-detect multiarch triple
    if (IS_DIRECTORY "${SYSROOT}/lib/${TOOLCHAIN_PREFIX}")
        set(_ctslm_multiarch "${TOOLCHAIN_PREFIX}")
    else ()
        set(_ctslm_multiarch "")
        foreach (_ctslm_triple ${ARGN})
            if (IS_DIRECTORY "${SYSROOT}/lib/${_ctslm_triple}")
                set(_ctslm_multiarch "${_ctslm_triple}")
                break()
            endif ()
        endforeach ()
        unset(_ctslm_triple)
        if (NOT _ctslm_multiarch)
            set(_ctslm_multiarch "${TOOLCHAIN_PREFIX}")
            message(WARNING "[${TOOLCHAIN_NAME}] Failed to determine the sysroot multiarch triple, "
                            "using ${_ctslm_multiarch}")
        else ()
            message(STATUS "[${TOOLCHAIN_NAME}] Sysroot multiarch: ${_ctslm_multiarch} "
                           "(toolchain prefix: ${TOOLCHAIN_PREFIX})")
        endif ()
    endif ()

    set(_ctslm_lib "${SYSROOT}/lib/${_ctslm_multiarch}")
    set(_ctslm_usr "${SYSROOT}/usr/lib/${_ctslm_multiarch}")

    # -L: the linker finds libc.so.6 and other shared libraries
    foreach (_ctslm_fvar CMAKE_EXE_LINKER_FLAGS_INIT CMAKE_SHARED_LINKER_FLAGS_INIT
                         CMAKE_MODULE_LINKER_FLAGS_INIT)
        set(${_ctslm_fvar}
            "-L${_ctslm_lib} -L${_ctslm_usr} ${${_ctslm_fvar}}"
            CACHE INTERNAL "")
    endforeach ()
    unset(_ctslm_fvar)

    # -B: needed only when the toolchain triple differs from the sysroot multiarch triple (e.g.
    # CT-NG aarch64-unknown-linux-gnu -> Debian sysroot aarch64-linux-gnu). -B tells GCC where to
    # look for startup files (crt1.o, crti.o).
    if (NOT _ctslm_multiarch STREQUAL "${TOOLCHAIN_PREFIX}")
        set(_ctslm_extra " -B${_ctslm_lib} -B${_ctslm_usr}")
        foreach (_ctslm_fvar CMAKE_C_FLAGS_INIT CMAKE_CXX_FLAGS_INIT)
            set(${_ctslm_fvar}
                "${${_ctslm_fvar}}${_ctslm_extra}"
                CACHE INTERNAL "")
        endforeach ()
        unset(_ctslm_fvar)
        unset(_ctslm_extra)

        # For non-CMake sub-builds (OpenSSL make, Meson): they do not read CMAKE_C_FLAGS_INIT, so
        # the paths must be passed explicitly.
        set(RPI_SYSROOT_MULTIARCH
            "${_ctslm_multiarch}"
            CACHE INTERNAL "Multiarch triple sysroot (differs from toolchain prefix)")
    endif ()

    unset(_ctslm_lib)
    unset(_ctslm_usr)

    # -isystem: sysroot headers take priority over the host cross-include
    # (/usr/aarch64-linux-gnu/include with glibc 2.39 on Ubuntu 24.04).
    foreach (_ctslm_fvar CMAKE_C_FLAGS_INIT CMAKE_CXX_FLAGS_INIT)
        set(${_ctslm_fvar}
            "${${_ctslm_fvar}} -isystem${SYSROOT}/usr/include/${_ctslm_multiarch} -isystem${SYSROOT}/usr/include"
            CACHE INTERNAL "")
    endforeach ()
    unset(_ctslm_fvar)

    # -L for libstdc++/libgcc_s from the sysroot: prevents linking against the host libstdc++, which
    # requires a newer GLIBC than the sysroot has. -L, not -B: -B redirects GCC tools (cc1plus,
    # collect2) to the sysroot directory where they are ARM64 binaries -> "Exec format error".
    file(GLOB _ctslm_gcc_dirs "${SYSROOT}/usr/lib/gcc/${_ctslm_multiarch}/[0-9]*")
    if (_ctslm_gcc_dirs)
        list(SORT _ctslm_gcc_dirs ORDER DESCENDING)
        list(GET _ctslm_gcc_dirs 0 _ctslm_gcc_dir)
        foreach (_ctslm_fvar CMAKE_EXE_LINKER_FLAGS_INIT CMAKE_SHARED_LINKER_FLAGS_INIT
                             CMAKE_MODULE_LINKER_FLAGS_INIT)
            set(${_ctslm_fvar}
                "${${_ctslm_fvar}} -L${_ctslm_gcc_dir}"
                CACHE INTERNAL "")
        endforeach ()
        unset(_ctslm_fvar)
        unset(_ctslm_gcc_dir)
    endif ()
    unset(_ctslm_gcc_dirs)
    unset(_ctslm_multiarch)
endmacro ()

# ---------------------------------------------------------------------------
# cross_toolchain_apply_sysroot
#
# Validates SYSROOT_VAR, sets CMAKE_SYSROOT and CMAKE_FIND_ROOT_PATH, then calls
# cross_toolchain_setup_sysroot() or (if no sysroot is set) cross_toolchain_no_sysroot().
#
# Arguments: SYSROOT_VAR — name of the variable holding the sysroot path (e.g. RPI_SYSROOT)
#
# Usage: cross_toolchain_apply_sysroot(RPI_SYSROOT)
# ---------------------------------------------------------------------------
macro (cross_toolchain_apply_sysroot SYSROOT_VAR)
    if (${SYSROOT_VAR})
        if (NOT IS_DIRECTORY "${${SYSROOT_VAR}}")
            message(
                FATAL_ERROR
                    "[Toolchain] ${SYSROOT_VAR}='${${SYSROOT_VAR}}' does not exist or is not a directory"
            )
        endif ()
        set(CMAKE_SYSROOT "${${SYSROOT_VAR}}")
        if (NOT "${${SYSROOT_VAR}}" IN_LIST CMAKE_FIND_ROOT_PATH)
            list(APPEND CMAKE_FIND_ROOT_PATH "${${SYSROOT_VAR}}")
        endif ()
        cross_toolchain_setup_sysroot()
    else ()
        cross_toolchain_no_sysroot()
    endif ()
endmacro ()
