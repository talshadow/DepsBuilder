# deps-build/cmake/EpGraph.cmake
#
# Dependency graph and Merkle hash of the third-party recipes. One implementation for configure and
# for offline use (`cmake -P`): it reads only the graph file and the files the graph names, never
# the build tree. include_guard(GLOBAL), no top-level code besides includes.
#
# ep_graph_load(<graph> [ROOT <dir>])      parse once into GLOBAL properties (root default:
# graph/..) ep_graph_platform_record(<out> <id> [VARIANT <v>]) record of a declared platform; with a
# variant that overrides sources, the derived record <id>@<v> ep_graph_source_mode(<out> <rec>
# <var>) effective mode of a source variable: BUILD, SYSTEM or OFF
# ep_graph_check_variant_sources(<out_errors> <platform> <variants> <source_vars> <build_type>
# <json>) violations of a platform's variant_sources ep_graph_local_record(<out> TOOLCHAIN_FILE <f>
# TOOLCHAIN_ID <id> CROSS <b> EP_LTO <b>) record of the current configure; sources are read lazily
# from the GLOBAL properties _EP_RESOLVED_<VAR> (written by ep_lib_source_resolve): absent = OFF,
# AUTO = BUILD ep_graph_node_built(<out> <node> <record>) ep_graph_active_deps(<out> <node>
# <record>) ep_graph_has_edge(<out> <node> <dep>) declared edge, active or not
# ep_graph_manifest(<out> <node> <record> <variant> <sanitizer>) ep_graph_hash(<out> <node> <record>
# <variant> <sanitizer>) ep_graph_closure(<out> <record> ROOTS <ids> [PUBLIC_ONLY])
# ep_file_sha256_lf(<out> <path>)          SHA-256 of the content with CRLF replaced by LF
# ep_graph_check_pins(<out_errors> <nodes>) ep_graph_check_include_order(<nodes_in_include_order>)
# ep_toolchain_closure(<out> <file>) the file and everything it include()s through
# "${CMAKE_CURRENT_LIST_DIR}/x.cmake"

include_guard(GLOBAL)

include("${CMAKE_CURRENT_LIST_DIR}/EpTextScan.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/EpIdentity.cmake")

# ---------------------------------------------------------------------------
# Internal helpers
# ---------------------------------------------------------------------------
function (_epg_regen out)
    set(${out}
        "regenerate: cmake -P deps-build/scripts/ep-graph-generate.cmake"
        PARENT_SCOPE)
endfunction ()

function (_epg_fail msg hint)
    if ("${hint}" STREQUAL "")
        message(FATAL_ERROR "[EpGraph] ${msg}")
    endif ()
    message(FATAL_ERROR "[EpGraph] ${msg}; ${hint}")
endfunction ()

# A value that reaches a TSV line or the manifest must not contain a tab, a line break or ';'.
function (_epg_check_value what value)
    set(_bad FALSE)
    string(FIND "${value}" "\t" _p)
    if (NOT _p EQUAL -1)
        set(_bad TRUE)
    endif ()
    string(FIND "${value}" "\n" _p)
    if (NOT _p EQUAL -1)
        set(_bad TRUE)
    endif ()
    string(FIND "${value}" "\r" _p)
    if (NOT _p EQUAL -1)
        set(_bad TRUE)
    endif ()
    string(FIND "${value}" ";" _p)
    if (NOT _p EQUAL -1)
        set(_bad TRUE)
    endif ()
    if (_bad)
        _epg_regen(_h)
        _epg_fail("${what}: the value contains a tab, a line break or ';'" "${_h}")
    endif ()
endfunction ()

# A graph path is relative to the graph root and must stay inside it.
function (_epg_check_rel_path what path)
    _epg_check_value("${what}" "${path}")
    _epg_regen(_h)
    if ("${path}" STREQUAL "")
        _epg_fail("${what}: empty path" "${_h}")
    endif ()
    string(REPLACE "\\" "/" _p "${path}")
    if ("${_p}" MATCHES "^/" OR "${_p}" MATCHES "^[A-Za-z]:")
        _epg_fail("${what}: absolute path '${path}'" "${_h}")
    endif ()
    cmake_path(SET _n NORMALIZE "${_p}")
    if ("${_n}" MATCHES "^\\.\\.($|/)")
        _epg_fail("${what}: path '${path}' leaves the graph root" "${_h}")
    endif ()
endfunction ()

function (_epg_check_node_id what id)
    _epg_check_value("${what}" "${id}")
    if (NOT "${id}" MATCHES "^([a-z0-9_]+\\.)?[a-z0-9_]+$")
        _epg_regen(_h)
        _epg_fail("${what}: node id '${id}' does not match ^([a-z0-9_]+\\.)?[a-z0-9_]+$" "${_h}")
    endif ()
endfunction ()

# Property prefix of the current graph.
function (_epg_prefix out)
    get_property(_cur GLOBAL PROPERTY _EPG_CURRENT)
    if ("${_cur}" STREQUAL "")
        _epg_fail("no graph loaded" "call ep_graph_load() first")
    endif ()
    set(${out}
        "_EPG_${_cur}_"
        PARENT_SCOPE)
endfunction ()

function (_epg_get out name)
    _epg_prefix(_p)
    get_property(_v GLOBAL PROPERTY "${_p}${name}")
    set(${out}
        "${_v}"
        PARENT_SCOPE)
endfunction ()

function (_epg_put name)
    _epg_prefix(_p)
    set_property(GLOBAL PROPERTY "${_p}${name}" "${ARGN}")
