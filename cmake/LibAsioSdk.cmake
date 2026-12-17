# deps-build/cmake/LibAsioSdk.cmake
#
# Provides: asiosdk::asiosdk (STATIC IMPORTED, Windows only) Options: ASIO_SDK_SOURCE =
# OFF|SYSTEM|AUTO (default)|BUILD
#
# LICENSE NOTE: the Steinberg ASIO SDK is proprietary code. Downloading/using it is permitted only
# under the terms of a signed license agreement with Steinberg (steinberg.net/asiosdk). AUTO/BUILD
# fetch the archive from ASIO_SDK_URL, which is private and defined only by the private pins file.
#
# The SDK has no CMakeLists.txt of its own; a minimal one is patched in from
# deps-build/patches/asiosdk/CMakeLists.txt at the PATCH_COMMAND step — the same approach as
# deps-build/patches/r8brain/CMakeLists.txt.
#
# Compiled (host role, verified by a spike — theAsioDriver is never an unresolved symbol on any of
# the 4 toolchains): host/pc/asiolist.cpp, host/asiodrivers.cpp, host/ASIOConvertSamples.cpp. NOT
# included (driver-role exclusions, not needed by a host application): driver/ (the whole
# directory), common/asio.cpp, common/asiodrvr.{h,cpp}, common/combase.*, dllentry.cpp,
# register.cpp.

ep_lib_source_resolve(ASIO_SDK _asio_src DEFAULT AUTO)
set(_asio_pinned_version "${ASIO_SDK_VERSION}")

if (_asio_src STREQUAL "OFF")
    return()
endif ()

# ASIO is a Windows-only API; on other platforms the target is not created at all, regardless of
# ASIO_SDK_SOURCE.
if (NOT _EP_PLATFORM_WINDOWS)
    return()
endif ()

# Artifact paths via _EP_STATIC_LIB_PREFIX/_EP_STATIC_LIB_SUFFIX (EpDiscriminators.cmake, themselves
# derived from CMAKE_STATIC_LIBRARY_PREFIX/SUFFIX) — not a hardcoded "lib.../.a", otherwise
# msvc-rd/clang-cl-rd break (suffix .lib, not .a).
set(_asio_lib
    "${EXTERNAL_INSTALL_PREFIX}/lib/${_EP_STATIC_LIB_PREFIX}asiosdk_host${_EP_STATIC_LIB_SUFFIX}")
set(_asio_inc "${EXTERNAL_INSTALL_PREFIX}/include/asiosdk")

# ---------------------------------------------------------------------------
# SYSTEM — locally extracted SDK (signed agreement, no network fetch).
# ---------------------------------------------------------------------------
set(_asio_source_dir "${EP_SOURCES_DIR}/asiosdk")
set(_asio_download_args "")
if (_asio_src STREQUAL "SYSTEM")
    if (NOT ASIO_SDK_DIR)
        set(ASIO_SDK_DIR
            ""
            CACHE PATH "Root of the locally extracted Steinberg ASIO SDK (ASIO_SDK_SOURCE=SYSTEM)")
    endif ()
    if (NOT EXISTS "${ASIO_SDK_DIR}/common/asio.h")
        message(FATAL_ERROR "[ASIO_SDK] SYSTEM: ${ASIO_SDK_DIR}/common/asio.h not found. "
                            "Set -DASIO_SDK_DIR=<path to the extracted SDK>.")
    endif ()
    set(_asio_source_dir "${ASIO_SDK_DIR}")
