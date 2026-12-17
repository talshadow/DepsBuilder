# deps-build/cmake/ClangClAsanRuntime.cmake — clang-cl ASan runtime import-libs (lib dir + file
# paths). Neutral module: includes nothing from CompilerSettings.cmake or deps-build/cmake/*, with
# the single exception of the neutral EpWindowsPath.cmake, so it can be included from both there and
# LibQt.cmake.

include_guard(GLOBAL)

include("${CMAKE_CURRENT_LIST_DIR}/EpWindowsPath.cmake")

function (ep_clang_asan_link_items out_lib out_thunk)
    if (NOT DEFINED _EP_CLANG_ASAN_LIB_DIR)
        execute_process(
            COMMAND "${CMAKE_CXX_COMPILER}" -print-resource-dir
            OUTPUT_VARIABLE _clang_resource_dir
            OUTPUT_STRIP_TRAILING_WHITESPACE)
        # -print-resource-dir returns a Windows path with backslashes (e.g. "C:\Program
        # Files\LLVM\..."). Without normalization the backslash lands in the qtbase_ep CMAKE_ARGS
        # (LibQt.cmake) and breaks the ExternalProject-generated "...-configure-Debug.cmake"
        # ("Invalid character escape '\P'").
        file(TO_CMAKE_PATH "${_clang_resource_dir}" _clang_resource_dir)
        set(_EP_CLANG_ASAN_LIB_DIR
            "${_clang_resource_dir}/lib/windows"
            CACHE INTERNAL "clang-cl ASan runtime import-lib directory")
    endif ()
    set(${out_lib}
        "${_EP_CLANG_ASAN_LIB_DIR}/clang_rt.asan_dynamic-x86_64.lib"
        PARENT_SCOPE)
    set(${out_thunk}
        "${_EP_CLANG_ASAN_LIB_DIR}/clang_rt.asan_dynamic_runtime_thunk-x86_64.lib"
        PARENT_SCOPE)
endfunction ()

# ep_clang_asan_link_flags(<out>)
#
# The clang-cl ASan link items as one flag string, `<runtime lib> /wholearchive:<thunk>`. Both paths
# go through ep_windows_short_path: a space in the LLVM install path would split the flag value.
function (ep_clang_asan_link_flags out)
    ep_clang_asan_link_items(_ecalf_lib _ecalf_thunk)
    ep_windows_short_path(_ecalf_lib "${_ecalf_lib}")
    ep_windows_short_path(_ecalf_thunk "${_ecalf_thunk}")
    set(${out}
        "${_ecalf_lib} /wholearchive:${_ecalf_thunk}"
        PARENT_SCOPE)
endfunction ()
