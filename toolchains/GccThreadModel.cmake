# deps-build/toolchains/GccThreadModel.cmake
#
# Pure function: parses the "Thread model: <model>" line from the `gcc -v` output (the banner goes
# to stderr). Used by the configure-time guard of mingw-rd (WindowsMinGWWinLibs.cmake).

function (ep_parse_gcc_thread_model _out_var _gcc_v_text)
    set(_model "")
    if (_gcc_v_text MATCHES "Thread model:[ \t]*([^\r\n]+)")
        set(_model "${CMAKE_MATCH_1}")
    endif ()
    set(${_out_var}
        "${_model}"
        PARENT_SCOPE)
endfunction ()