endfunction ()

# JSON array of strings at <keys...> -> list; every element is validated.
function (_epg_json_strings out what json)
    set(_r "")
    string(
        JSON
        _t
        ERROR_VARIABLE
        _e
        TYPE
        "${json}"
        ${ARGN})
    if (_e STREQUAL "NOTFOUND" AND _t STREQUAL "ARRAY")
        string(JSON _n LENGTH "${json}" ${ARGN})
        if (_n GREATER 0)
            math(EXPR _last "${_n} - 1")
            foreach (_i RANGE ${_last})
                string(JSON _v GET "${json}" ${ARGN} ${_i})
                _epg_check_value("${what}" "${_v}")
                list(APPEND _r "${_v}")
            endforeach ()
        endif ()
    elseif (_e STREQUAL "NOTFOUND")
        _epg_regen(_h)
        _epg_fail("${what}: expected an array" "${_h}")
    endif ()
    set(${out}
        "${_r}"
        PARENT_SCOPE)
endfunction ()

# JSON boolean or "ON"/"OFF" string -> ON|OFF.
function (_epg_json_bool out what json)
    ep_json_get("${json}" _v _ok ${ARGN})
    if (NOT _ok)
        _epg_regen(_h)
        _epg_fail("${what}: key is missing" "${_h}")
    endif ()
    string(TOUPPER "${_v}" _v)
    if (_v STREQUAL "TRUE")
        set(_v ON)
    elseif (_v STREQUAL "FALSE")
        set(_v OFF)
    endif ()
    if (NOT _v STREQUAL "ON" AND NOT _v STREQUAL "OFF")
        _epg_regen(_h)
        _epg_fail("${what}: expected a boolean, got '${_v}'" "${_h}")
    endif ()
    set(${out}
        "${_v}"
        PARENT_SCOPE)
endfunction ()

function (_epg_json_string out what json)
    ep_json_get("${json}" _v _ok ${ARGN})
    if (NOT _ok)
        _epg_regen(_h)
        _epg_fail("${what}: key is missing" "${_h}")
    endif ()
    _epg_check_value("${what}" "${_v}")
    set(${out}
        "${_v}"
        PARENT_SCOPE)
endfunction ()

# Absolute path of <rel> under the graph root.
function (_epg_abs out rel)
    _epg_get(_root ROOT)
    file(REAL_PATH "${_root}/${rel}" _a)
    set(${out}
        "${_a}"
        PARENT_SCOPE)
endfunction ()

# Label of a hashed file: the root-relative path, or ext:<basename> outside the root.
function (_epg_label out abs)
    _epg_get(_root ROOT)
    set(_r "${_root}/")
    set(_a "${abs}")
    if (CMAKE_HOST_WIN32)
        string(TOLOWER "${_r}" _r)
        string(TOLOWER "${_a}" _a)
    endif ()
    string(LENGTH "${_r}" _len)
    string(SUBSTRING "${_a}" 0 ${_len} _head)
    if ("${_head}" STREQUAL "${_r}")
        string(SUBSTRING "${abs}" ${_len} -1 _l)
    else ()
        get_filename_component(_n "${abs}" NAME)
        set(_l "ext:${_n}")
    endif ()
    set(${out}
        "${_l}"
        PARENT_SCOPE)
endfunction ()

function (_epg_require_node node)
    _epg_get(_present N_${node}_present)
    if (NOT _present)
        _epg_get(_known NODES)
        string(REPLACE ";" ", " _k "${_known}")
        _epg_fail("unknown node '${node}'; known nodes: ${_k}" "")
    endif ()
endfunction ()

function (_epg_require_record rec)
    _epg_get(_l LR_${rec}_present)
    _epg_get(_d PL_${rec}_present)
    if (NOT _l AND NOT _d)
        _epg_get(_known PLATFORMS)
        string(REPLACE ";" ", " _k "${_known}")
        _epg_fail("unknown platform record '${rec}'; known platforms: ${_k}" "")
    endif ()
endfunction ()

# Record accessors. <field>: toolchain_id | cross | ep_lto | tcfiles | platform
function (_epg_rec out rec field)
    _epg_get(_l LR_${rec}_present)
    if (_l)
        _epg_get(_v LR_${rec}_${field})
    else ()
        _epg_get(_v PL_${rec}_${field})
    endif ()
    set(${out}
        "${_v}"
        PARENT_SCOPE)
endfunction ()

# Mode of a source variable in a record: BUILD, SYSTEM or OFF.
function (_epg_source_mode out rec var)
    _epg_get(_l LR_${rec}_present)
    if (_l)
        get_property(
            _set GLOBAL
            PROPERTY "_EP_RESOLVED_${var}"
            SET)
        if (_set)
            get_property(_m GLOBAL PROPERTY "_EP_RESOLVED_${var}")
        else ()
            set(_m OFF)
        endif ()
        string(TOUPPER "${_m}" _m)
        if (_m STREQUAL "AUTO")
            set(_m BUILD)
        endif ()
    else ()
        _epg_get(_has PL_${rec}_has_${var})
        if (_has)
            _epg_get(_m PL_${rec}_src_${var})
        else ()
            set(_m OFF)
        endif ()
    endif ()
    set(${out}
        "${_m}"
        PARENT_SCOPE)
endfunction ()

