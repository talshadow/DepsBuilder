# deps-build/scripts/ep-hash.cmake
#
# Offline CLI over deps-build/cmake/EpGraph.cmake: hashes, closures and pin checks without a
# configure. Writes one result file (OUT) at the end and nothing to stdout.
#
# cmake -DGRAPH=<ep-graph.json> -DPLATFORM=<id> -DVARIANT=<v> (-DPROFILE=<file> | -DNODES=a;b)
# [-DPUBLIC=ON] [-DMODE=hash|closure|verify-pins|leg] [-DEXPLAIN=<node>] [-DEP_GRAPH_ROOT=<dir>]
# -DOUT=<file> -P deps-build/scripts/ep-hash.cmake
#
# MODE=hash (default)  OUT lines "<id>\t<hash>\t<0|1>" (1 = private node), sorted MODE=closure OUT
# lines "<id>\t<0|1>", sorted MODE=verify-pins     fails with every problem listed, or OUT = the ids
# of the checked nodes MODE=leg            needs neither PROFILE nor NODES; OUT = sorted lines
# "<key>\t<value>" for toolchain_id, toolchain_file (empty = none), ep_lto (true|false), build_type,
# sanitizer, and "source\t<VAR>\t<mode>\t<0|1>" (mode with the variant overrides applied, 1 =
# private) for every source variable of the graph EXPLAIN=<node>       OUT = the hash manifest of
# that node PUBLIC=ON private nodes are left out of the closure; asking for one by name (NODES,
# EXPLAIN) fails EP_GRAPH_ROOT root of the paths named in the graph (default: <directory of
# GRAPH>/..)
#
# Relative paths are resolved from the working directory. PROFILE selects the roots from the profile
# JSON {"schema": 1, "profile": <name>, "roots": [...], "platforms": [...]}.

cmake_minimum_required(VERSION 3.28)

include("${CMAKE_CURRENT_LIST_DIR}/../cmake/EpGraph.cmake")

set(_EH_ID_RE "^([a-z0-9_]+\\.)?[a-z0-9_]+$")

function (_eh_fail msg)
    message(FATAL_ERROR "[ep-hash] ${msg}")
endfunction ()

# A value must not contain a tab, a line break or ';'.
function (_eh_check_plain what value)
    foreach (_c "\t" "\n" "\r" ";")
        string(FIND "${value}" "${_c}" _p)
        if (NOT _p EQUAL -1)
            _eh_fail("${what}: the value contains a tab, a line break or ';'")
        endif ()
    endforeach ()
endfunction ()

function (_eh_abs out path)
    cmake_path(
        ABSOLUTE_PATH
        path
        BASE_DIRECTORY
        "${CMAKE_CURRENT_SOURCE_DIR}"
        NORMALIZE
        OUTPUT_VARIABLE
        _a)
    set(${out}
        "${_a}"
        PARENT_SCOPE)
endfunction ()

# ---------------------------------------------------------------------------
# Parameters
# ---------------------------------------------------------------------------
foreach (_req GRAPH PLATFORM VARIANT OUT)
    if (NOT DEFINED ${_req} OR "${${_req}}" STREQUAL "")
        _eh_fail("required parameter -D${_req}=... is missing or empty")
    endif ()
endforeach ()
foreach (
    _p
    GRAPH
    PLATFORM
    VARIANT
    OUT
    PROFILE
    EXPLAIN
    MODE
    EP_GRAPH_ROOT)
    if (DEFINED ${_p})
        _eh_check_plain("${_p}" "${${_p}}")
    endif ()
endforeach ()

if (NOT DEFINED MODE OR "${MODE}" STREQUAL "")
    set(MODE hash)
endif ()
if (NOT MODE MATCHES "^(hash|closure|verify-pins|leg)$")
    _eh_fail("MODE '${MODE}' must be hash, closure, verify-pins or leg")
endif ()

set(_has_profile FALSE)
set(_has_nodes FALSE)
if (DEFINED PROFILE AND NOT "${PROFILE}" STREQUAL "")
    set(_has_profile TRUE)
endif ()
if (DEFINED NODES AND NOT "${NODES}" STREQUAL "")
    set(_has_nodes TRUE)
