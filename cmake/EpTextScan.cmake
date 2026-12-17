# deps-build/cmake/EpTextScan.cmake
#
# Shared text helpers for scripts that read CMake and JSON text without configuring: guard tests
# (cmake -P), the build-metrics writer and the graph tooling. Pure functions, no side effects, safe
# under `cmake -P`.
#
# ep_read_text_lf(<path> <out>)             file(READ) with CRLF normalised to LF
# ep_read_cmake_lines(<path> <out>)         file as a list of lines (index = line number - 1)
# ep_blank_comment_lines(<in_var> <out>)    blank comment lines, keep the list length
# ep_normalize_cmake_text(<lines_var> <out>) join lines into one text, collapse blanks
# ep_scan_cmake_calls(<lines_var> <name_regex> <out_calls> <out_lines>) ep_json_get(<json> <out_val>
# <out_ok> <keys...>) ep_json_string(<out> <value>)             quoted JSON string literal

include_guard(GLOBAL)

# Reads <path> into <out> with CRLF replaced by LF.
function (ep_read_text_lf path out)
    file(READ "${path}" _t)
    string(REGEX REPLACE "\r\n" "\n" _t "${_t}")
    set(${out}
        "${_t}"
        PARENT_SCOPE)
endfunction ()

# Reads a file into a list of lines. The escape order is mandatory: backslashes first (so the next
# steps do not corrupt them), then ';' (so text with a semicolon does not split into extra list
# elements), and only then the split on '\n'. Not file(STRINGS): it does not escape ';', which
# breaks the "list index = line number - 1" invariant that every line number in messages relies on.
function (ep_read_cmake_lines path out)
    ep_read_text_lf("${path}" _t)
    string(REPLACE "\\" "\\\\" _t "${_t}")
    string(REPLACE ";" "\\;" _t "${_t}")
    string(REPLACE "\n" ";" _t "${_t}")
    set(${out}
        "${_t}"
        PARENT_SCOPE)
endfunction ()

# Comment lines are BLANKED (they become empty elements), not removed, so the list length and the
# index = line number - 1 mapping survive for the remaining blocks. `list(APPEND _result "")` on an
# EMPTY `_result` is a no-op (CMake does not distinguish "list is empty" from "an empty element was
# added"), so leading comment lines used to vanish. The sentinel makes `_result` non-empty before
# the first APPEND, and `list(POP_FRONT)` removes it after the loop.
function (ep_blank_comment_lines in_list_var out)
    set(_result "__ep_sentinel__")
    foreach (_line IN LISTS ${in_list_var})
        string(STRIP "${_line}" _stripped)
        if (_stripped MATCHES "^#")
            list(APPEND _result "")
        else ()
            list(APPEND _result "${_line}")
        endif ()
    endforeach ()
    list(POP_FRONT _result)
    set(${out}
        "${_result}"
        PARENT_SCOPE)
endfunction ()

# Joins a list of lines into one text with single blanks instead of tabs and blank runs. The only
# way to check multi-line calls that cmake-format (line_width 100) is guaranteed to split.
function (ep_normalize_cmake_text lines_var out)
    list(JOIN ${lines_var} " " _joined)
    string(REGEX REPLACE "[ \t]+" " " _norm "${_joined}")
    set(${out}
        "${_norm}"
        PARENT_SCOPE)
endfunction ()

