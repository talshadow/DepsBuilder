# deps-build/cmake/EpWindowsPath.cmake
#
# Windows path utilities shared by the third-party recipes. No top-level code and nothing included
# from other modules; part of the graph's `common_files` because it runs in the configure of every
# node.

include_guard(GLOBAL)

# ---------------------------------------------------------------------------
# ep_windows_short_path(<out> <path>)
#
# The single implementation of the 8.3 short-name conversion. A path without spaces is returned as
# is. Otherwise `cmd /c for %A in ("<path>") do @echo %~sA` yields the short name (backslashes are
# turned into forward slashes). Unquoted shell expansions in autotools configure, b2 and the Qt link
# flags split a path at a space, which the short name avoids. A failed conversion (nonzero exit
# code, timeout or empty output) is a FATAL_ERROR naming the path.
# ---------------------------------------------------------------------------
function (ep_windows_short_path out path)
    if (NOT "${path}" MATCHES " ")
        set(${out}
            "${path}"
            PARENT_SCOPE)
        return()
    endif ()
    execute_process(
        COMMAND cmd /c for %A in ("${path}") do @echo %~sA
        RESULT_VARIABLE _ewp_rc
        OUTPUT_VARIABLE _ewp_short
        OUTPUT_STRIP_TRAILING_WHITESPACE
        TIMEOUT 60)
    if (NOT _ewp_rc EQUAL 0 OR "${_ewp_short}" STREQUAL "")
        message(
            FATAL_ERROR
                "ep_windows_short_path: cannot convert '${path}' to an 8.3 short name (rc='${_ewp_rc}', output='${_ewp_short}')"
        )
    endif ()
    string(REPLACE "\\" "/" _ewp_short "${_ewp_short}")
    set(${out}
        "${_ewp_short}"
        PARENT_SCOPE)
endfunction ()