endif ()
if (MODE STREQUAL "leg")
    if (_has_profile OR _has_nodes)
        _eh_fail("MODE=leg takes neither PROFILE nor NODES")
    endif ()
else ()
    if (_has_profile AND _has_nodes)
        _eh_fail("exactly one of PROFILE and NODES is allowed, got both")
    endif ()
    if (NOT _has_profile AND NOT _has_nodes)
        _eh_fail("exactly one of PROFILE and NODES is required, got neither")
    endif ()
endif ()

if (_has_nodes)
    foreach (_n IN LISTS NODES)
        _eh_check_plain("NODES" "${_n}")
        if (NOT "${_n}" MATCHES "${_EH_ID_RE}")
            _eh_fail("NODES: '${_n}' does not match ${_EH_ID_RE}")
        endif ()
    endforeach ()
endif ()
if (DEFINED EXPLAIN
    AND NOT "${EXPLAIN}" STREQUAL ""
    AND NOT "${EXPLAIN}" MATCHES "${_EH_ID_RE}")
    _eh_fail("EXPLAIN: '${EXPLAIN}' does not match ${_EH_ID_RE}")
endif ()

_eh_abs(_graph_abs "${GRAPH}")
_eh_abs(_out_abs "${OUT}")
set(_root_arg "")
if (DEFINED EP_GRAPH_ROOT AND NOT "${EP_GRAPH_ROOT}" STREQUAL "")
    _eh_abs(_root_abs "${EP_GRAPH_ROOT}")
    set(_root_arg ROOT "${_root_abs}")
endif ()
if (NOT EXISTS "${_graph_abs}")
    _eh_fail("GRAPH: file not found: ${_graph_abs}")
endif ()
get_filename_component(_graph_dir "${_graph_abs}" DIRECTORY)
if ("${_root_arg}" STREQUAL "")
    _eh_abs(_root_abs "${_graph_dir}/..")
endif ()

# ---------------------------------------------------------------------------
# Graph, platform, variant
# ---------------------------------------------------------------------------
ep_graph_load("${_graph_abs}" ${_root_arg})
ep_read_text_lf("${_graph_abs}" _graph_json)

ep_graph_platform_record(_rec "${PLATFORM}" VARIANT "${VARIANT}")
set(_variants "")
string(JSON _vn LENGTH "${_graph_json}" platforms "${PLATFORM}" variants)
if (_vn GREATER 0)
    math(EXPR _vl "${_vn} - 1")
    foreach (_i RANGE ${_vl})
        string(
            JSON
            _v
            GET
            "${_graph_json}"
            platforms
            "${PLATFORM}"
            variants
            ${_i})
        list(APPEND _variants "${_v}")
    endforeach ()
endif ()
if (NOT "${VARIANT}" IN_LIST _variants)
    string(REPLACE ";" ", " _vtext "${_variants}")
    _eh_fail("VARIANT '${VARIANT}' is not a variant of platform ${PLATFORM} (allowed: ${_vtext})")
endif ()
ep_variant_sanitizer(_sanitizer "${VARIANT}")

# OUT must not overwrite the graph, a recipe or the profile.
set(_protected "${_graph_abs}")
if (_has_profile)
    _eh_abs(_profile_abs "${PROFILE}")
    list(APPEND _protected "${_profile_abs}")
endif ()
string(JSON _nn LENGTH "${_graph_json}" nodes)
set(_all_nodes "")
if (_nn GREATER 0)
    math(EXPR _nl "${_nn} - 1")
    foreach (_i RANGE ${_nl})
        string(JSON _id MEMBER "${_graph_json}" nodes ${_i})
        list(APPEND _all_nodes "${_id}")
        string(
            JSON
            _recipe
            GET
            "${_graph_json}"
            nodes
            "${_id}"
            recipe)
        _eh_abs(_recipe_abs "${_root_abs}/${_recipe}")
        list(APPEND _protected "${_recipe_abs}")
    endforeach ()
endif ()
foreach (_pp IN LISTS _protected)
    if ("${_out_abs}" STREQUAL "${_pp}")
        _eh_fail("OUT '${OUT}' is the same file as an input (${_pp}); refusing to overwrite it")
    endif ()