# Everything that distinguishes two records, for memoisation keys.
function (_epg_record_fingerprint out rec)
    _epg_rec(_tid ${rec} toolchain_id)
    _epg_rec(_cross ${rec} cross)
    _epg_rec(_lto ${rec} ep_lto)
    _epg_rec(_tc ${rec} tcfiles)
    _epg_rec(_pl ${rec} platform)
    _epg_get(_vars SOURCE_VARS)
    set(_fp "${rec}|${_pl}|${_tid}|${_cross}|${_lto}|${_tc}")
    foreach (_v IN LISTS _vars)
        _epg_source_mode(_m ${rec} ${_v})
        string(APPEND _fp "|${_v}=${_m}")
    endforeach ()
    set(${out}
        "${_fp}"
        PARENT_SCOPE)
endfunction ()

# Condition {"cross": true} / {"all_built": [ids]} stored as <prefix>cross / <prefix>allbuilt.
function (_epg_condition_holds out rec prefix)
    set(_ok TRUE)
    _epg_get(_c ${prefix}cross)
    if (_c)
        _epg_rec(_cross ${rec} cross)
        if (NOT _cross)
            set(_ok FALSE)
        endif ()
    endif ()
    _epg_get(_ab ${prefix}allbuilt)
    foreach (_d IN LISTS _ab)
        ep_graph_node_built(_b ${_d} ${rec})
        if (NOT _b)
            set(_ok FALSE)
        endif ()
    endforeach ()
    set(${out}
        ${_ok}
        PARENT_SCOPE)
endfunction ()

# Parses an optional condition object at <keys...> into <prefix>cross / <prefix>allbuilt.
function (_epg_load_condition what json prefix)
    string(
        JSON
        _t
        ERROR_VARIABLE
        _e
        TYPE
        "${json}"
        ${ARGN})
    _epg_put(${prefix}cross OFF)
    _epg_put(${prefix}allbuilt "")
    if (NOT _e STREQUAL "NOTFOUND")
        return()
    endif ()
    string(JSON _n LENGTH "${json}" ${ARGN})
    if (_n EQUAL 0)
        return()
    endif ()
    math(EXPR _last "${_n} - 1")
    foreach (_i RANGE ${_last})
        string(JSON _k MEMBER "${json}" ${ARGN} ${_i})
        if (_k STREQUAL "cross")
            _epg_json_bool(_b "${what}.cross" "${json}" ${ARGN} cross)
            _epg_put(${prefix}cross ${_b})
        elseif (_k STREQUAL "all_built")
            _epg_json_strings(_ab "${what}.all_built" "${json}" ${ARGN} all_built)
            foreach (_id IN LISTS _ab)
                _epg_check_node_id("${what}.all_built" "${_id}")
            endforeach ()
            _epg_put(${prefix}allbuilt "${_ab}")
        else ()
            _epg_regen(_h)
            _epg_fail("${what}: unknown condition '${_k}' (allowed: cross, all_built)" "${_h}")
        endif ()
    endforeach ()
endfunction ()

# Pin values: the pins file is included inside this function, so nothing leaks to the caller.
function (_epg_load_pins pins_abs names)
    include("${pins_abs}")
    foreach (_n IN LISTS names)
        if (DEFINED ${_n})
            _epg_check_value("pin ${_n}" "${${_n}}")
            _epg_put(PIN_${_n}_set 1)
            _epg_put(PIN_${_n} "${${_n}}")
        else ()
            _epg_put(PIN_${_n}_set 0)
        endif ()
    endforeach ()
endfunction ()