else ()
    # ---------------------------------------------------------------------------
    # AUTO — is a ready artifact already in the EP prefix? Then an IMPORTED target right away,
    # without the network. ep_prefix_ready() is called here (not above, in the SYSTEM branch) so
    # that no diagnostics are printed on the SYSTEM path, which the readiness contract does not
    # cover.
    # ---------------------------------------------------------------------------
    ep_prefix_ready(asio_sdk ${_asio_pinned_version} _asio_prefix_ready)

    if (_asio_src STREQUAL "AUTO"
        AND _asio_prefix_ready
        AND EXISTS "${_asio_lib}"
        AND EXISTS "${_asio_inc}/asio.h")
        message(STATUS "[ASIO_SDK] AUTO: artifact already present in the EP prefix (${_asio_lib})")
        ep_imported_static_library(asiosdk::asiosdk "${_asio_lib}" "${_asio_inc}")
        unset(_asio_lib)
        unset(_asio_inc)
        unset(_asio_source_dir)
        unset(_asio_download_args)
        unset(_asio_prefix_ready)
        unset(_asio_pinned_version)
        unset(_asio_src)
        return()
    endif ()
    if ("${ASIO_SDK_URL}" STREQUAL "")
        if (_asio_src STREQUAL "BUILD")
            message(
                FATAL_ERROR
                    "[ASIO_SDK] download URL is private and not defined — provide it via the private pins file, or use ASIO_SDK_SOURCE=SYSTEM with ASIO_SDK_DIR, or ASIO_SDK_SOURCE=OFF"
            )
        endif ()
        message(
            STATUS
                "[ASIO_SDK] AUTO: private download URL not available — ASIO backend skipped (set ASIO_SDK_SOURCE=SYSTEM/BUILD with the private pins file)"
        )
        unset(_asio_lib)
        unset(_asio_inc)
        unset(_asio_source_dir)
        unset(_asio_download_args)
        unset(_asio_prefix_ready)
        unset(_asio_pinned_version)
        unset(_asio_src)
        return()
    endif ()
    set(_asio_download_args URL "${ASIO_SDK_URL}" URL_HASH "SHA256=${ASIO_SDK_SHA256}"
                            DOWNLOAD_EXTRACT_TIMESTAMP ON)
endif ()

message(STATUS "[ASIO_SDK] Building from source (${ASIO_SDK_VERSION})")

# Static library: thin-LTO yields LLVM-IR objects that GNU ld does not link (same reason as in
# LibR8brain.cmake).
ep_thirdparty_cmake_args(_asio_cmake_args -DCMAKE_INTERPROCEDURAL_OPTIMIZATION=OFF)

# Install lock + sources lock — PATCH_COMMAND writes into the shared EP_SOURCES_DIR, exactly like
# LibR8brain.cmake.
ep_lock_command(_asio_lock_cmd "${EXTERNAL_INSTALL_PREFIX}/.superbuild.lock" asio_sdk_ep)
ep_lock_command(_asio_src_lock_cmd "${EP_SOURCES_DIR}/.sources.lock" asio_sdk_ep-patch)
ep_mark_ready_command(_asio_ready_cmd asio_sdk ${_asio_pinned_version})

ExternalProject_Add(
    asio_sdk_ep
    ${_asio_download_args}
    SOURCE_DIR "${_asio_source_dir}"
    UPDATE_COMMAND ""
    PATCH_COMMAND ${_asio_src_lock_cmd} ${CMAKE_COMMAND} -E copy
                  "${DEPS_BUILD_DIR}/patches/asiosdk/CMakeLists.txt" "<SOURCE_DIR>/CMakeLists.txt"
    CMAKE_ARGS ${_asio_cmake_args}
    INSTALL_COMMAND ${_asio_lock_cmd} ${CMAKE_COMMAND} --install <BINARY_DIR> ${_asio_ready_cmd}
    BUILD_BYPRODUCTS "${_asio_lib}"
    LOG_DOWNLOAD ON
    LOG_BUILD ON
    LOG_OUTPUT_ON_FAILURE ON)

# STATIC IMPORTED (not INTERFACE IMPORTED — real object code of asiolist.cpp/asiodrivers.cpp is
# needed) with INTERFACE_SYSTEM_INCLUDE_DIRECTORIES (clang-tidy ignores the Steinberg headers) and a
# sync target that guarantees the build order without a manual add_dependencies in every consumer.
ep_imported_static_library_from_ep(asiosdk::asiosdk asio_sdk_ep "${_asio_lib}" "${_asio_inc}")
ep_track_cmake_file(asio_sdk_ep "${CMAKE_CURRENT_LIST_FILE}")

unset(_asio_lib)
unset(_asio_inc)
unset(_asio_source_dir)
unset(_asio_download_args)
unset(_asio_cmake_args)
unset(_asio_lock_cmd)
unset(_asio_src_lock_cmd)
unset(_asio_ready_cmd)
unset(_asio_prefix_ready)
unset(_asio_pinned_version)
unset(_asio_src)
