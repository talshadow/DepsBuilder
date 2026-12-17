# deps-build/cmake/EpQtWindowsSearch.cmake
#
# Windows-only auto-detection of an installed Qt (official Qt Online Installer layout) for the
# LibQt.cmake AUTO/SYSTEM modes. Complements the standard find_package search (CMAKE_PREFIX_PATH/
# registry/PATH), does not replace it. The default root is QT_WINDOWS_SEARCH_ROOT (LibQt.cmake); the
# kit is derived automatically from _EP_ABI_FAMILY.
#
# NOT include-guarded — included once from LibQt.cmake.

# ep_windows_qt_kit_for_abi(<out> <abi_family> <compiler_id>) Pure function (no side effects): MSVC
# ABI (clang-cl is also MSVC ABI, regardless of compiler_id) -> msvc2022_64; MINGW + GNU (mingw-rd,
# WinLibs GCC) -> mingw_64 (the win64_mingw kit of the official installer); MINGW + Clang
# (llvm-mingw-asan, llvm-mingw) -> separate kit llvm-mingw_64 — GCC- and Clang-built Qt kits are NOT
# interchangeable for ASan diagnostics (risk of false ASan findings from mixing runtimes of
# different compilers); other ABIs -> empty.
function (ep_windows_qt_kit_for_abi out_var abi_family compiler_id)
    if (abi_family STREQUAL "MSVC")
        set(${out_var}
            "msvc2022_64"
            PARENT_SCOPE)
    elseif (abi_family STREQUAL "MINGW" AND compiler_id STREQUAL "Clang")
        set(${out_var}
            "llvm-mingw_64"
            PARENT_SCOPE)
    elseif (abi_family STREQUAL "MINGW")
        set(${out_var}
            "mingw_64"
            PARENT_SCOPE)
    else ()
        set(${out_var}
            ""
            PARENT_SCOPE)
    endif ()
endfunction ()

# ep_find_windows_qt_prefix(<out_prefix> <out_version> <search_root> <kit>) Scans
# ${search_root}/<version>/<kit>/lib/cmake/Qt6; among the found versions picks the newest (natural
# sorting — "6.11.1" > "6.9.1"). out_prefix/out_version are empty if the root does not exist, the
# kit is empty, or no version with the required kit is found.
function (ep_find_windows_qt_prefix out_prefix out_version search_root kit)
    set(${out_prefix}
        ""
        PARENT_SCOPE)
    set(${out_version}
        ""
        PARENT_SCOPE)
    if (kit STREQUAL "" OR NOT EXISTS "${search_root}")
        return()
    endif ()
    file(
        GLOB _candidates
        LIST_DIRECTORIES true
        "${search_root}/*")
    set(_versions "")
    foreach (_cand ${_candidates})
        if (IS_DIRECTORY "${_cand}" AND EXISTS "${_cand}/${kit}/lib/cmake/Qt6")
            get_filename_component(_v "${_cand}" NAME)
            list(APPEND _versions "${_v}")
        endif ()
    endforeach ()
    if (NOT _versions)
        return()
    endif ()
    list(
        SORT _versions
        COMPARE NATURAL
        ORDER DESCENDING)
    list(GET _versions 0 _newest)
    set(${out_prefix}
        "${search_root}/${_newest}/${kit}"
        PARENT_SCOPE)
    set(${out_version}
        "${_newest}"
        PARENT_SCOPE)
endfunction ()