endforeach ()
get_filename_component(_out_dir "${_out_abs}" DIRECTORY)
if (NOT IS_DIRECTORY "${_out_dir}")
    _eh_fail("OUT: directory does not exist: ${_out_dir}")
endif ()

# Private nodes asked for by name.
function (_eh_is_private out id)
    set(_p 0)
    string(
        JSON
        _t
        ERROR_VARIABLE
        _e
        TYPE
        "${_graph_json}"
        nodes
        "${id}"
        private)
    if (_e STREQUAL "NOTFOUND")
        string(
            JSON
            _v
            GET
            "${_graph_json}"
            nodes
            "${id}"
            private)
        if (_v)
            set(_p 1)
        endif ()
    endif ()
    set(${out}
        ${_p}
        PARENT_SCOPE)
endfunction ()

# ---------------------------------------------------------------------------
# MODE=leg: the effective configuration of one platform/variant, no closure
# ---------------------------------------------------------------------------
if (MODE STREQUAL "leg")
    string(
        JSON
        _toolchain_id
        GET
        "${_graph_json}"
        platforms
        "${PLATFORM}"
        toolchain_id)
    string(
        JSON
        _toolchain_file
        ERROR_VARIABLE
        _e
        GET
        "${_graph_json}"
        platforms
        "${PLATFORM}"
        toolchain_file)
    if (NOT _e STREQUAL "NOTFOUND" OR "${_toolchain_file}" STREQUAL "NULL")
        set(_toolchain_file "")
    endif ()
    string(
        JSON
        _lto
        GET
        "${_graph_json}"
        platforms
        "${PLATFORM}"
        ep_lto)
    # A sanitizer leg is built without LTO whatever the platform says (builder-leg.sh).
    if (_lto AND NOT "${_sanitizer}" MATCHES "^(tsan|asan)$")
        set(_lto true)
    else ()
        set(_lto false)
    endif ()
    string(
        JSON
        _build_type
        GET
        "${_graph_json}"
        platforms
        "${PLATFORM}"
        build_type)
    set(_lines "toolchain_id\t${_toolchain_id}" "toolchain_file\t${_toolchain_file}"
               "ep_lto\t${_lto}" "build_type\t${_build_type}" "sanitizer\t${_sanitizer}")
    # A source variable is private when any node that uses it is private.
    set(_svars "")
    foreach (_n IN LISTS _all_nodes)
        string(
            JSON
            _sv
            GET
            "${_graph_json}"
            nodes
            "${_n}"
            source_var)
        _eh_is_private(_priv "${_n}")
        if (NOT "${_sv}" IN_LIST _svars)
            list(APPEND _svars "${_sv}")
            set(_priv_${_sv} 0)
        endif ()
        if (_priv)
            set(_priv_${_sv} 1)
        endif ()
    endforeach ()
    foreach (_sv IN LISTS _svars)
        ep_graph_source_mode(_mode "${_rec}" "${_sv}")
        list(APPEND _lines "source\t${_sv}\t${_mode}\t${_priv_${_sv}}")
    endforeach ()
    list(SORT _lines)
    list(JOIN _lines "\n" _text)
    file(WRITE "${_out_abs}" "${_text}\n")
    return()
endif ()

