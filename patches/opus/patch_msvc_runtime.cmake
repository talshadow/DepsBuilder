# deps-build/patches/opus/patch_msvc_runtime.cmake
#
# Called via ExternalProject PATCH_COMMAND with -DOPUS_CMAKELISTS=<SOURCE_DIR>/CMakeLists.txt.
#
# opus's own CMakeLists.txt (v1.5.2, ~line 274) unconditionally does `if(MSVC) ...
# set(CMAKE_MSVC_RUNTIME_LIBRARY "MultiThreaded$<$<CONFIG:Debug>:Debug>DLL") ... endif()` AFTER our
# toolchain file (WindowsClangCl.cmake/WindowsMSVC.cmake) already forced
# CMAKE_MSVC_RUNTIME_LIBRARY=MultiThreadedDLL. Unlike libogg/libvorbis/chromaprint (fixed via
# CMAKE_POLICY_DEFAULT_CMP0091=NEW, see LibChromaprint.cmake/LibOgg.cmake/LibVorbis.cmake), this is
# NOT a CMP0091-default problem — opus's own cmake_minimum_required(3.16) already defaults CMP0091
# to NEW — it's a direct explicit set() that always wins regardless of policy. Since
# EP_BUILD_TYPE=Debug, the $<CONFIG:Debug> branch fires, producing "MultiThreadedDebugDLL" (/MDd,
# ucrtbased.dll/MSVCP140D.dll) while the rest of the process links the release CRT (/MD) — same
# mixed-CRT-heap class of bug as chromaprint's bad-free. Removing this self-override block lets our
# toolchain's CMAKE_MSVC_RUNTIME_LIBRARY=MultiThreadedDLL (no Debug/Release generator-expression
# switch) stand.

if (NOT DEFINED OPUS_CMAKELISTS)
    message(FATAL_ERROR "patch_msvc_runtime.cmake: OPUS_CMAKELISTS not set")
endif ()

if (NOT EXISTS "${OPUS_CMAKELISTS}")
    message(FATAL_ERROR "patch_msvc_runtime.cmake: ${OPUS_CMAKELISTS} not found")
endif ()

file(READ "${OPUS_CMAKELISTS}" _content)

set(_old_block
    "if(MSVC)
  if(OPUS_STATIC_RUNTIME)
    set(CMAKE_MSVC_RUNTIME_LIBRARY \"MultiThreaded$<$<CONFIG:Debug>:Debug>\")
  else()
    set(CMAKE_MSVC_RUNTIME_LIBRARY \"MultiThreaded$<$<CONFIG:Debug>:Debug>DLL\")
  endif()
endif()")

set(_marker "# CMAKE_MSVC_RUNTIME_LIBRARY self-override removed by patch_msvc_runtime.cmake")
# Neutral prefix shared by every marker text this patch has ever written: the idempotency check
# below matches it, so a source tree patched earlier is recognised as already patched.
set(_marker_prefix "CMAKE_MSVC_RUNTIME_LIBRARY self-override removed")

string(FIND "${_content}" "${_old_block}" _pos)
if (_pos EQUAL -1)
    # Idempotency: PATCH_COMMAND may re-run against an already-patched source tree (repeat builds
    # without a fresh clone). Only fail if the source doesn't match either the expected pre- or
    # post-patch state (opus source changed?).
    string(FIND "${_content}" "${_marker_prefix}" _marker_pos)
    if (_marker_pos EQUAL -1)
        message(
            FATAL_ERROR
                "patch_msvc_runtime.cmake: expected CMAKE_MSVC_RUNTIME_LIBRARY block not found in "
                "${OPUS_CMAKELISTS} (opus source changed?)")
    endif ()
    message(STATUS "patch_msvc_runtime: already patched — skipping")
    return()
endif ()

string(REPLACE "${_old_block}" "${_marker}" _content "${_content}")
# ExternalProject runs the patch command in both the patch and the patch_disconnected step, and
# ninja may run them at the same time: a direct file(WRITE) lets one truncate the file the other
# is writing. Both write identical content, so a rename of a private temporary file is safe.
string(RANDOM LENGTH 12 _suffix)
set(_tmp "${OPUS_CMAKELISTS}.${_suffix}.tmp")
file(WRITE "${_tmp}" "${_content}")
file(
    RENAME "${_tmp}" "${OPUS_CMAKELISTS}"
    RESULT _rename_result)
if (NOT "${_rename_result}" STREQUAL "0")
    # Windows refuses to replace a file the other step has open for reading: accept the result only if
    # that step has already written the patched text.
    file(REMOVE "${_tmp}")
    file(READ "${OPUS_CMAKELISTS}" _after)
    string(FIND "${_after}" "${_marker_prefix}" _after_pos)
    if (_after_pos EQUAL -1)
        message(
            FATAL_ERROR
                "patch_msvc_runtime.cmake: cannot replace ${OPUS_CMAKELISTS}: ${_rename_result}")
    endif ()
    message(STATUS "patch_msvc_runtime: patched by a concurrent step — skipping")
    return()
endif ()
message(STATUS "patch_msvc_runtime: removed opus's self-override of CMAKE_MSVC_RUNTIME_LIBRARY")
