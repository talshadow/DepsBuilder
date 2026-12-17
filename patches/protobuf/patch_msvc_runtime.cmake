# deps-build/patches/protobuf/patch_msvc_runtime.cmake
#
# Called via ExternalProject PATCH_COMMAND with -DPROTOBUF_CMAKELISTS=<SOURCE_DIR>/CMakeLists.txt.
#
# Same class of bug as the one fixed for opus (deps-build/patches/opus/patch_msvc_runtime.cmake):
# protobuf's own CMakeLists.txt (root, ~line 213-234, the full `if(CMAKE_VERSION>=3.15) ... else()
# ... endif()` statement) unconditionally does `if(protobuf_MSVC_STATIC_RUNTIME)
# set(CMAKE_MSVC_RUNTIME_LIBRARY MultiThreaded$<$<CONFIG:Debug>:Debug>) else()
# set(CMAKE_MSVC_RUNTIME_LIBRARY MultiThreaded$<$<CONFIG:Debug>:Debug>DLL) endif()` (plus a
# CMake<3.15 fallback branch that mutates CMAKE_CXX_FLAGS_* directly — irrelevant here since our
# CMake is always >=3.15) AFTER our toolchain file (WindowsClangCl.cmake/WindowsMSVC.cmake) already
# forced CMAKE_MSVC_RUNTIME_LIBRARY=MultiThreadedDLL. This is a direct explicit set() (non-CACHE)
# that always wins regardless of CMP0091 — same "not a CMP0091-default problem" situation as opus,
# not fixable via -Dprotobuf_MSVC_STATIC_RUNTIME=OFF alone (that only swaps STATIC/DLL, the
# $<CONFIG:Debug> branch still fires on MSVC-ABI Debug third-party). Result:
# libprotobuf-lited.lib (/MDd, _ITERATOR_DEBUG_LEVEL=2) while our own code links the toolchain's /MD
# (_ITERATOR_DEBUG_LEVEL=0) — lld-link /failifmismatch on _ITERATOR_DEBUG_LEVEL when linking
# spotify.dll/spotify_connect_tests.exe. Removing the WHOLE if/else/endif statement (both branches —
# the fallback branch is dead weight on CMake>=3.15 anyway) lets our toolchain's
# CMAKE_MSVC_RUNTIME_LIBRARY=MultiThreadedDLL (no Debug/Release generator-expression switch) stand,
# without leaving a dangling else()/endif() behind.

if (NOT DEFINED PROTOBUF_CMAKELISTS)
    message(FATAL_ERROR "patch_msvc_runtime.cmake: PROTOBUF_CMAKELISTS not set")
endif ()

if (NOT EXISTS "${PROTOBUF_CMAKELISTS}")
    message(FATAL_ERROR "patch_msvc_runtime.cmake: ${PROTOBUF_CMAKELISTS} not found")
endif ()

file(READ "${PROTOBUF_CMAKELISTS}" _content)

set(_old_block
    [[  if(${CMAKE_VERSION} VERSION_GREATER 3.15 OR ${CMAKE_VERSION} VERSION_EQUAL 3.15)
    if (protobuf_MSVC_STATIC_RUNTIME)
        set(CMAKE_MSVC_RUNTIME_LIBRARY MultiThreaded$<$<CONFIG:Debug>:Debug>)
    else()
        set(CMAKE_MSVC_RUNTIME_LIBRARY MultiThreaded$<$<CONFIG:Debug>:Debug>DLL)
    endif()
  else()
    # In case we are building static libraries, link also the runtime library statically
    # so that MSVCR*.DLL is not required at runtime.
    # https://msdn.microsoft.com/en-us/library/2kzt1wy3.aspx
    # This is achieved by replacing msvc option /MD with /MT and /MDd with /MTd
    # http://www.cmake.org/Wiki/CMake_FAQ#How_can_I_build_my_MSVC_application_with_a_static_runtime.3F
    if (MSVC AND protobuf_MSVC_STATIC_RUNTIME)
      foreach(flag_var
          CMAKE_CXX_FLAGS CMAKE_CXX_FLAGS_DEBUG CMAKE_CXX_FLAGS_RELEASE
          CMAKE_CXX_FLAGS_MINSIZEREL CMAKE_CXX_FLAGS_RELWITHDEBINFO)
        if(${flag_var} MATCHES "/MD")
          string(REGEX REPLACE "/MD" "/MT" ${flag_var} "${${flag_var}}")
        endif(${flag_var} MATCHES "/MD")
      endforeach(flag_var)
    endif (MSVC AND protobuf_MSVC_STATIC_RUNTIME)
  endif()]])

set(_marker "  # CMAKE_MSVC_RUNTIME_LIBRARY self-override removed by patch_msvc_runtime.cmake")
# Neutral prefix shared by every marker text this patch has ever written: the idempotency check
# below matches it, so a source tree patched earlier is recognised as already patched.
set(_marker_prefix "CMAKE_MSVC_RUNTIME_LIBRARY self-override removed")

string(FIND "${_content}" "${_old_block}" _pos)
if (_pos EQUAL -1)
    # Idempotency: PATCH_COMMAND may re-run against an already-patched source tree (repeat builds
    # without a fresh clone). Only fail if the source doesn't match either the expected pre- or
    # post-patch state (protobuf source changed?).
    string(FIND "${_content}" "${_marker_prefix}" _marker_pos)
    if (_marker_pos EQUAL -1)
        message(
            FATAL_ERROR
                "patch_msvc_runtime.cmake: expected CMAKE_MSVC_RUNTIME_LIBRARY block not found in "
                "${PROTOBUF_CMAKELISTS} (protobuf source changed?)")
    endif ()
    message(STATUS "patch_msvc_runtime: already patched — skipping")
    return()
endif ()

string(REPLACE "${_old_block}" "${_marker}" _content "${_content}")
file(WRITE "${PROTOBUF_CMAKELISTS}" "${_content}")
message(STATUS "patch_msvc_runtime: removed protobuf's self-override of CMAKE_MSVC_RUNTIME_LIBRARY")
