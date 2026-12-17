# deps-build/cmake/CopyApiSetForwarders.cmake
#
# cmake -P build-time script: copies the ApiSet forwarder stubs (`api-ms-win-crt-*.dll`,
# `api-ms-win-core-*.dll`) from `%SystemRoot%\System32\downlevel` into the target directory. Needed
# for icu_ep (mingw-rd, LibICU.cmake): unlike the native Windows loader, the MSYS/git-bash runtime
# does not resolve ApiSet forwarder DLLs via PATH, only in the executable's own directory
# (icupkg.exe etc.). The root cause is described in LibICU.cmake next to the call site.
#
# Usage: cmake -DEP_ICU_FORWARDER_SRC_DIR=<dir> -DEP_ICU_FORWARDER_DEST_DIR=<dir> -P
# CopyApiSetForwarders.cmake
#
# file(COPY ... DESTINATION) creates a missing DEST_DIR itself, so an explicit file(MAKE_DIRECTORY)
# is not needed.

if (NOT DEFINED EP_ICU_FORWARDER_SRC_DIR OR EP_ICU_FORWARDER_SRC_DIR STREQUAL "")
    message(FATAL_ERROR "[CopyApiSetForwarders] EP_ICU_FORWARDER_SRC_DIR is not set")
endif ()
if (NOT DEFINED EP_ICU_FORWARDER_DEST_DIR OR EP_ICU_FORWARDER_DEST_DIR STREQUAL "")
    message(FATAL_ERROR "[CopyApiSetForwarders] EP_ICU_FORWARDER_DEST_DIR is not set")
endif ()

file(GLOB _ep_forwarder_dlls "${EP_ICU_FORWARDER_SRC_DIR}/api-ms-win-crt-*.dll"
     "${EP_ICU_FORWARDER_SRC_DIR}/api-ms-win-core-*.dll")
if (_ep_forwarder_dlls)
    file(COPY ${_ep_forwarder_dlls} DESTINATION "${EP_ICU_FORWARDER_DEST_DIR}")
endif ()