# ---------------------------------------------------------------------------
# ep_graph_load(<graph> [ROOT <dir>])
# ---------------------------------------------------------------------------
function (ep_graph_load graph)
    cmake_parse_arguments(PARSE_ARGV 1 _g "" "ROOT" "")
    _epg_regen(_h)
    if (NOT EXISTS "${graph}")
        _epg_fail("graph file not found: ${graph}" "${_h}")
    endif ()
    file(REAL_PATH "${graph}" _gp)
    if (NOT DEFINED _g_ROOT OR "${_g_ROOT}" STREQUAL "")
        get_filename_component(_gdir "${_gp}" DIRECTORY)
        set(_g_ROOT "${_gdir}/..")
    endif ()
    file(REAL_PATH "${_g_ROOT}" _root)
    string(MD5 _key "${_gp}|${_root}")
    set_property(GLOBAL PROPERTY _EPG_CURRENT "${_key}")
    get_property(_loaded GLOBAL PROPERTY "_EPG_${_key}_LOADED")
    if (_loaded)
        return()
    endif ()

    ep_read_text_lf("${_gp}" _json)
    string(JSON _t ERROR_VARIABLE _e TYPE "${_json}")
    if (NOT _e STREQUAL "NOTFOUND" OR NOT _t STREQUAL "OBJECT")
        _epg_fail("graph file is not valid JSON: ${_gp}: ${_e}" "${_h}")
    endif ()

    _epg_put(ROOT "${_root}")
    _epg_put(PATH "${_gp}")

    ep_json_get("${_json}" _schema _ok schema)
    if (NOT _ok OR NOT "${_schema}" STREQUAL "1")
        _epg_fail("${_gp}: schema must be 1 (got '${_schema}')" "${_h}")
    endif ()

    _epg_json_string(_pins_file "${_gp}: pins_file" "${_json}" pins_file)
    _epg_check_rel_path("${_gp}: pins_file" "${_pins_file}")
    _epg_put(PINS_FILE "${_pins_file}")
    _epg_json_strings(_common "${_gp}: common_files" "${_json}" common_files)
    foreach (_f IN LISTS _common)
        _epg_check_rel_path("${_gp}: common_files" "${_f}")
    endforeach ()
    _epg_put(COMMON_FILES "${_common}")

    # Platforms.
    set(_platforms "")
    string(JSON _pn LENGTH "${_json}" platforms)
    if (_pn GREATER 0)
        math(EXPR _plast "${_pn} - 1")
        foreach (_i RANGE ${_plast})
            string(JSON _id MEMBER "${_json}" platforms ${_i})
            _epg_check_value("${_gp}: platform id" "${_id}")
            string(JSON _pj GET "${_json}" platforms "${_id}")
            set(_w "${_gp}: platform ${_id}")
            _epg_json_string(_tid "${_w}: toolchain_id" "${_pj}" toolchain_id)
            _epg_json_bool(_cross "${_w}: cross" "${_pj}" cross)
            _epg_json_bool(_lto "${_w}: ep_lto" "${_pj}" ep_lto)
            _epg_json_strings(_variants "${_w}: variants" "${_pj}" variants)
            _epg_json_strings(_tcf "${_w}: toolchain_files" "${_pj}" toolchain_files)
            set(_tcabs "")
            foreach (_f IN LISTS _tcf)
                _epg_check_rel_path("${_w}: toolchain_files" "${_f}")
                file(REAL_PATH "${_root}/${_f}" _tca)
                list(APPEND _tcabs "${_tca}")
            endforeach ()
            _epg_put(PL_${_id}_present 1)
            _epg_put(PL_${_id}_platform "${_id}")
            _epg_put(PL_${_id}_toolchain_id "${_tid}")
            _epg_put(PL_${_id}_cross ${_cross})
            _epg_put(PL_${_id}_ep_lto ${_lto})
            _epg_put(PL_${_id}_variants "${_variants}")
            _epg_put(PL_${_id}_tcfiles "${_tcabs}")
            ep_json_get("${_pj}" _bt _okbt build_type)
            _epg_put(PL_${_id}_build_type "${_bt}")
            set(_vsj "")
            ep_json_get("${_pj}" _vst _okvs variant_sources)
            if (_okvs)
                string(JSON _vsj GET "${_pj}" variant_sources)
            endif ()
            _epg_put(PL_${_id}_vs_json "${_vsj}")
            ep_json_get("${_pj}" _tf _okf toolchain_file)
            if (_okf AND NOT "${_tf}" STREQUAL "")
                _epg_check_rel_path("${_w}: toolchain_file" "${_tf}")
            endif ()
            string(JSON _sn LENGTH "${_pj}" sources)
            if (_sn GREATER 0)
                math(EXPR _slast "${_sn} - 1")
                foreach (_k RANGE ${_slast})
                    string(JSON _var MEMBER "${_pj}" sources ${_k})
                    _epg_check_value("${_w}: sources" "${_var}")
                    _epg_json_string(_mode "${_w}: sources.${_var}" "${_pj}" sources "${_var}")
                    _epg_put(PL_${_id}_has_${_var} 1)
                    _epg_put(PL_${_id}_src_${_var} "${_mode}")
                endforeach ()
            endif ()
            list(APPEND _platforms "${_id}")
        endforeach ()
    endif ()
    list(SORT _platforms)
    _epg_put(PLATFORMS "${_platforms}")

    # Nodes.
    set(_nodes "")
    set(_source_vars "")
    set(_pin_names "")
    string(JSON _nn LENGTH "${_json}" nodes)
    if (_nn GREATER 0)
        math(EXPR _nlast "${_nn} - 1")
        foreach (_i RANGE ${_nlast})
            string(JSON _id MEMBER "${_json}" nodes ${_i})
            _epg_check_node_id("${_gp}: nodes" "${_id}")
            string(JSON _nj GET "${_json}" nodes "${_id}")
            set(_w "${_gp}: node ${_id}")
            _epg_json_string(_recipe "${_w}: recipe" "${_nj}" recipe)
            _epg_check_rel_path("${_w}: recipe" "${_recipe}")
            ep_json_get("${_nj}" _sv _oksv source_var)
            if (_oksv)
                _epg_check_value("${_w}: source_var" "${_sv}")
            endif ()
            if (NOT "${_sv}" STREQUAL "")
                list(APPEND _source_vars "${_sv}")
            endif ()
            _epg_json_strings(_files "${_w}: files" "${_nj}" files)
            foreach (_f IN LISTS _files)
                _epg_check_rel_path("${_w}: files" "${_f}")
            endforeach ()
            _epg_json_strings(_pins "${_w}: pins" "${_nj}" pins)
            _epg_json_strings(_sha "${_w}: source_check.sha256" "${_nj}" source_check sha256)
            _epg_json_strings(_commit "${_w}: source_check.commit" "${_nj}" source_check commit)
            list(APPEND _pin_names ${_pins} ${_sha} ${_commit})
            set(_priv OFF)
            ep_json_get("${_nj}" _pv _okp private)
            if (_okp)
                _epg_json_bool(_priv "${_w}: private" "${_nj}" private)
            endif ()
            _epg_put(N_${_id}_present 1)
            _epg_put(N_${_id}_recipe "${_recipe}")
            _epg_put(N_${_id}_source_var "${_sv}")
            _epg_put(N_${_id}_files "${_files}")
            _epg_put(N_${_id}_pins "${_pins}")
            _epg_put(N_${_id}_sha256 "${_sha}")
            _epg_put(N_${_id}_commit "${_commit}")
            _epg_put(N_${_id}_private ${_priv})
            _epg_load_condition("${_w}: only_when" "${_nj}" N_${_id}_ow_ only_when)

            set(_deps "")
            string(JSON _dn LENGTH "${_nj}" deps)
            if (_dn GREATER 0)
                math(EXPR _dlast "${_dn} - 1")
                foreach (_k RANGE ${_dlast})
                    _epg_json_string(_to "${_w}: deps.to" "${_nj}" deps ${_k} to)
                    _epg_check_node_id("${_w}: deps.to" "${_to}")
                    _epg_load_condition("${_w}: deps[${_to}].when" "${_nj}" E_${_id}_${_to}_ deps
                                        ${_k} when)
                    list(APPEND _deps "${_to}")
                endforeach ()
            endif ()
            list(SORT _deps)
            list(REMOVE_DUPLICATES _deps)
            _epg_put(N_${_id}_deps "${_deps}")
            list(APPEND _nodes "${_id}")
        endforeach ()
    endif ()
    list(SORT _nodes)
    list(REMOVE_DUPLICATES _source_vars)
    list(SORT _source_vars)
    _epg_put(NODES "${_nodes}")
    _epg_put(SOURCE_VARS "${_source_vars}")

    # variant_sources of the platforms: validated, then expanded into PL_<id>_vs_<variant>_<VAR>.
    foreach (_id IN LISTS _platforms)
        _epg_get(_vsj PL_${_id}_vs_json)
        if ("${_vsj}" STREQUAL "")
            continue()
        endif ()
        _epg_get(_pvariants PL_${_id}_variants)
        _epg_get(_pbt PL_${_id}_build_type)
        ep_graph_check_variant_sources(_vserr "${_id}" "${_pvariants}" "${_source_vars}" "${_pbt}"
                                       "${_vsj}")
        if (_vserr)
            list(JOIN _vserr "\n  " _vsmsg)
            _epg_fail("${_gp}: variant_sources:\n  ${_vsmsg}" "${_h}")
        endif ()
        set(_vsvariants "")
        string(JSON _vn LENGTH "${_vsj}")
        if (_vn GREATER 0)
            math(EXPR _vlast "${_vn} - 1")
            foreach (_i RANGE ${_vlast})
                string(JSON _vv MEMBER "${_vsj}" ${_i})
                set(_vvars "")
                string(JSON _vvn LENGTH "${_vsj}" "${_vv}")
                if (_vvn GREATER 0)
                    math(EXPR _vvlast "${_vvn} - 1")
                    foreach (_k RANGE ${_vvlast})
                        string(JSON _vvar MEMBER "${_vsj}" "${_vv}" ${_k})
                        string(JSON _vmode GET "${_vsj}" "${_vv}" "${_vvar}")
                        _epg_put(PL_${_id}_vs_${_vv}_${_vvar} "${_vmode}")
                        list(APPEND _vvars "${_vvar}")
                    endforeach ()
                endif ()
                _epg_put(PL_${_id}_vs_${_vv}_vars "${_vvars}")
                list(APPEND _vsvariants "${_vv}")
            endforeach ()
        endif ()
        _epg_put(PL_${_id}_vs_variants "${_vsvariants}")
    endforeach ()

    # Edges must point at known nodes.
    foreach (_id IN LISTS _nodes)
        _epg_get(_deps N_${_id}_deps)
        foreach (_d IN LISTS _deps)
            _epg_get(_present N_${_d}_present)
            if (NOT _present)
                _epg_fail("${_gp}: node ${_id} depends on unknown node '${_d}'" "${_h}")
            endif ()
        endforeach ()
    endforeach ()

    # Pin values.
    list(REMOVE_DUPLICATES _pin_names)
    set(_pins_abs "${_root}/${_pins_file}")
    if (NOT EXISTS "${_pins_abs}")
        _epg_fail("pins file named in the graph not found: ${_pins_abs}" "${_h}")
    endif ()
    _epg_load_pins("${_pins_abs}" "${_pin_names}")

    set_property(GLOBAL PROPERTY "_EPG_${_key}_LOADED" 1)