# ---------------------------------------------------------------------------
# Roots
# ---------------------------------------------------------------------------
if (_has_profile)
    if (NOT EXISTS "${_profile_abs}")
        _eh_fail("PROFILE: file not found: ${_profile_abs}")
    endif ()
    ep_read_text_lf("${_profile_abs}" _pj)
    string(JSON _pt ERROR_VARIABLE _pe TYPE "${_pj}")
    if (NOT _pe STREQUAL "NOTFOUND" OR NOT _pt STREQUAL "OBJECT")
        _eh_fail("PROFILE: not a JSON object: ${_profile_abs}")
    endif ()
    ep_json_get("${_pj}" _pschema _ok schema)
    if (NOT _ok OR NOT "${_pschema}" STREQUAL "1")
        _eh_fail("PROFILE ${_profile_abs}: schema must be 1")
    endif ()
    ep_json_get("${_pj}" _pname _ok profile)
    if (NOT _ok OR "${_pname}" STREQUAL "")
        _eh_fail("PROFILE ${_profile_abs}: profile name is missing")
    endif ()
    foreach (_key roots platforms)
        string(
            JSON
            _t
            ERROR_VARIABLE
            _e
            TYPE
            "${_pj}"
            ${_key})
        if (NOT _e STREQUAL "NOTFOUND" OR NOT _t STREQUAL "ARRAY")
            _eh_fail("PROFILE ${_profile_abs}: ${_key} must be an array")
        endif ()
    endforeach ()
    set(_prof_platforms "")
    string(JSON _n LENGTH "${_pj}" platforms)
    if (_n GREATER 0)
        math(EXPR _l "${_n} - 1")
        foreach (_i RANGE ${_l})
            string(JSON _v GET "${_pj}" platforms ${_i})
            list(APPEND _prof_platforms "${_v}")
        endforeach ()
    endif ()
    if (NOT "${PLATFORM}" IN_LIST _prof_platforms)
        string(REPLACE ";" ", " _ptext "${_prof_platforms}")
        _eh_fail(
            "PLATFORM '${PLATFORM}' is not in the platforms of profile '${_pname}' (${_ptext})")
    endif ()
    set(_roots "")
    string(JSON _n LENGTH "${_pj}" roots)
    if (_n GREATER 0)
        math(EXPR _l "${_n} - 1")
        foreach (_i RANGE ${_l})
            string(JSON _v GET "${_pj}" roots ${_i})
            if (NOT "${_v}" IN_LIST _all_nodes)
                _eh_fail("profile '${_pname}': unknown root '${_v}'")
            endif ()
            list(APPEND _roots "${_v}")
        endforeach ()
    endif ()
else ()
    set(_roots "${NODES}")
endif ()

if (PUBLIC)
    set(_explicit "")
    if (_has_nodes)
        list(APPEND _explicit ${_roots})
    endif ()
    if (DEFINED EXPLAIN AND NOT "${EXPLAIN}" STREQUAL "")
        list(APPEND _explicit "${EXPLAIN}")
    endif ()
    foreach (_n IN LISTS _explicit)
        if (NOT "${_n}" IN_LIST _all_nodes)
            continue()
        endif ()
        _eh_is_private(_priv "${_n}")
        if (_priv)
            _eh_fail("refusing to export private node ${_n}; drop the node or PUBLIC=OFF")
        endif ()
    endforeach ()
endif ()

if (PUBLIC)
    ep_graph_closure(_closure ${_rec} ROOTS ${_roots} PUBLIC_ONLY)
else ()
    ep_graph_closure(_closure ${_rec} ROOTS ${_roots})
endif ()

# ---------------------------------------------------------------------------
# Result
# ---------------------------------------------------------------------------
set(_lines "")
if (DEFINED EXPLAIN AND NOT "${EXPLAIN}" STREQUAL "")
    ep_graph_manifest(_manifest "${EXPLAIN}" ${_rec} "${VARIANT}" "${_sanitizer}")
    set(_text "${_manifest}")
elseif (MODE STREQUAL "verify-pins")
    ep_graph_check_pins(_errors "${_closure}")
    if (_errors)
        list(JOIN _errors "\n  " _etext)
        _eh_fail("pin check failed on ${PLATFORM}:\n  ${_etext}")
    endif ()
    foreach (_n IN LISTS _closure)
        list(APPEND _lines "${_n}")
    endforeach ()
    list(JOIN _lines "\n" _text)
    if (_lines)
        string(APPEND _text "\n")
    endif ()
else ()
    foreach (_n IN LISTS _closure)
        _eh_is_private(_priv "${_n}")
        if (MODE STREQUAL "closure")
            list(APPEND _lines "${_n}\t${_priv}")
        else ()
            ep_graph_hash(_h "${_n}" ${_rec} "${VARIANT}" "${_sanitizer}")
            list(APPEND _lines "${_n}\t${_h}\t${_priv}")
        endif ()
    endforeach ()
    list(SORT _lines)
    list(JOIN _lines "\n" _text)
    if (_lines)
        string(APPEND _text "\n")
    endif ()
endif ()
file(WRITE "${_out_abs}" "${_text}")
