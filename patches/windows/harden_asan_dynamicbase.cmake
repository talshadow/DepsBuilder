# deps-build/patches/windows/harden_asan_dynamicbase.cmake
#
# Generic broadening of deps-build/patches/icu/disable_dynamicbase_asan.cmake — applies editbin
# /DYNAMICBASE:NO /HIGHENTROPYVA:NO to EVERY *.dll in EP_DLL_DIR, not just icudt*.dll. Any
# sufficiently large DLL in the ASan EXTERNAL_INSTALL_PREFIX/bin (Qt6*.dll modules,
# avcodec-62.dll, libcrypto-3-x64.dll, icudt*.dll, ...) may be loaded by the Windows loader at a
# randomized 64-bit address that collides with the dynamic ASan runtime's own address-space
# reservation, and crash before main() with a MEMORY_CORRUPTION_LARGE access violation (root-caused
# via cdb for icudt79.dll; the same was reproduced for another, much larger DLL). Fixing the
# preferred image base of every DLL in the prefix removes the collision regardless of which
# particular DLL gets in the way this time.

if (NOT DEFINED EP_DLL_DIR)
    message(FATAL_ERROR "harden_asan_dynamicbase.cmake: EP_DLL_DIR not set")
endif ()

find_program(_ep_asan_editbin NAMES editbin.exe)
if (NOT _ep_asan_editbin)
    message(FATAL_ERROR "harden_asan_dynamicbase.cmake: editbin.exe not found on PATH "
                        "(vcvars/env-windows-clang-cl-asan.ps1 must run before configure)")
endif ()

file(GLOB _ep_asan_dlls "${EP_DLL_DIR}/*.dll")
if (NOT _ep_asan_dlls)
    message(FATAL_ERROR "harden_asan_dynamicbase.cmake: no *.dll found in ${EP_DLL_DIR}")
endif ()

foreach (_ep_asan_dll IN LISTS _ep_asan_dlls)
    execute_process(COMMAND "${_ep_asan_editbin}" /NOLOGO /DYNAMICBASE:NO /HIGHENTROPYVA:NO
                            "${_ep_asan_dll}" RESULT_VARIABLE _ep_asan_editbin_rc)
    if (NOT _ep_asan_editbin_rc EQUAL 0)
        message(
            FATAL_ERROR
                "harden_asan_dynamicbase.cmake: editbin failed (${_ep_asan_editbin_rc}) on ${_ep_asan_dll}"
        )
    endif ()
endforeach ()

list(LENGTH _ep_asan_dlls _ep_asan_dll_count)
message(
    STATUS
        "[ASan] /DYNAMICBASE:NO /HIGHENTROPYVA:NO applied to ${_ep_asan_dll_count} DLL(s) in ${EP_DLL_DIR}"
)