endfunction ()

# ---------------------------------------------------------------------------
# Records
# ---------------------------------------------------------------------------
function (ep_graph_platform_record out id)
    _epg_get(_present PL_${id}_present)
    if (NOT _present)
        _epg_get(_known PLATFORMS)
        string(REPLACE ";" ", " _k "${_known}")
        _epg_fail("unknown platform '${id}'; known platforms: ${_k}" "")
    endif ()
    set(_variant "")
    if (ARGC GREATER 3 AND "${ARGV2}" STREQUAL "VARIANT")
        set(_variant "${ARGV3}")
    endif ()
    set(_rec "${id}")
    if (NOT "${_variant}" STREQUAL "")
        _epg_get(_vsv PL_${id}_vs_variants)
        if ("${_variant}" IN_LIST _vsv)
            set(_rec "${id}@${_variant}")
            _epg_get(_have PL_${_rec}_present)
            if (NOT _have)
                foreach (
                    _f
                    present
                    platform
                    toolchain_id
                    cross
                    ep_lto
                    variants
                    tcfiles
                    build_type)
                    _epg_get(_fv PL_${id}_${_f})
                    _epg_put(PL_${_rec}_${_f} "${_fv}")
                endforeach ()
                _epg_get(_vars SOURCE_VARS)
                foreach (_v IN LISTS _vars)
                    _epg_source_mode(_m ${id} ${_v})
                    _epg_put(PL_${_rec}_has_${_v} 1)
                    _epg_put(PL_${_rec}_src_${_v} "${_m}")
                endforeach ()
                _epg_get(_ovr PL_${id}_vs_${_variant}_vars)
                foreach (_v IN LISTS _ovr)
                    _epg_get(_m PL_${id}_vs_${_variant}_${_v})
                    _epg_put(PL_${_rec}_has_${_v} 1)
                    _epg_put(PL_${_rec}_src_${_v} "${_m}")
                endforeach ()
            endif ()
        endif ()
    endif ()
    set(${out}
        "${_rec}"
        PARENT_SCOPE)
