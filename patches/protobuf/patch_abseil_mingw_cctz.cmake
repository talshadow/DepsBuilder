# deps-build/patches/protobuf/patch_abseil_mingw_cctz.cmake
#
# Called via ExternalProject PATCH_COMMAND with -DCCTZ_LOOKUP=<abseil>/absl/time/internal/cctz/src/
# time_zone_lookup.cc (MinGW only).
#
# Abseil (protobuf v29.3 submodule, 4a2c633) enables USE_WIN32_LOCAL_TIME_ZONE and includes
# <windows.globalization.h> when NTDDI_VERSION >= NTDDI_WIN10_NI. With mingw-w64-headers 14 this
# header does not compile: windows.foundation.h defines IReference<BYTE> and IReference<boolean>
# (both = unsigned char) -> "redefinition of IReference<unsigned char>". Reproduced with the
# x86_64-w64-mingw32-g++ 16.2 cross compiler with -D_WIN32_WINNT=0x0A00. The patch disables the
# WinRT path for MinGW (the behavior before NTDDI_WIN10_NI): on MinGW cctz takes the local zone
# another way, and explicitly named zones work unchanged.

if (NOT DEFINED CCTZ_LOOKUP)
    message(FATAL_ERROR "patch_abseil_mingw_cctz.cmake: CCTZ_LOOKUP not set")
endif ()
if (NOT EXISTS "${CCTZ_LOOKUP}")
    message(FATAL_ERROR "patch_abseil_mingw_cctz.cmake: ${CCTZ_LOOKUP} not found")
endif ()

file(READ "${CCTZ_LOOKUP}" _content)

set(_old "(defined(NTDDI_WIN10_NI) && NTDDI_VERSION >= NTDDI_WIN10_NI)) && \\")
set(_new
    "(defined(NTDDI_WIN10_NI) && NTDDI_VERSION >= NTDDI_WIN10_NI && !defined(__MINGW32__))) && \\")

string(FIND "${_content}" "${_new}" _patched_pos)
if (NOT _patched_pos EQUAL -1)
    message(STATUS "patch_abseil_mingw_cctz: already patched — skipping")
    return()
endif ()

string(FIND "${_content}" "${_old}" _pos)
if (_pos EQUAL -1)
    message(FATAL_ERROR "patch_abseil_mingw_cctz.cmake: expected NTDDI_WIN10_NI guard not found in "
                        "${CCTZ_LOOKUP} (Abseil source changed?)")
endif ()

string(REPLACE "${_old}" "${_new}" _content "${_content}")
file(WRITE "${CCTZ_LOOKUP}" "${_content}")
message(STATUS "patch_abseil_mingw_cctz: disabled windows.globalization.h path for MinGW")