# Finds every call whose name matches <name_regex> at the start of a line (comments must already be
# blanked). For each call it returns the text between the opening '(' and the matching ')' across
# line boundaries (parentheses inside double quotes are not counted), normalised like
# ep_normalize_cmake_text, in <out_calls>, and the 1-based line where the call starts in
# <out_lines>. Semicolons inside call texts are escaped as "\;", so foreach(IN LISTS) restores them.
function (ep_scan_cmake_calls lines_var name_regex out_calls out_lines)
    set(_calls "")
    set(_starts "")
    set(_idx 0)
    set(_open FALSE)
    set(_depth 0)
    set(_in_quote FALSE)
    set(_body "")
    set(_start 0)
    foreach (_line IN LISTS ${lines_var})
        math(EXPR _idx "${_idx} + 1")
        set(_rest "${_line}")
        if (NOT _open)
            if (NOT _rest MATCHES "^[ \t]*(${name_regex})[ \t]*\\(")
                continue()
            endif ()
            string(FIND "${_rest}" "(" _p)
            math(EXPR _p "${_p} + 1")
            string(SUBSTRING "${_rest}" ${_p} -1 _rest)
            set(_open TRUE)
            set(_depth 1)
            set(_in_quote FALSE)
            set(_body "")
            set(_start ${_idx})
        endif ()
        string(LENGTH "${_rest}" _len)
        set(_i 0)
        set(_closed FALSE)
        while (_i LESS _len)
            string(SUBSTRING "${_rest}" ${_i} 1 _c)
            if (_in_quote)
                if (_c STREQUAL "\\")
                    math(EXPR _i "${_i} + 1")
                elseif (_c STREQUAL "\"")
                    set(_in_quote FALSE)
                endif ()
            elseif (_c STREQUAL "\"")
                set(_in_quote TRUE)
            elseif (_c STREQUAL "(")
                math(EXPR _depth "${_depth} + 1")
            elseif (_c STREQUAL ")")
                math(EXPR _depth "${_depth} - 1")
                if (_depth EQUAL 0)
                    set(_closed TRUE)
                    break()
                endif ()
            endif ()
            math(EXPR _i "${_i} + 1")
        endwhile ()
        if (_closed)
            string(SUBSTRING "${_rest}" 0 ${_i} _piece)
        else ()
            set(_piece "${_rest}")
        endif ()
        string(REPLACE ";" "\\;" _piece "${_piece}")
        list(APPEND _body "${_piece}")
        if (_closed)
            ep_normalize_cmake_text(_body _text)
            string(STRIP "${_text}" _text)
            string(REPLACE ";" "\\;" _text "${_text}")
            list(APPEND _calls "${_text}")
            list(APPEND _starts ${_start})
            set(_open FALSE)
        endif ()
    endforeach ()
    if (_open)
        message(
            FATAL_ERROR
                "[EpTextScan] ep_scan_cmake_calls: unbalanced parentheses in the call starting at line ${_start} (name regex '${name_regex}')"
        )
    endif ()
    set(${out_calls}
        "${_calls}"
        PARENT_SCOPE)
    set(${out_lines}
        "${_starts}"
        PARENT_SCOPE)
endfunction ()

# string(JSON GET) with ERROR_VARIABLE: when the key exists out_ok=TRUE and out_val=value, otherwise
# out_ok=FALSE and out_val="" (no parser abort).
function (ep_json_get json out_val out_ok)
    string(
        JSON
        _v
        ERROR_VARIABLE
        _e
        GET
        "${json}"
        ${ARGN})
    if (_e STREQUAL "NOTFOUND")
        set(${out_ok}
            TRUE
            PARENT_SCOPE)
        set(${out_val}
            "${_v}"
            PARENT_SCOPE)
    else ()
        set(${out_ok}
            FALSE
            PARENT_SCOPE)
        set(${out_val}
            ""
            PARENT_SCOPE)
    endif ()
endfunction ()

# JSON string literal: escapes \, ", \n, \r, \t and wraps the value in double quotes.
function (ep_json_string out value)
    string(REPLACE "\\" "\\\\" _v "${value}")
    string(REPLACE "\"" "\\\"" _v "${_v}")
    string(REPLACE "\n" "\\n" _v "${_v}")
    string(REPLACE "\r" "\\r" _v "${_v}")
    string(REPLACE "\t" "\\t" _v "${_v}")
    set(${out}
        "\"${_v}\""
        PARENT_SCOPE)
endfunction ()