endfunction ()

# Effective mode of <var> in <rec> (BUILD, SYSTEM or OFF), variant overrides included.
function (ep_graph_source_mode out rec var)
    _epg_source_mode(_m "${rec}" "${var}")
    set(${out}
        "${_m}"
        PARENT_SCOPE)
endfunction ()

# Violations of a platform's variant_sources as a list of messages (empty = valid). Pure.
# <variants>, <source_vars>: lists; <json>: the variant_sources object ("" = none).
function (
    ep_graph_check_variant_sources
    out_errors
    platform
    variants
    source_vars
    build_type
    json)
    set(_errs "")
    string(TOLOWER "${build_type}" _prefix)
    if (NOT "${json}" STREQUAL "")
        string(JSON _t ERROR_VARIABLE _e TYPE "${json}")
        if (NOT _e STREQUAL "NOTFOUND" OR NOT _t STREQUAL "OBJECT")
            list(APPEND _errs "${platform}: variant_sources: must be an object")
            set(json "")
        endif ()
    endif ()
    if (NOT "${json}" STREQUAL "")
        string(JSON _vn LENGTH "${json}")
        if (_vn GREATER 0)
            math(EXPR _vlast "${_vn} - 1")
            foreach (_i RANGE ${_vlast})
                string(JSON _v MEMBER "${json}" ${_i})
                set(_w "${platform}: variant_sources.${_v}")
                if (NOT "${_v}" IN_LIST variants)
                    list(APPEND _errs "${_w}: not a variant of the platform")
                endif ()
                if (NOT "${_v}" MATCHES "^${_prefix}-(asan|tsan|asanqt)$")
                    list(APPEND _errs
                         "${_w}: must be ${_prefix}-asan, ${_prefix}-tsan or ${_prefix}-asanqt")
                endif ()
                string(
                    JSON
                    _vt
                    ERROR_VARIABLE
                    _e
                    TYPE
                    "${json}"
                    "${_v}")
                if (NOT _e STREQUAL "NOTFOUND" OR NOT _vt STREQUAL "OBJECT")
                    list(APPEND _errs "${_w}: must be an object")
                    continue()
                endif ()
                string(JSON _n LENGTH "${json}" "${_v}")
                if (_n GREATER 0)
                    math(EXPR _last "${_n} - 1")
                    foreach (_k RANGE ${_last})
                        string(JSON _var MEMBER "${json}" "${_v}" ${_k})
                        if (NOT "${_var}" IN_LIST source_vars)
                            list(APPEND _errs "${_w}.${_var}: not a source_var of the graph")
                        endif ()
                        string(
                            JSON
                            _mt
                            ERROR_VARIABLE
                            _e
                            TYPE
                            "${json}"
                            "${_v}"
                            "${_var}")
                        string(
                            JSON
                            _m
                            ERROR_VARIABLE
                            _e
                            GET
                            "${json}"
                            "${_v}"
                            "${_var}")
                        if (NOT _mt STREQUAL "STRING" OR NOT "${_m}" MATCHES "^(BUILD|SYSTEM|OFF)$")
                            list(APPEND _errs "${_w}.${_var}: must be BUILD, SYSTEM or OFF")
                        endif ()
                    endforeach ()
                endif ()
            endforeach ()
        endif ()
    endif ()
    set(${out_errors}
        "${_errs}"
        PARENT_SCOPE)
endfunction ()

function (ep_graph_local_record out)
    cmake_policy(PUSH)
    if (POLICY CMP0174)
        cmake_policy(SET CMP0174 NEW)
    endif ()
    cmake_parse_arguments(PARSE_ARGV 1 _l "" "TOOLCHAIN_FILE;TOOLCHAIN_ID;CROSS;EP_LTO" "")
    cmake_policy(POP)
    _epg_check_value("local record: TOOLCHAIN_ID" "${_l_TOOLCHAIN_ID}")
    set(_tc "")
    if (NOT "${_l_TOOLCHAIN_FILE}" STREQUAL "")
        ep_toolchain_closure(_tc "${_l_TOOLCHAIN_FILE}")
    endif ()
    if (_l_CROSS)
        set(_cross ON)
    else ()
        set(_cross OFF)
    endif ()
    if (_l_EP_LTO)
        set(_lto ON)
    else ()
        set(_lto OFF)
    endif ()
    _epg_put(LR_local_present 1)
    _epg_put(LR_local_platform local)
    _epg_put(LR_local_toolchain_id "${_l_TOOLCHAIN_ID}")
    _epg_put(LR_local_cross ${_cross})
    _epg_put(LR_local_ep_lto ${_lto})
    _epg_put(LR_local_tcfiles "${_tc}")
    set(${out}
        local
        PARENT_SCOPE)
endfunction ()

