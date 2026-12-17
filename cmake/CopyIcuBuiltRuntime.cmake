# deps-build/cmake/CopyIcuBuiltRuntime.cmake
#
# cmake -P build-time script: copies the JUST-BUILT ICU shared libs (<SOURCE_DIR>/lib/*.dll) and the
# bootstrap stub icudt*.dll (<SOURCE_DIR>/stubdata/icudt*.dll, ~46KB, no real data) into
# <SOURCE_DIR>/bin. Needed for icu_ep (mingw-rd, LibICU.cmake): when running `../bin/icupkg` and
# other tools in the data step, the MSYS/git-bash runtime resolves dependent DLLs ONLY in the
# executable's own directory (not via PATH), like the ApiSet forwarder stubs
# (CopyApiSetForwarders.cmake). Called AFTER the first (deliberately failing) `make` pass, when
# common/i18n/stubdata are already built.
#
# Usage: cmake -DEP_ICU_RUNTIME_SOURCE_DIR=<SOURCE_DIR> -DEP_ICU_RUNTIME_DEST_DIR=<dir> -P
# CopyIcuBuiltRuntime.cmake
#
# file(COPY ... DESTINATION) creates a missing DEST_DIR itself, so an explicit file(MAKE_DIRECTORY)
# is not needed.

if (NOT DEFINED EP_ICU_RUNTIME_SOURCE_DIR OR EP_ICU_RUNTIME_SOURCE_DIR STREQUAL "")
    message(FATAL_ERROR "[CopyIcuBuiltRuntime] EP_ICU_RUNTIME_SOURCE_DIR is not set")
endif ()
if (NOT DEFINED EP_ICU_RUNTIME_DEST_DIR OR EP_ICU_RUNTIME_DEST_DIR STREQUAL "")
    message(FATAL_ERROR "[CopyIcuBuiltRuntime] EP_ICU_RUNTIME_DEST_DIR is not set")
endif ()

file(GLOB _ep_icu_runtime_dlls "${EP_ICU_RUNTIME_SOURCE_DIR}/lib/*.dll"
     "${EP_ICU_RUNTIME_SOURCE_DIR}/stubdata/icudt*.dll")
if (_ep_icu_runtime_dlls)
    file(COPY ${_ep_icu_runtime_dlls} DESTINATION "${EP_ICU_RUNTIME_DEST_DIR}")
endif ()
