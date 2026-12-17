# deps-build/toolchains/WindowsMSVC.cmake
#
# Native Windows build with MSVC (cl.exe). Preset msvc-rd. Requires an activated vcvarsall
# environment in the current session (env-windows-msvc.ps1) — cl.exe/link.exe are looked up on PATH,
# the generator stays Ninja (not Visual Studio).

include("${CMAKE_CURRENT_LIST_DIR}/common.cmake")

find_program(CMAKE_C_COMPILER cl HINTS ENV PATH REQUIRED)
find_program(CMAKE_CXX_COMPILER cl HINTS ENV PATH REQUIRED)

set(_EP_WINDOWS_NATIVE TRUE)

# UTF-8 source/output (do not depend on the system ANSI code page — non-ASCII text in
# comments/logs).
set(CMAKE_C_FLAGS_INIT "/utf-8")
set(CMAKE_CXX_FLAGS_INIT "/utf-8")

# Security hardening — /DYNAMICBASE, /HIGHENTROPYVA, /NXCOMPAT, /GS are already the MSVC linker
# defaults for x64 targets (documented Microsoft behavior for this toolset); listed explicitly here
# only to document the intent. NOT yet verified empirically on a real MSVC build — check `dumpbin
# /headers` on the first real .exe/.dll of this profile.
set(CMAKE_EXE_LINKER_FLAGS_INIT "/DYNAMICBASE /HIGHENTROPYVA /NXCOMPAT")
set(CMAKE_SHARED_LINKER_FLAGS_INIT "/DYNAMICBASE /HIGHENTROPYVA /NXCOMPAT")
set(CMAKE_C_FLAGS_INIT "${CMAKE_C_FLAGS_INIT} /GS")
set(CMAKE_CXX_FLAGS_INIT "${CMAKE_CXX_FLAGS_INIT} /GS")

# MSVC ABI — the single exception to the shared CRT choice: dynamic CRT (/MD, not /MT) for all
# profiles of this tree (set HERE and in WindowsClangCl.cmake, and ONLY there).
set(CMAKE_MSVC_RUNTIME_LIBRARY "MultiThreadedDLL")

# LTO for third-party is disabled on the MSVC ABI — not the same LTO mechanism as GCC/Clang.
set(EP_LTO
    OFF
    CACHE BOOL "Link-Time Optimization for third-party" FORCE)

cross_toolchain_no_sysroot()