# ---------------------------------------------------------------------------
# Built / active edges
# ---------------------------------------------------------------------------
function (ep_graph_node_built out node rec)
    _epg_require_node("${node}")
    _epg_require_record("${rec}")
    _epg_condition_holds(_ow ${rec} N_${node}_ow_)
    set(_built FALSE)
    if (_ow)
        _epg_get(_sv N_${node}_source_var)
        if ("${_sv}" STREQUAL "")
            set(_built TRUE)
        else ()
            _epg_source_mode(_m ${rec} ${_sv})
            if (_m STREQUAL "BUILD")
                set(_built TRUE)
            endif ()
        endif ()
    endif ()
    set(${out}
        ${_built}
        PARENT_SCOPE)
endfunction ()

function (ep_graph_active_deps out node rec)
    _epg_require_node("${node}")
    _epg_require_record("${rec}")
    _epg_get(_deps N_${node}_deps)
    set(_active "")
    foreach (_d IN LISTS _deps)
        ep_graph_node_built(_b ${_d} ${rec})
        if (NOT _b)
            continue()
        endif ()
        _epg_condition_holds(_w ${rec} E_${node}_${_d}_)
        if (_w)
            list(APPEND _active "${_d}")
        endif ()
    endforeach ()
    set(${out}
        "${_active}"
        PARENT_SCOPE)
endfunction ()

function (ep_graph_has_edge out node dep)
    _epg_require_node("${node}")
    _epg_get(_deps N_${node}_deps)
    if ("${dep}" IN_LIST _deps)
        set(${out}
            TRUE
            PARENT_SCOPE)
    else ()
        set(${out}
            FALSE
            PARENT_SCOPE)
    endif ()
endfunction ()

# ---------------------------------------------------------------------------
# Files
# ---------------------------------------------------------------------------
function (ep_file_sha256_lf out path)
    if (NOT EXISTS "${path}" OR IS_DIRECTORY "${path}")
        _epg_regen(_h)
        _epg_fail("file named in the graph not found: ${path}" "${_h}")
    endif ()
    string(MD5 _k "${path}")
    get_property(
        _set GLOBAL
        PROPERTY "_EPG_FILE_${_k}"
        SET)
    if (_set)
        get_property(_h GLOBAL PROPERTY "_EPG_FILE_${_k}")
    else ()
        ep_read_text_lf("${path}" _text)
        string(SHA256 _h "${_text}")
        set_property(GLOBAL PROPERTY "_EPG_FILE_${_k}" "${_h}")
    endif ()
    set(${out}
        "${_h}"
        PARENT_SCOPE)
endfunction ()

function (ep_toolchain_closure out file)
    if (NOT EXISTS "${file}" OR IS_DIRECTORY "${file}")
        _epg_fail("toolchain file not found: ${file}" "")
    endif ()
    file(REAL_PATH "${file}" _start)
    set(_queue "${_start}")
    set(_seen "")
    while (_queue)
        list(POP_FRONT _queue _cur)
        if (_cur IN_LIST _seen)
            continue()
        endif ()
        list(APPEND _seen "${_cur}")
        get_filename_component(_dir "${_cur}" DIRECTORY)
        ep_read_cmake_lines("${_cur}" _lines)
        ep_blank_comment_lines(_lines _clean)
        ep_normalize_cmake_text(_clean _text)
        string(REGEX MATCHALL "include[ \t]*\\([ \t]*\"\\$\\{CMAKE_CURRENT_LIST_DIR\\}/[^\"]+\""
                     _incs "${_text}")
        foreach (_inc IN LISTS _incs)
            string(REGEX REPLACE "^[^/]*\\}/" "" _rel "${_inc}")
            string(REGEX REPLACE "\"$" "" _rel "${_rel}")
            if (NOT EXISTS "${_dir}/${_rel}")
                _epg_fail("toolchain include not found: ${_dir}/${_rel} (included from ${_cur})" "")
            endif ()
            file(REAL_PATH "${_dir}/${_rel}" _abs)
            list(APPEND _queue "${_abs}")
        endforeach ()
    endwhile ()
    list(SORT _seen)
    set(${out}
        "${_seen}"
        PARENT_SCOPE)
endfunction ()

