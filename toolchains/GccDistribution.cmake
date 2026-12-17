# deps-build/toolchains/GccDistribution.cmake
#
# Pure function: derives the TREE_ID discriminator of a MinGW-w64 GCC distribution from the `gcc
# -v`/`g++ -v` banner (stdout+stderr). Used by the configure-time mingw-rd derivation
# (WindowsMinGWWinLibs.cmake). The mirror PowerShell function is Get-GccTreeId in
# scripts/setup-windows-common.ps1; any rule change must be applied there too.

function (ep_gcc_tree_id _out_var _gcc_v_text)
    if (_gcc_v_text MATCHES "built by Brecht Sanders")
        set(_tree_id "mingw-winlibs")
    elseif (_gcc_v_text MATCHES "gcc version ([0-9]+)")
        set(_tree_id "mingw-gcc${CMAKE_MATCH_1}")
    else ()
        set(_tree_id "mingw-gcc-unknown")
    endif ()
    set(${_out_var}
        "${_tree_id}"
        PARENT_SCOPE)
endfunction ()