# ---------------------------------------------------------------------------
# Manifest and hash (D10)
# ---------------------------------------------------------------------------
function (ep_graph_manifest out node rec variant sanitizer)
    _epg_require_node("${node}")
    _epg_require_record("${rec}")
    _epg_check_value("variant" "${variant}")
    _epg_check_value("sanitizer" "${sanitizer}")
    _epg_rec(_pl ${rec} platform)
    _epg_rec(_tid ${rec} toolchain_id)
    _epg_rec(_lto ${rec} ep_lto)
    # A sanitizer leg is built without LTO whatever the platform declares (builder-leg.sh).
    if ("${sanitizer}" MATCHES "^(tsan|asan)$")
        set(_lto OFF)
    endif ()
    _epg_rec(_tc ${rec} tcfiles)
    _epg_get(_common COMMON_FILES)
    _epg_get(_nfiles N_${node}_files)
    _epg_get(_recipe N_${node}_recipe)

    set(_file_lines "")
    set(_abs_files "")
    foreach (_r IN LISTS _common _nfiles _recipe)
        _epg_abs(_a "${_r}")
        list(APPEND _abs_files "${_a}")
    endforeach ()
    list(APPEND _abs_files ${_tc})
    list(REMOVE_DUPLICATES _abs_files)
    foreach (_a IN LISTS _abs_files)
        _epg_label(_label "${_a}")
        ep_file_sha256_lf(_sha "${_a}")
        list(APPEND _file_lines "file=${_label} ${_sha}")
    endforeach ()
    list(REMOVE_DUPLICATES _file_lines)
    list(SORT _file_lines)

    set(_pin_lines "")
    _epg_get(_pins N_${node}_pins)
    foreach (_p IN LISTS _pins)
        _epg_get(_set PIN_${_p}_set)
        if (NOT _set)
            _epg_get(_pf PINS_FILE)
            _epg_fail("pin ${_p} of node ${node} is not defined in ${_pf}" "")
        endif ()
        _epg_get(_val PIN_${_p})
        list(APPEND _pin_lines "pin=${_p}=${_val}")
    endforeach ()
    list(SORT _pin_lines)

    set(_dep_lines "")
    ep_graph_active_deps(_active ${node} ${rec})
    foreach (_d IN LISTS _active)
        ep_graph_hash(_dh ${_d} ${rec} "${variant}" "${sanitizer}")
        list(APPEND _dep_lines "dep=${_d} ${_dh}")
    endforeach ()
    list(SORT _dep_lines)

    set(_lines
        "deps-build-ep-hash 1"
        "node=${node}"
        "platform=${_pl}"
        "toolchain_id=${_tid}"
        "variant=${variant}"
        "sanitizer=${sanitizer}"
        "ep_lto=${_lto}")
    list(APPEND _lines ${_file_lines} ${_pin_lines} ${_dep_lines})
    list(JOIN _lines "\n" _text)
    set(${out}
        "${_text}\n"
        PARENT_SCOPE)
endfunction ()

function (ep_graph_hash out node rec variant sanitizer)
    _epg_require_node("${node}")
    _epg_require_record("${rec}")
    _epg_prefix(_p)
    _epg_record_fingerprint(_fp ${rec})
    string(MD5 _k "${_p}|${_fp}|${variant}|${sanitizer}|${node}")
    get_property(
        _set GLOBAL
        PROPERTY "_EPG_HASH_${_k}"
        SET)
    if (_set)
        get_property(_h GLOBAL PROPERTY "_EPG_HASH_${_k}")
    else ()
        ep_graph_manifest(_m ${node} ${rec} "${variant}" "${sanitizer}")
        string(SHA256 _h "${_m}")
        set_property(GLOBAL PROPERTY "_EPG_HASH_${_k}" "${_h}")
    endif ()
    set(${out}
        "${_h}"
        PARENT_SCOPE)
endfunction ()

# ---------------------------------------------------------------------------
# Closure over active edges from the built roots (D13)
# ---------------------------------------------------------------------------
function (ep_graph_closure out rec)
    cmake_parse_arguments(PARSE_ARGV 2 _c "PUBLIC_ONLY" "" "ROOTS")
    _epg_require_record("${rec}")
    set(_queue "")
    foreach (_r IN LISTS _c_ROOTS)
        _epg_require_node("${_r}")
        ep_graph_node_built(_b ${_r} ${rec})
        if (_b)
            list(APPEND _queue "${_r}")
        endif ()
    endforeach ()
    set(_seen "")
    while (_queue)
        list(POP_FRONT _queue _cur)
        if (_cur IN_LIST _seen)
            continue()
        endif ()
        list(APPEND _seen "${_cur}")
        ep_graph_active_deps(_active ${_cur} ${rec})
        list(APPEND _queue ${_active})
    endwhile ()
    if (_c_PUBLIC_ONLY)
        set(_pub "")
        foreach (_n IN LISTS _seen)
            _epg_get(_priv N_${_n}_private)
            if (NOT _priv)
                list(APPEND _pub "${_n}")
            endif ()
        endforeach ()
        set(_seen "${_pub}")
    endif ()
    list(SORT _seen)
    set(${out}
        "${_seen}"
        PARENT_SCOPE)
endfunction ()

# ---------------------------------------------------------------------------
# Pins and include order
# ---------------------------------------------------------------------------
function (ep_graph_check_pins out_errors nodes)
    set(_errors "")
    foreach (_n IN LISTS nodes)
        _epg_require_node("${_n}")
        _epg_get(_sha N_${_n}_sha256)
        _epg_get(_commit N_${_n}_commit)
        foreach (_p IN LISTS _sha _commit)
            _epg_get(_set PIN_${_p}_set)
            set(_val "")
            if (_set)
                _epg_get(_val PIN_${_p})
            endif ()
            ep_source_pin_status(_st "${_val}" ON)
            if (_st STREQUAL "FAIL")
                list(APPEND _errors "${_n}: ${_p} is missing or TODO")
            endif ()
        endforeach ()
    endforeach ()
    set(${out_errors}
        "${_errors}"
        PARENT_SCOPE)
endfunction ()

# <nodes> is the order in which the recipes are include()d. A node must come after every declared
# dependency that is included at all.
function (ep_graph_check_include_order nodes)
    set(_before "")
    foreach (_n IN LISTS nodes)
        _epg_require_node("${_n}")
        _epg_get(_deps N_${_n}_deps)
        foreach (_d IN LISTS _deps)
            if (_d IN_LIST nodes AND NOT _d IN_LIST _before)
                _epg_fail("include order violates graph: ${_n} before ${_d}"
                          "reorder include() in ExternalDeps.cmake per the graph")
            endif ()
        endforeach ()
        list(APPEND _before "${_n}")
    endforeach ()
endfunction ()
