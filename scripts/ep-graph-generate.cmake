# deps-build/scripts/ep-graph-generate.cmake
#
# Generates deps-build/graph/ep-graph.json from the recipe text, the hand-written overlay
# graph/ep-graph.meta.json and platforms/*.json. Runs under `cmake -P`, needs nothing but CMake and
# never configures a project.
#
# cmake -P deps-build/scripts/ep-graph-generate.cmake            write graph/ep-graph.json cmake
# -DCHECK=ON -P deps-build/scripts/ep-graph-generate.cmake compare with the committed file
#
# -DDEPS_BUILD_DIR=<dir> selects the root (default: the directory above this script). Paths in the
# graph are relative to that root.
#
# What is scanned, per recipe file in recipe_dirs (comment lines are blanked first): - anchors:
# ExternalProject_Add(<id>_ep ...), _qt_host_module_ep(<m> ...) (node <m>_host),
# _qt_addon_module_ep(<m> ...) (node <m>, implicit edge to qtbase). The bodies of the two Qt helper
# functions are not scanned for anchors; their call sites are the anchors. - edges:
# _ep_collect_deps(<var> FOR <node> <x>_ep ...) and the DEPENDS words of the Qt helpers. -
# source_var: ep_lib_source_resolve(<LIB> ...) gives <LIB>_SOURCE. - files:
# ${CMAKE_CURRENT_LIST_DIR}/... and ${DEPS_BUILD_DIR}/... references (+ the harden patch for a
# recipe that calls ep_harden_asan_dynamicbase_command). - pins: ${VAR} references defined by set()
# in Versions.cmake, plus the pin names passed to ep_source_hash_args / ep_verify_git_commit_step.
# Rules (generation and CHECK): every DEPENDS argument of ExternalProject_Add and every dependency
# argument of ExternalProject_Add_StepDependencies is a variable produced by _ep_collect_deps; the
# include order in ExternalDeps.cmake is topological; the graph is acyclic; the overlay has only
# when, flag, only_when, private and recipe_dirs; platforms declare BUILD, SYSTEM or OFF for every
# source_var.

cmake_minimum_required(VERSION 3.28)

if (NOT DEFINED DEPS_BUILD_DIR OR "${DEPS_BUILD_DIR}" STREQUAL "")
    set(DEPS_BUILD_DIR "${CMAKE_CURRENT_LIST_DIR}/..")
endif ()
file(REAL_PATH "${DEPS_BUILD_DIR}" GEN_ROOT)

include("${CMAKE_CURRENT_LIST_DIR}/../cmake/EpTextScan.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/../cmake/EpGraph.cmake")

set(GEN_REGEN "regenerate: cmake -P deps-build/scripts/ep-graph-generate.cmake")
set(GEN_OVERLAY "graph/ep-graph.meta.json")
set(GEN_OUTPUT "graph/ep-graph.json")
set(GEN_PINS_FILE "cmake/Versions.cmake")
# EpIdentity.cmake holds the sanitizer flag literals, ClangClAsanRuntime.cmake the clang-cl runtime
# link items, EpWindowsPath.cmake the 8.3 path conversion run by every configure, and the
# annotations header is force-included into EPs under llvm-mingw: all are under the hash of every
# node.
set(GEN_COMMON_FILES
    "cmake/Common.cmake" "cmake/EpDiscriminators.cmake" "cmake/EpIdentity.cmake"
    "cmake/ClangClAsanRuntime.cmake" "cmake/EpWindowsPath.cmake"
    "cmake/LibcxxAsanContainerAnnotations.hpp")
set(GEN_HARDEN_PATCH "patches/windows/harden_asan_dynamicbase.cmake")

function (gen_fail msg)
    message(FATAL_ERROR "[ep-graph-generate] ${msg}")
endfunction ()

# Data store: GLOBAL properties GEN_<name>.
function (_gen_put name)
    set_property(GLOBAL PROPERTY "GEN_${name}" "${ARGN}")
endfunction ()

function (_gen_get out name)
    get_property(_v GLOBAL PROPERTY "GEN_${name}")
    set(${out}
        "${_v}"
        PARENT_SCOPE)
endfunction ()

function (_gen_append name)
    get_property(_v GLOBAL PROPERTY "GEN_${name}")
    list(APPEND _v ${ARGN})
    set_property(GLOBAL PROPERTY "GEN_${name}" "${_v}")
endfunction ()

# ---------------------------------------------------------------------------
# Text helpers
# ---------------------------------------------------------------------------

# Call text -> list of plain tokens: quoted strings become Q, brackets and backslashes are neutral.
function (_gen_tokens out text)
    string(REPLACE "[" "_" _t "${text}")
    string(REPLACE "]" "_" _t "${_t}")
    string(REPLACE "\\" "/" _t "${_t}")
    string(REPLACE ";" "," _t "${_t}")
    string(REGEX REPLACE "\"[^\"]*\"" "Q" _t "${_t}")
    string(REPLACE " " ";" _t "${_t}")
    set(${out}
        "${_t}"
        PARENT_SCOPE)
endfunction ()

# <x>_ep -> <x>, anything else -> empty.
function (_gen_target_stem out target)
    if ("${target}" MATCHES "^([a-z0-9_]+)_ep$")
        set(${out}
            "${CMAKE_MATCH_1}"
            PARENT_SCOPE)
    else ()
        set(${out}
            ""
            PARENT_SCOPE)
    endif ()
endfunction ()

# Lines of a recipe: comments blanked. Blanked copy without the bodies of the two Qt helpers.
function (_gen_load_recipe rel out_clean out_anchor_lines)
    ep_read_text_lf("${GEN_ROOT}/${rel}" _t)
    string(REGEX MATCHALL "\n" _nl "${_t}")
    list(LENGTH _nl _nn)
    math(EXPR _expect "${_nn} + 1")
    ep_read_cmake_lines("${GEN_ROOT}/${rel}" _raw)
    list(LENGTH _raw _have)
    if (NOT _have EQUAL _expect)
        gen_fail(
            "${rel}: the line split is off (${_have} lines, expected ${_expect}); an unbalanced '[' in the file breaks the list-based scan"
        )
    endif ()
    ep_blank_comment_lines(_raw _clean)

    set(_anchor "__gen_sentinel__")
    set(_in_body FALSE)
    foreach (_ln IN LISTS _clean)
        if (_in_body)
            list(APPEND _anchor "")
            if ("${_ln}" MATCHES "^[ \t]*endfunction[ \t]*\\(")
                set(_in_body FALSE)
            endif ()
        elseif ("${_ln}" MATCHES "^[ \t]*function[ \t]*\\([ \t]*_qt_(host|addon)_module_ep[ \t)]")
            set(_in_body TRUE)
            list(APPEND _anchor "")
        else ()
            list(APPEND _anchor "${_ln}")
        endif ()
    endforeach ()
    list(POP_FRONT _anchor)
    set(${out_clean}
        "${_clean}"
        PARENT_SCOPE)
    set(${out_anchor_lines}
        "${_anchor}"
        PARENT_SCOPE)
endfunction ()

# ---------------------------------------------------------------------------
# JSON reading helpers (overlay and platforms)
# ---------------------------------------------------------------------------
function (_gen_json_type out json)
    string(
        JSON
        _t
        ERROR_VARIABLE
        _e
        TYPE
        "${json}"
        ${ARGN})
    if (_e STREQUAL "NOTFOUND")
        set(${out}
            "${_t}"
            PARENT_SCOPE)
    else ()
        set(${out}
            "MISSING"
            PARENT_SCOPE)
    endif ()
endfunction ()

# Members of an object into <out>; reports unknown members against <allowed>.
function (_gen_json_members out where json allowed)
    set(_m "")
    _gen_json_type(_t "${json}" ${ARGN})
    if (NOT _t STREQUAL "OBJECT")
        gen_fail("${where}: expected an object")
    endif ()
    string(JSON _n LENGTH "${json}" ${ARGN})
    if (_n GREATER 0)
        math(EXPR _last "${_n} - 1")
        foreach (_i RANGE ${_last})
            string(JSON _k MEMBER "${json}" ${ARGN} ${_i})
            if (NOT _k IN_LIST allowed)
                string(REPLACE ";" ", " _al "${allowed}")
                gen_fail("${where}: unknown key '${_k}' (allowed: ${_al})")
            endif ()
            list(APPEND _m "${_k}")
        endforeach ()
    endif ()
    set(${out}
        "${_m}"
        PARENT_SCOPE)
endfunction ()

function (_gen_json_str_array out where json)
    set(_r "")
    _gen_json_type(_t "${json}" ${ARGN})
    if (NOT _t STREQUAL "ARRAY")
        gen_fail("${where}: expected an array of strings")
    endif ()
    string(JSON _n LENGTH "${json}" ${ARGN})
    if (_n GREATER 0)
        math(EXPR _last "${_n} - 1")
        foreach (_i RANGE ${_last})
            _gen_json_type(_et "${json}" ${ARGN} ${_i})
            if (NOT _et STREQUAL "STRING")
                gen_fail("${where}: element ${_i} is not a string")
            endif ()
            string(JSON _v GET "${json}" ${ARGN} ${_i})
            list(APPEND _r "${_v}")
        endforeach ()
    endif ()
    set(${out}
        "${_r}"
        PARENT_SCOPE)
endfunction ()

# Condition {"cross": true} / {"all_built": [ids]} -> canonical JSON text; <known_nodes> is checked
# only when non-empty.
function (_gen_condition out where json)
    _gen_json_members(_m "${where}" "${json}" "cross;all_built" ${ARGN})
    set(_parts "")
    if ("all_built" IN_LIST _m)
        _gen_json_str_array(_ab "${where}.all_built" "${json}" ${ARGN} all_built)
        if (NOT _ab)
            gen_fail("${where}: all_built is empty")
        endif ()
        list(SORT _ab)
        list(REMOVE_DUPLICATES _ab)
        set(_items "")
        foreach (_id IN LISTS _ab)
            ep_json_string(_q "${_id}")
            list(APPEND _items "${_q}")
        endforeach ()
        list(JOIN _items ", " _j)
        list(APPEND _parts "\"all_built\": [${_j}]")
    endif ()
    if ("cross" IN_LIST _m)
        _gen_json_type(_ct "${json}" ${ARGN} cross)
        string(JSON _cv GET "${json}" ${ARGN} cross)
        if (NOT _ct STREQUAL "BOOLEAN" OR NOT _cv)
            gen_fail("${where}: cross must be true")
        endif ()
        list(APPEND _parts "\"cross\": true")
    endif ()
    if (NOT _parts)
        gen_fail("${where}: an empty condition")
    endif ()
    list(JOIN _parts ", " _p)
    set(${out}
        "{${_p}}"
        PARENT_SCOPE)
    set(${out}_ids
        "${_ab}"
        PARENT_SCOPE)
endfunction ()

# ---------------------------------------------------------------------------
# Step 1-4: scan one recipe file
# ---------------------------------------------------------------------------
function (_gen_scan_recipe rel)
    _gen_load_recipe("${rel}" _clean _anchor)

    ep_scan_cmake_calls(
        _anchor
        "ExternalProject_Add_StepDependencies|ExternalProject_Add|_ep_collect_deps|_qt_host_module_ep|_qt_addon_module_ep|ep_lib_source_resolve|ep_source_hash_args|ep_verify_git_commit_step"
        _calls
        _lines)
    list(LENGTH _calls _nc)
    list(LENGTH _lines _nl)
    if (NOT _nc EQUAL _nl)
        gen_fail("${rel}: a call with empty arguments confuses the scan")
    endif ()

    set(_collect_vars "")
    set(_anchors "")
    set(_source_var "")
    set(_hash_calls "")
    set(_commit_calls "")
    set(_edge_recs "")
    set(_step_checks "")
    set(_epadd_checks "")
    set(_idx 0)
    foreach (_c IN LISTS _calls)
        list(GET _lines ${_idx} _line)
        math(EXPR _lidx "${_line} - 1")
        list(GET _anchor ${_lidx} _src)
        math(EXPR _idx "${_idx} + 1")
        if (NOT "${_src}" MATCHES "^[ \t]*([A-Za-z0-9_]+)")
            gen_fail("${rel}:${_line}: cannot read the call name")
        endif ()
        set(_name "${CMAKE_MATCH_1}")
        _gen_tokens(_tok "${_c}")
        set(_loc "${rel}:${_line}")

        if (_name STREQUAL "_ep_collect_deps")
            list(LENGTH _tok _tn)
            list(GET _tok 0 _outvar)
            list(GET _tok 1 _for)
            if (_tn LESS 3 OR NOT "${_for}" STREQUAL "FOR")
                gen_fail("${_loc}: _ep_collect_deps(<var> FOR <node> <x>_ep ...) is required")
            endif ()
            list(GET _tok 2 _from)
            list(REMOVE_AT _tok 0 1 2)
            list(APPEND _collect_vars "${_outvar}")
            foreach (_t IN LISTS _tok)
                _gen_target_stem(_to "${_t}")
                if ("${_to}" STREQUAL "")
                    gen_fail("${_loc}: dependency '${_t}' is not an <id>_ep target")
                endif ()
                list(APPEND _edge_recs "${_from}|${_to}|${_loc}")
            endforeach ()
        elseif (_name STREQUAL "ExternalProject_Add")
            list(GET _tok 0 _id0)
            _gen_target_stem(_id "${_id0}")
            if ("${_id}" STREQUAL "")
                gen_fail(
                    "${_loc}: ExternalProject_Add id '${_id0}' is not a literal <id>_ep (dynamic names are only allowed in the Qt helpers)"
                )
            endif ()
            list(APPEND _anchors "${_id}|ep|${_loc}")
            list(APPEND _epadd_checks "${_loc}|${_c}")
        elseif (_name STREQUAL "ExternalProject_Add_StepDependencies")
            list(APPEND _step_checks "${_loc}|${_c}")
        elseif (_name STREQUAL "_qt_host_module_ep" OR _name STREQUAL "_qt_addon_module_ep")
            list(GET _tok 0 _m)
            if (NOT "${_m}" MATCHES "^[a-z0-9_]+$")
                gen_fail("${_loc}: ${_name} module '${_m}' is not a literal id")
            endif ()
            if (_name STREQUAL "_qt_host_module_ep")
                set(_id "${_m}_host")
                set(_form host)
            else ()
                set(_id "${_m}")
                set(_form addon)
                list(APPEND _edge_recs "${_id}|qtbase|${_loc}")
            endif ()
            list(APPEND _anchors "${_id}|${_form}|${_loc}")
            set(_in_dep FALSE)
            list(REMOVE_AT _tok 0)
            foreach (_t IN LISTS _tok)
                if ("${_t}" STREQUAL "DEPENDS")
                    set(_in_dep TRUE)
                elseif ("${_t}" MATCHES "^[A-Z][A-Z0-9_]*$")
                    set(_in_dep FALSE)
                elseif (_in_dep)
                    _gen_target_stem(_to "${_t}")
                    if ("${_to}" STREQUAL "")
                        gen_fail(
                            "${_loc}: DEPENDS word '${_t}' of ${_name} is not an <id>_ep target")
                    endif ()
                    list(APPEND _edge_recs "${_id}|${_to}|${_loc}")
                endif ()
            endforeach ()
        elseif (_name STREQUAL "ep_lib_source_resolve")
            list(GET _tok 0 _lib)
            if (NOT "${_lib}" MATCHES "^[A-Z0-9_]+$")
                gen_fail("${_loc}: ep_lib_source_resolve library '${_lib}' is not a literal")
            endif ()
            if (NOT "${_source_var}" STREQUAL "" AND NOT "${_source_var}" STREQUAL "${_lib}_SOURCE")
                gen_fail(
                    "${_loc}: a second ep_lib_source_resolve (${_lib}) in a file that already has ${_source_var}"
                )
            endif ()
            set(_source_var "${_lib}_SOURCE")
        elseif (_name STREQUAL "ep_source_hash_args")
            list(GET _tok 1 _ep)
            list(GET _tok 2 _var)
            if ("${_var}" MATCHES "^[A-Z0-9_]+$")
                list(APPEND _hash_calls "${_ep}|${_var}")
            endif ()
        elseif (_name STREQUAL "ep_verify_git_commit_step")
            list(GET _tok 0 _tg)
            list(GET _tok 2 _var)
            if ("${_var}" MATCHES "^[A-Z0-9_]+$")
                list(APPEND _commit_calls "${_tg}|${_var}")
            endif ()
        endif ()
    endforeach ()

    # D6: DEPENDS and the step dependencies come only from _ep_collect_deps.
    foreach (_rec IN LISTS _epadd_checks)
        string(FIND "${_rec}" "|" _p)
        string(SUBSTRING "${_rec}" 0 ${_p} _loc)
        math(EXPR _p "${_p} + 1")
        string(SUBSTRING "${_rec}" ${_p} -1 _text)
        _gen_tokens(_tok "${_text}")
        set(_in_dep FALSE)
        foreach (_t IN LISTS _tok)
            if ("${_t}" STREQUAL "DEPENDS")
                set(_in_dep TRUE)
            elseif ("${_t}" MATCHES "^[A-Z][A-Z0-9_]*$")
                set(_in_dep FALSE)
            elseif (_in_dep)
                if ("${_t}" MATCHES "^\\$\\{([A-Za-z0-9_]+)\\}$")
                    set(_vn "${CMAKE_MATCH_1}")
                    if (_vn IN_LIST _collect_vars)
                        continue()
                    endif ()
                endif ()
                gen_fail(
                    "${_loc}: DEPENDS argument '${_t}' is not a variable produced by _ep_collect_deps(<var> FOR <node> ...)"
                )
            endif ()
        endforeach ()
    endforeach ()
    foreach (_rec IN LISTS _step_checks)
        string(FIND "${_rec}" "|" _p)
        string(SUBSTRING "${_rec}" 0 ${_p} _loc)
        math(EXPR _p "${_p} + 1")
        string(SUBSTRING "${_rec}" ${_p} -1 _text)
        _gen_tokens(_tok "${_text}")
        list(LENGTH _tok _tn)
        if (_tn LESS 3)
            gen_fail(
                "${_loc}: ExternalProject_Add_StepDependencies needs <target> <step> <deps...>")
        endif ()
        list(REMOVE_AT _tok 0 1)
        foreach (_t IN LISTS _tok)
            if ("${_t}" MATCHES "^\\$\\{([A-Za-z0-9_]+)\\}$")
                set(_vn "${CMAKE_MATCH_1}")
                if (_vn IN_LIST _collect_vars)
                    continue()
                endif ()
            endif ()
            gen_fail(
                "${_loc}: ExternalProject_Add_StepDependencies argument '${_t}' is not a variable produced by _ep_collect_deps(<var> FOR <node> ...)"
            )
        endforeach ()
    endforeach ()

    if (NOT _anchors AND NOT _edge_recs)
        return()
    endif ()

    # files: references to files of the tree.
    set(_files "${rel}")
    set(_pins_refs "")
    get_filename_component(_fdir "${rel}" DIRECTORY)
    set(_lnum 0)
    foreach (_ln IN LISTS _clean)
        math(EXPR _lnum "${_lnum} + 1")
        string(FIND "${_ln}" "\${" _p)
        if (_p EQUAL -1)
            continue()
        endif ()
        string(REGEX MATCHALL "\\$\\{[A-Za-z0-9_]+\\}" _refs "${_ln}")
        list(APPEND _pins_refs ${_refs})
        string(REGEX MATCHALL "\\$\\{(CMAKE_CURRENT_LIST_DIR|DEPS_BUILD_DIR)\\}/[^\"' \t;)<>]*"
                     _paths "${_ln}")
        foreach (_ref IN LISTS _paths)
            string(REGEX REPLACE "^\\$\\{(CMAKE_CURRENT_LIST_DIR|DEPS_BUILD_DIR)\\}/" "" _rest
                                 "${_ref}")
            if ("${_ref}" MATCHES "^\\$\\{CMAKE_CURRENT_LIST_DIR\\}")
                set(_cand "${_fdir}/${_rest}")
            else ()
                set(_cand "${_rest}")
            endif ()
            if ("${_rest}" MATCHES "\\$")
                gen_fail(
                    "${rel}:${_lnum}: file reference '${_ref}' contains an unresolved variable")
            endif ()
            cmake_path(SET _norm NORMALIZE "${_cand}")
            if ("${_norm}" MATCHES "^\\.\\.($|/)" OR "${_norm}" MATCHES "^/")
                gen_fail("${rel}:${_lnum}: file reference '${_ref}' leaves the deps-build root")
            endif ()
            if (IS_DIRECTORY "${GEN_ROOT}/${_norm}")
                gen_fail("${rel}:${_lnum}: file reference '${_ref}' is a directory; name a file")
            endif ()
            if (NOT EXISTS "${GEN_ROOT}/${_norm}")
                gen_fail("${rel}:${_lnum}: file reference '${_ref}' does not exist (${_norm})")
            endif ()
            list(APPEND _files "${_norm}")
        endforeach ()
    endforeach ()
    list(JOIN _clean "\n" _joined)
    if ("${_joined}" MATCHES "ep_harden_asan_dynamicbase_command[ \t]*\\(")
        list(APPEND _files "${GEN_HARDEN_PATCH}")
        if (NOT EXISTS "${GEN_ROOT}/${GEN_HARDEN_PATCH}")
            gen_fail(
                "${rel}: calls ep_harden_asan_dynamicbase_command but ${GEN_HARDEN_PATCH} does not exist"
            )
        endif ()
    endif ()
    list(REMOVE_DUPLICATES _files)
    list(SORT _files)

    # Per-anchor node data.
    set(_ids "")
    foreach (_a IN LISTS _anchors)
        string(REPLACE "|" ";" _ap "${_a}")
        list(GET _ap 0 _id)
        list(APPEND _ids "${_id}")
    endforeach ()
    list(REMOVE_DUPLICATES _ids)
    foreach (_a IN LISTS _anchors)
        string(REPLACE "|" ";" _ap "${_a}")
        list(GET _ap 0 _id)
        list(GET _ap 1 _form)
        list(GET _ap 2 _loc)
        _gen_get(_existing NODES)
        if (_id IN_LIST _existing)
            _gen_get(_oloc N_${_id}_loc)
            _gen_get(_orecipe N_${_id}_recipe)
            if (NOT "${_orecipe}" STREQUAL "${rel}")
                gen_fail("${_loc}: node '${_id}' is also declared in ${_oloc}")
            endif ()
            continue()
        endif ()
        _gen_append(NODES "${_id}")
        _gen_put(N_${_id}_loc "${_loc}")
        _gen_put(N_${_id}_form "${_form}")
        _gen_put(N_${_id}_recipe "${rel}")
        _gen_put(N_${_id}_source_var "${_source_var}")
        _gen_put(N_${_id}_files "${_files}")
    endforeach ()

    # Pins: ${VAR} references defined in Versions.cmake.
    _gen_get(_vnames VERSIONS_NAMES)
    list(REMOVE_DUPLICATES _pins_refs)
    set(_file_pins "")
    foreach (_r IN LISTS _pins_refs)
        string(REGEX REPLACE "^\\$\\{(.*)\\}$" "\\1" _n "${_r}")
        if (_n IN_LIST _vnames)
            list(APPEND _file_pins "${_n}")
        endif ()
    endforeach ()

    # Pin names bound to a node: by the ep name of the call, otherwise to every node of the file.
    foreach (_id IN LISTS _ids)
        set(_sha "")
        set(_commit "")
        _gen_get(_form N_${_id}_form)
        foreach (_h IN LISTS _hash_calls)
            string(REPLACE "|" ";" _hp "${_h}")
            list(GET _hp 0 _ep)
            list(GET _hp 1 _var)
            if (_ep STREQUAL "${_id}" OR NOT _ep IN_LIST _ids)
                list(APPEND _sha "${_var}")
            endif ()
        endforeach ()
        foreach (_h IN LISTS _commit_calls)
            string(REPLACE "|" ";" _hp "${_h}")
            list(GET _hp 0 _tg)
            list(GET _hp 1 _var)
            _gen_target_stem(_ts "${_tg}")
            if (_ts STREQUAL "${_id}" OR NOT _ts IN_LIST _ids)
                list(APPEND _commit "${_var}")
            endif ()
        endforeach ()
        # The Qt helper bodies pass QT_<M>_SHA256 by a computed name: the module owns its pin.
        if (NOT _form STREQUAL "ep")
            string(REGEX REPLACE "_host$" "" _mod "${_id}")
            string(TOUPPER "${_mod}" _up)
            list(APPEND _sha "QT_${_up}_SHA256")
        endif ()
        _gen_put(N_${_id}_sha "${_sha}")
        _gen_put(N_${_id}_commit "${_commit}")
        _gen_put(N_${_id}_filepins "${_file_pins}")
    endforeach ()

    foreach (_e IN LISTS _edge_recs)
        string(REPLACE "|" ";" _ep "${_e}")
        list(GET _ep 0 _from)
        list(GET _ep 1 _to)
        list(GET _ep 2 _loc)
        _gen_append(EDGES "${_from}|${_to}|${_loc}")
    endforeach ()
endfunction ()

# ---------------------------------------------------------------------------
# Main: scan
# ---------------------------------------------------------------------------
_gen_put(NODES "")
_gen_put(EDGES "")

# Names defined in Versions.cmake.
if (NOT EXISTS "${GEN_ROOT}/${GEN_PINS_FILE}")
    gen_fail("${GEN_PINS_FILE}: pins file not found")
endif ()
ep_read_cmake_lines("${GEN_ROOT}/${GEN_PINS_FILE}" _vlines)
ep_blank_comment_lines(_vlines _vclean)
set(_vnames "")
foreach (_ln IN LISTS _vclean)
    if ("${_ln}" MATCHES "^[ \t]*set[ \t]*\\([ \t]*([A-Za-z0-9_]+)")
        list(APPEND _vnames "${CMAKE_MATCH_1}")
    endif ()
endforeach ()
list(REMOVE_DUPLICATES _vnames)
_gen_put(VERSIONS_NAMES "${_vnames}")

# Overlay (top level, recipe_dirs).
set(_ov_path "${GEN_ROOT}/${GEN_OVERLAY}")
if (NOT EXISTS "${_ov_path}")
    gen_fail("${GEN_OVERLAY}: overlay file not found")
endif ()
ep_read_text_lf("${_ov_path}" _ov_json)
string(JSON _ov_t ERROR_VARIABLE _ov_e TYPE "${_ov_json}")
if (NOT _ov_e STREQUAL "NOTFOUND")
    gen_fail("${GEN_OVERLAY}: not valid JSON: ${_ov_e}")
endif ()
_gen_json_members(_ov_top "${GEN_OVERLAY}" "${_ov_json}" "schema;recipe_dirs;nodes;edges")
ep_json_get("${_ov_json}" _ov_schema _ov_ok schema)
if (NOT _ov_ok OR NOT "${_ov_schema}" STREQUAL "1")
    gen_fail("${GEN_OVERLAY}: schema must be 1")
endif ()
if (NOT "recipe_dirs" IN_LIST _ov_top)
    gen_fail("${GEN_OVERLAY}: recipe_dirs is required")
endif ()
_gen_json_str_array(_recipe_dirs "${GEN_OVERLAY}: recipe_dirs" "${_ov_json}" recipe_dirs)
if (NOT _recipe_dirs)
    gen_fail("${GEN_OVERLAY}: recipe_dirs is empty")
endif ()
foreach (_d IN LISTS _recipe_dirs)
    if ("${_d}" MATCHES "^/"
        OR "${_d}" MATCHES "(^|/)\\.\\.(/|$)"
        OR NOT IS_DIRECTORY "${GEN_ROOT}/${_d}")
        gen_fail("${GEN_OVERLAY}: recipe_dirs entry '${_d}' is not a directory inside the root")
    endif ()
endforeach ()

# Recipes.
set(_recipe_files "")
foreach (_d IN LISTS _recipe_dirs)
    file(
        GLOB _found
        RELATIVE "${GEN_ROOT}"
        "${GEN_ROOT}/${_d}/*.cmake")
    list(SORT _found)
    foreach (_f IN LISTS _found)
        ep_read_text_lf("${GEN_ROOT}/${_f}" _ft)
        if ("${_ft}"
            MATCHES
            "(^|\n)[ \t]*(ExternalProject_Add|_qt_host_module_ep|_qt_addon_module_ep|_ep_collect_deps)[ \t]*\\("
        )
            list(APPEND _recipe_files "${_f}")
        endif ()
    endforeach ()
endforeach ()
foreach (_f IN LISTS _recipe_files)
    _gen_scan_recipe("${_f}")
endforeach ()

_gen_get(_nodes NODES)
list(SORT _nodes)
if (NOT _nodes)
    gen_fail("no ExternalProject_Add anchors found in: ${_recipe_dirs}")
endif ()

# ---------------------------------------------------------------------------
# Edges with the overlay
# ---------------------------------------------------------------------------
_gen_get(_edge_recs EDGES)
foreach (_e IN LISTS _edge_recs)
    string(REPLACE "|" ";" _ep "${_e}")
    list(GET _ep 0 _from)
    list(GET _ep 1 _to)
    list(GET _ep 2 _loc)
    if (NOT _from IN_LIST _nodes)
        gen_fail("${_loc}: edge from unknown node '${_from}'")
    endif ()
    if (NOT _to IN_LIST _nodes)
        gen_fail("${_loc}: edge ${_from} -> ${_to}: '${_to}' is not a node of this tree")
    endif ()
    if (_from STREQUAL _to)
        gen_fail("${_loc}: node '${_from}' depends on itself (cycle)")
    endif ()
    _gen_get(_cur N_${_from}_deps)
    if (NOT _to IN_LIST _cur)
        _gen_append(N_${_from}_deps "${_to}")
    endif ()
endforeach ()

# Overlay nodes and edges.
set(_ov_node_only "")
if ("nodes" IN_LIST _ov_top)
    string(JSON _ovn LENGTH "${_ov_json}" nodes)
    if (_ovn GREATER 0)
        math(EXPR _ovl "${_ovn} - 1")
        foreach (_i RANGE ${_ovl})
            string(JSON _id MEMBER "${_ov_json}" nodes ${_i})
            set(_w "${GEN_OVERLAY}: nodes.${_id}")
            if (NOT _id IN_LIST _nodes)
                gen_fail(
                    "${_w}: stale overlay entry, no recipe produces node '${_id}'; ${GEN_REGEN}")
            endif ()
            _gen_json_members(_keys "${_w}" "${_ov_json}" "only_when;private" nodes "${_id}")
            if ("private" IN_LIST _keys)
                _gen_json_type(_pt "${_ov_json}" nodes "${_id}" private)
                string(
                    JSON
                    _pv
                    GET
                    "${_ov_json}"
                    nodes
                    "${_id}"
                    private)
                if (NOT _pt STREQUAL "BOOLEAN")
                    gen_fail("${_w}.private: expected a boolean")
                endif ()
                _gen_put(N_${_id}_private "${_pv}")
            endif ()
            if ("only_when" IN_LIST _keys)
                _gen_condition(_cond "${_w}.only_when" "${_ov_json}" nodes "${_id}" only_when)
                foreach (_ci IN LISTS _cond_ids)
                    if (NOT _ci IN_LIST _nodes)
                        gen_fail("${_w}.only_when: all_built names unknown node '${_ci}'")
                    endif ()
                endforeach ()
                _gen_put(N_${_id}_only_when "${_cond}")
            endif ()
        endforeach ()
    endif ()
endif ()
if ("edges" IN_LIST _ov_top)
    string(JSON _ovn LENGTH "${_ov_json}" edges)
    if (_ovn GREATER 0)
        math(EXPR _ovl "${_ovn} - 1")
        foreach (_i RANGE ${_ovl})
            string(JSON _from MEMBER "${_ov_json}" edges ${_i})
            if (NOT _from IN_LIST _nodes)
                gen_fail(
                    "${GEN_OVERLAY}: edges.${_from}: stale overlay entry, no recipe produces node '${_from}'; ${GEN_REGEN}"
                )
            endif ()
            _gen_get(_fdeps N_${_from}_deps)
            string(JSON _on LENGTH "${_ov_json}" edges "${_from}")
            if (_on GREATER 0)
                math(EXPR _ol "${_on} - 1")
                foreach (_k RANGE ${_ol})
                    string(
                        JSON
                        _to
                        MEMBER
                        "${_ov_json}"
                        edges
                        "${_from}"
                        ${_k})
                    set(_w "${GEN_OVERLAY}: edges.${_from}.${_to}")
                    if (NOT _to IN_LIST _fdeps)
                        gen_fail(
                            "${_w}: stale overlay entry, no recipe declares the edge ${_from} -> ${_to}; ${GEN_REGEN}"
                        )
                    endif ()
                    _gen_json_members(
                        _keys
                        "${_w}"
                        "${_ov_json}"
                        "when;flag"
                        edges
                        "${_from}"
                        "${_to}")
                    if ("when" IN_LIST _keys)
                        _gen_condition(
                            _cond
                            "${_w}.when"
                            "${_ov_json}"
                            edges
                            "${_from}"
                            "${_to}"
                            when)
                        foreach (_ci IN LISTS _cond_ids)
                            if (NOT _ci IN_LIST _nodes)
                                gen_fail("${_w}.when: all_built names unknown node '${_ci}'")
                            endif ()
                        endforeach ()
                        _gen_put(E_${_from}_${_to}_when "${_cond}")
                    endif ()
                    if ("flag" IN_LIST _keys)
                        _gen_json_type(_ft "${_ov_json}" edges "${_from}" "${_to}" flag)
                        string(
                            JSON
                            _fv
                            GET
                            "${_ov_json}"
                            edges
                            "${_from}"
                            "${_to}"
                            flag)
                        if (NOT _ft STREQUAL "STRING" OR NOT "${_fv}" MATCHES
                                                         "^[A-Za-z_][A-Za-z0-9_]*$")
                            gen_fail("${_w}.flag: expected a recipe variable name")
                        endif ()
                        _gen_put(E_${_from}_${_to}_flag "${_fv}")
                    endif ()
                endforeach ()
            endif ()
        endforeach ()
    endif ()
endif ()

# ---------------------------------------------------------------------------
# D6: acyclic, include order
# ---------------------------------------------------------------------------
set(_remaining "${_nodes}")
set(_progress TRUE)
while (_remaining AND _progress)
    set(_progress FALSE)
    set(_next "")
    foreach (_n IN LISTS _remaining)
        _gen_get(_deps N_${_n}_deps)
        set(_open FALSE)
        foreach (_d IN LISTS _deps)
            if (_d IN_LIST _remaining)
                set(_open TRUE)
            endif ()
        endforeach ()
        if (_open)
            list(APPEND _next "${_n}")
        else ()
            set(_progress TRUE)
        endif ()
    endforeach ()
    set(_remaining "${_next}")
endwhile ()
if (_remaining)
    string(REPLACE ";" ", " _cyc "${_remaining}")
    gen_fail("dependency cycle among: ${_cyc}")
endif ()

list(GET _recipe_dirs 0 _first_dir)
set(_ed_rel "${_first_dir}/ExternalDeps.cmake")
if (NOT EXISTS "${GEN_ROOT}/${_ed_rel}")
    gen_fail("${_ed_rel}: aggregator not found (needed for the include order check)")
endif ()
ep_read_cmake_lines("${GEN_ROOT}/${_ed_rel}" _edl)
ep_blank_comment_lines(_edl _edc)
ep_normalize_cmake_text(_edc _edt)
string(REGEX MATCHALL "include[ \t]*\\([ \t]*\"\\$\\{CMAKE_CURRENT_LIST_DIR\\}/[^\"]+\"" _incs
             "${_edt}")
set(_order "")
foreach (_inc IN LISTS _incs)
    string(REGEX REPLACE "^[^/]*\\}/" "" _incf "${_inc}")
    string(REGEX REPLACE "\"$" "" _incf "${_incf}")
    set(_increl "${_first_dir}/${_incf}")
    set(_in_file "")
    foreach (_n IN LISTS _nodes)
        _gen_get(_nr N_${_n}_recipe)
        if (_nr STREQUAL "${_increl}")
            list(APPEND _in_file "${_n}")
        endif ()
    endforeach ()
    # Nodes of one file are placed dependencies first.
    set(_left "${_in_file}")
    while (_left)
        set(_still "")
        set(_moved FALSE)
        foreach (_n IN LISTS _left)
            _gen_get(_deps N_${_n}_deps)
            set(_open FALSE)
            foreach (_d IN LISTS _deps)
                if (_d IN_LIST _left)
                    set(_open TRUE)
                endif ()
            endforeach ()
            if (_open)
                list(APPEND _still "${_n}")
            else ()
                list(APPEND _order "${_n}")
                set(_moved TRUE)
            endif ()
        endforeach ()
        set(_left "${_still}")
        if (NOT _moved)
            break()
        endif ()
    endwhile ()
endforeach ()
set(_placed "")
foreach (_n IN LISTS _order)
    _gen_get(_deps N_${_n}_deps)
    foreach (_d IN LISTS _deps)
        if (_d IN_LIST _order AND NOT _d IN_LIST _placed)
            gen_fail(
                "${_ed_rel}: include order violates the graph: ${_n} is included before its dependency ${_d}; reorder the include() lines"
            )
        endif ()
    endforeach ()
    list(APPEND _placed "${_n}")
endforeach ()

# ---------------------------------------------------------------------------
# Platforms (D7)
# ---------------------------------------------------------------------------
set(_source_vars "")
foreach (_n IN LISTS _nodes)
    _gen_get(_sv N_${_n}_source_var)
    if (NOT "${_sv}" STREQUAL "")
        list(APPEND _source_vars "${_sv}")
    endif ()
endforeach ()
list(REMOVE_DUPLICATES _source_vars)
list(SORT _source_vars)

file(
    GLOB _pfiles
    RELATIVE "${GEN_ROOT}"
    "${GEN_ROOT}/platforms/*.json")
list(SORT _pfiles)
if (NOT _pfiles)
    gen_fail("platforms/: no platform files")
endif ()

set(_platform_json "")
set(_platform_ids "")
foreach (_pf IN LISTS _pfiles)
    ep_read_text_lf("${GEN_ROOT}/${_pf}" _pj)
    string(JSON _pt ERROR_VARIABLE _pe TYPE "${_pj}")
    if (NOT _pe STREQUAL "NOTFOUND")
        gen_fail("${_pf}: not valid JSON: ${_pe}")
    endif ()
    set(_allowed
        "schema;id;toolchain_file;toolchain_id;cross;ep_lto;build_type;variants;sources;variant_sources;_note"
    )
    _gen_json_members(_keys "${_pf}" "${_pj}" "${_allowed}")
    foreach (
        _req
        schema
        id
        toolchain_file
        toolchain_id
        cross
        ep_lto
        build_type
        variants
        sources)
        if (NOT _req IN_LIST _keys)
            gen_fail("${_pf}: ${_req}: required key is missing")
        endif ()
    endforeach ()
    ep_json_get("${_pj}" _pschema _ok schema)
    if (NOT "${_pschema}" STREQUAL "1")
        gen_fail("${_pf}: schema: must be 1")
    endif ()
    ep_json_get("${_pj}" _pid _ok id)
    get_filename_component(_stem "${_pf}" NAME)
    string(REGEX REPLACE "\\.json$" "" _stem "${_stem}")
    if (NOT "${_pid}" STREQUAL "${_stem}" OR NOT "${_pid}" MATCHES "^[A-Za-z0-9][A-Za-z0-9._-]*$")
        gen_fail("${_pf}: id: '${_pid}' must equal the file name '${_stem}'")
    endif ()
    if (_pid IN_LIST _platform_ids)
        gen_fail("${_pf}: id: duplicate platform '${_pid}'")
    endif ()
    list(APPEND _platform_ids "${_pid}")
    if ("_note" IN_LIST _keys)
        _gen_json_type(_nt "${_pj}" _note)
        if (NOT _nt STREQUAL "STRING")
            gen_fail("${_pf}: _note: must be a string")
        endif ()
    endif ()

    # toolchain_file and its include closure.
    _gen_json_type(_tft "${_pj}" toolchain_file)
    set(_tf "")
    set(_tf_json "null")
    set(_tc_files "")
    if (_tft STREQUAL "STRING")
        string(JSON _tf GET "${_pj}" toolchain_file)
        if ("${_tf}" STREQUAL ""
            OR "${_tf}" MATCHES "^/"
            OR "${_tf}" MATCHES "(^|/)\\.\\.(/|$)"
            OR NOT EXISTS "${GEN_ROOT}/${_tf}"
            OR IS_DIRECTORY "${GEN_ROOT}/${_tf}")
            gen_fail(
                "${_pf}: toolchain_file: '${_tf}' is not a file inside the root (use null for none)"
            )
        endif ()
        ep_json_string(_tf_json "${_tf}")
        ep_toolchain_closure(_closure "${GEN_ROOT}/${_tf}")
        foreach (_c IN LISTS _closure)
            file(RELATIVE_PATH _crel "${GEN_ROOT}" "${_c}")
            if ("${_crel}" MATCHES "^\\.\\.($|/)")
                gen_fail("${_pf}: toolchain_file: the include closure leaves the root (${_crel})")
            endif ()
            list(APPEND _tc_files "${_crel}")
        endforeach ()
        list(SORT _tc_files)
    elseif (NOT _tft STREQUAL "NULL")
        gen_fail("${_pf}: toolchain_file: must be a string or null")
    endif ()

    ep_json_get("${_pj}" _tid _ok toolchain_id)
    if (NOT "${_tid}" MATCHES "^[A-Za-z0-9][A-Za-z0-9._+-]*$")
        gen_fail(
            "${_pf}: toolchain_id: '${_tid}' is empty or has characters outside [A-Za-z0-9._+-]")
    endif ()
    foreach (_bk cross ep_lto)
        _gen_json_type(_bt "${_pj}" ${_bk})
        if (NOT _bt STREQUAL "BOOLEAN")
            gen_fail("${_pf}: ${_bk}: must be true or false")
        endif ()
        string(JSON _bv GET "${_pj}" ${_bk})
        if (_bv)
            set(_${_bk} "true")
        else ()
            set(_${_bk} "false")
        endif ()
    endforeach ()
    ep_json_get("${_pj}" _btype _ok build_type)
    if (NOT "${_btype}" MATCHES "^[A-Za-z]+$")
        gen_fail("${_pf}: build_type: '${_btype}' must be a CMake build type name")
    endif ()
    _gen_json_str_array(_variants "${_pf}: variants" "${_pj}" variants)
    if (NOT _variants)
        gen_fail("${_pf}: variants: must not be empty")
    endif ()
    foreach (_v IN LISTS _variants)
        if (NOT "${_v}" MATCHES "^[a-z0-9]+(-[a-z0-9]+)?$")
            gen_fail(
                "${_pf}: variants: '${_v}' must look like relwithdebinfo or relwithdebinfo-tsan")
        endif ()
    endforeach ()

    # sources: an explicit BUILD|SYSTEM|OFF for every source_var of the graph, nothing else.
    _gen_json_type(_st "${_pj}" sources)
    if (NOT _st STREQUAL "OBJECT")
        gen_fail("${_pf}: sources: must be an object")
    endif ()
    set(_src_lines "")
    set(_seen_vars "")
    string(JSON _sn LENGTH "${_pj}" sources)
    if (_sn GREATER 0)
        math(EXPR _sl "${_sn} - 1")
        foreach (_k RANGE ${_sl})
            string(JSON _var MEMBER "${_pj}" sources ${_k})
            if (NOT _var IN_LIST _source_vars)
                gen_fail("${_pf}: sources.${_var}: not a source_var of the graph (extra entry)")
            endif ()
            _gen_json_type(_mt "${_pj}" sources "${_var}")
            string(JSON _mode GET "${_pj}" sources "${_var}")
            if (NOT _mt STREQUAL "STRING")
                gen_fail("${_pf}: sources.${_var}: must be BUILD, SYSTEM or OFF")
            endif ()
            if (_mode STREQUAL "AUTO")
                gen_fail(
                    "${_pf}: sources.${_var}: AUTO is not allowed (it cannot be evaluated offline); use BUILD, SYSTEM or OFF"
                )
            endif ()
            if (NOT _mode MATCHES "^(BUILD|SYSTEM|OFF)$")
                gen_fail("${_pf}: sources.${_var}: '${_mode}' must be BUILD, SYSTEM or OFF")
            endif ()
            list(APPEND _seen_vars "${_var}")
            list(APPEND _src_lines "${_var}|${_mode}")
        endforeach ()
    endif ()
    foreach (_var IN LISTS _source_vars)
        if (NOT _var IN_LIST _seen_vars)
            gen_fail("${_pf}: sources.${_var}: missing, declare BUILD, SYSTEM or OFF")
        endif ()
    endforeach ()
    list(SORT _src_lines)
    set(_src_json "")
    foreach (_sl IN LISTS _src_lines)
        string(REPLACE "|" ";" _slp "${_sl}")
        list(GET _slp 0 _var)
        list(GET _slp 1 _mode)
        ep_json_string(_qv "${_var}")
        ep_json_string(_qm "${_mode}")
        list(APPEND _src_json "        ${_qv}: ${_qm}")
    endforeach ()
    list(JOIN _src_json ",\n" _src_text)

    # variant_sources: optional per-variant overrides of sources, checked by the graph validator.
    set(_vs_text "")
    if ("variant_sources" IN_LIST _keys)
        _gen_json_type(_vst "${_pj}" variant_sources)
        if (NOT _vst STREQUAL "OBJECT")
            gen_fail("${_pf}: variant_sources: must be an object")
        endif ()
        string(JSON _vsj GET "${_pj}" variant_sources)
        ep_graph_check_variant_sources(_vserr "${_pid}" "${_variants}" "${_source_vars}"
                                       "${_btype}" "${_vsj}")
        if (_vserr)
            list(GET _vserr 0 _vserr0)
            gen_fail("${_pf}: variant_sources: ${_vserr0}")
        endif ()
        set(_vs_items "")
        string(JSON _vn LENGTH "${_vsj}")
        if (_vn GREATER 0)
            math(EXPR _vl "${_vn} - 1")
            set(_vnames "")
            foreach (_k RANGE ${_vl})
                string(JSON _vname MEMBER "${_vsj}" ${_k})
                list(APPEND _vnames "${_vname}")
            endforeach ()
            list(SORT _vnames)
            foreach (_vname IN LISTS _vnames)
                set(_vvars "")
                string(JSON _vvn LENGTH "${_vsj}" "${_vname}")
                if (_vvn GREATER 0)
                    math(EXPR _vvl "${_vvn} - 1")
                    foreach (_k RANGE ${_vvl})
                        string(JSON _vvar MEMBER "${_vsj}" "${_vname}" ${_k})
                        list(APPEND _vvars "${_vvar}")
                    endforeach ()
                endif ()
                list(SORT _vvars)
                set(_vv_items "")
                foreach (_vvar IN LISTS _vvars)
                    string(JSON _vmode GET "${_vsj}" "${_vname}" "${_vvar}")
                    ep_json_string(_qvv "${_vvar}")
                    ep_json_string(_qvm "${_vmode}")
                    list(APPEND _vv_items "          ${_qvv}: ${_qvm}")
                endforeach ()
                list(JOIN _vv_items ",\n" _vv_text)
                ep_json_string(_qvn "${_vname}")
                list(APPEND _vs_items "        ${_qvn}: {\n${_vv_text}\n        }")
            endforeach ()
        endif ()
        list(JOIN _vs_items ",\n" _vs_body)
        set(_vs_text "      \"variant_sources\": {\n${_vs_body}\n      },\n")
    endif ()

    set(_tcf_items "")
    foreach (_t IN LISTS _tc_files)
        ep_json_string(_q "${_t}")
        list(APPEND _tcf_items "${_q}")
    endforeach ()
    list(JOIN _tcf_items ", " _tcf_text)
    set(_var_items "")
    foreach (_v IN LISTS _variants)
        ep_json_string(_q "${_v}")
        list(APPEND _var_items "${_q}")
    endforeach ()
    list(JOIN _var_items ", " _var_text)
    ep_json_string(_q_tid "${_tid}")
    ep_json_string(_q_bt "${_btype}")
    ep_json_string(_q_id "${_pid}")
    set(_ptext
        "    ${_q_id}: {\n      \"build_type\": ${_q_bt},\n      \"cross\": ${_cross},\n      \"ep_lto\": ${_ep_lto},\n      \"sources\": {\n${_src_text}\n      },\n      \"toolchain_file\": ${_tf_json},\n      \"toolchain_files\": [${_tcf_text}],\n      \"toolchain_id\": ${_q_tid},\n${_vs_text}      \"variants\": [${_var_text}]\n    }"
    )
    list(APPEND _platform_json "${_ptext}")
endforeach ()
list(JOIN _platform_json ",\n" _platforms_text)

# ---------------------------------------------------------------------------
# Nodes
# ---------------------------------------------------------------------------
set(_node_json "")
foreach (_n IN LISTS _nodes)
    _gen_get(_recipe N_${_n}_recipe)
    _gen_get(_sv N_${_n}_source_var)
    _gen_get(_files N_${_n}_files)
    _gen_get(_sha N_${_n}_sha)
    _gen_get(_commit N_${_n}_commit)
    _gen_get(_fpins N_${_n}_filepins)
    _gen_get(_form N_${_n}_form)
    _gen_get(_priv N_${_n}_private)
    _gen_get(_ow N_${_n}_only_when)
    _gen_get(_deps N_${_n}_deps)

    # <x>_host and <x>_native take the source pins of <x>.
    if ("${_n}" MATCHES "^(.+)_(host|native)$")
        set(_base "${CMAKE_MATCH_1}")
        if (_base IN_LIST _nodes)
            _gen_get(_sha N_${_base}_sha)
            _gen_get(_commit N_${_base}_commit)
        endif ()
    endif ()
    # Pins of the other nodes of the same recipe are not pins of this node.
    set(_foreign "")
    foreach (_o IN LISTS _nodes)
        _gen_get(_or N_${_o}_recipe)
        if (_or STREQUAL "${_recipe}" AND NOT _o STREQUAL "${_n}")
            _gen_get(_os N_${_o}_sha)
            _gen_get(_oc N_${_o}_commit)
            list(APPEND _foreign ${_os} ${_oc})
        endif ()
    endforeach ()
    set(_pins ${_fpins} ${_sha} ${_commit})
    list(REMOVE_DUPLICATES _pins)
    foreach (_f IN LISTS _foreign)
        if (NOT _f IN_LIST _sha AND NOT _f IN_LIST _commit)
            list(REMOVE_ITEM _pins "${_f}")
        endif ()
    endforeach ()
    list(SORT _pins)
    # source_check: the node's *_SHA256 and *_GIT_COMMIT pins.
    set(_sha "")
    set(_commit "")
    foreach (_p IN LISTS _pins)
        if ("${_p}" MATCHES "_SHA256$")
            list(APPEND _sha "${_p}")
        elseif ("${_p}" MATCHES "_GIT_COMMIT$")
            list(APPEND _commit "${_p}")
        endif ()
    endforeach ()

    foreach (_listvar _files _pins _sha _commit)
        set(_items "")
        foreach (_x IN LISTS ${_listvar})
            ep_json_string(_q "${_x}")
            list(APPEND _items "${_q}")
        endforeach ()
        list(JOIN _items ", " _j)
        set(_${_listvar}_text "${_j}")
    endforeach ()

    set(_dep_items "")
    list(SORT _deps)
    foreach (_d IN LISTS _deps)
        _gen_get(_flag E_${_n}_${_d}_flag)
        _gen_get(_when E_${_n}_${_d}_when)
        ep_json_string(_qd "${_d}")
        set(_dp "")
        if (NOT "${_flag}" STREQUAL "")
            ep_json_string(_qf "${_flag}")
            list(APPEND _dp "\"flag\": ${_qf}")
        endif ()
        list(APPEND _dp "\"to\": ${_qd}")
        if (NOT "${_when}" STREQUAL "")
            list(APPEND _dp "\"when\": ${_when}")
        endif ()
        list(JOIN _dp ", " _dpt)
        list(APPEND _dep_items "        {${_dpt}}")
    endforeach ()
    if (_dep_items)
        list(JOIN _dep_items ",\n" _dj)
        set(_deps_text "[\n${_dj}\n      ]")
    else ()
        set(_deps_text "[]")
    endif ()

    if (_priv)
        set(_priv_text "true")
    else ()
        set(_priv_text "false")
    endif ()
    ep_json_string(_q_recipe "${_recipe}")
    ep_json_string(_q_sv "${_sv}")
    ep_json_string(_q_target "${_n}_ep")
    ep_json_string(_q_id "${_n}")
    set(_ntext
        "    ${_q_id}: {\n      \"deps\": ${_deps_text},\n      \"files\": [${__files_text}],\n")
    if (NOT "${_ow}" STREQUAL "")
        string(APPEND _ntext "      \"only_when\": ${_ow},\n")
    endif ()
    string(
        APPEND
        _ntext
        "      \"pins\": [${__pins_text}],\n      \"private\": ${_priv_text},\n      \"recipe\": ${_q_recipe},\n      \"source_check\": {\"commit\": [${__commit_text}], \"sha256\": [${__sha_text}]},\n      \"source_var\": ${_q_sv},\n      \"target\": ${_q_target}\n    }"
    )
    list(APPEND _node_json "${_ntext}")
endforeach ()
list(JOIN _node_json ",\n" _nodes_text)

set(_common_items "")
foreach (_x IN LISTS GEN_COMMON_FILES)
    ep_json_string(_q "${_x}")
    list(APPEND _common_items "${_q}")
endforeach ()
list(JOIN _common_items ", " _common_text)
ep_json_string(_q_pins "${GEN_PINS_FILE}")

set(_out
    "{\n  \"common_files\": [${_common_text}],\n  \"nodes\": {\n${_nodes_text}\n  },\n  \"pins_file\": ${_q_pins},\n  \"platforms\": {\n${_platforms_text}\n  },\n  \"schema\": 1\n}\n"
)

# Self check: the serializer output must be valid JSON.
string(JSON _chk_t ERROR_VARIABLE _chk_e TYPE "${_out}")
if (NOT _chk_e STREQUAL "NOTFOUND")
    gen_fail("internal error: generated text is not valid JSON: ${_chk_e}")
endif ()

# ---------------------------------------------------------------------------
# Write or compare
# ---------------------------------------------------------------------------
set(_out_path "${GEN_ROOT}/${GEN_OUTPUT}")

# Lines of a text for comparison; brackets and semicolons are protected so the list split is exact.
function (_gen_split out text)
    string(REPLACE "[" "@LB@" _t "${text}")
    string(REPLACE "]" "@RB@" _t "${_t}")
    string(REPLACE ";" "@SC@" _t "${_t}")
    string(REPLACE "\n" ";" _t "${_t}")
    set(${out}
        "${_t}"
        PARENT_SCOPE)
endfunction ()

function (_gen_unprotect out text)
    string(REPLACE "@LB@" "[" _t "${text}")
    string(REPLACE "@RB@" "]" _t "${_t}")
    string(REPLACE "@SC@" ";" _t "${_t}")
    set(${out}
        "${_t}"
        PARENT_SCOPE)
endfunction ()

if (CHECK)
    if (NOT EXISTS "${_out_path}")
        gen_fail("${GEN_OUTPUT}: committed graph not found; ${GEN_REGEN}")
    endif ()
    ep_read_text_lf("${_out_path}" _committed)
    if (NOT "${_committed}" STREQUAL "${_out}")
        _gen_split(_cl "${_committed}")
        _gen_split(_gl "${_out}")
        list(LENGTH _cl _cn)
        list(LENGTH _gl _gn)
        if (_cn GREATER _gn)
            set(_mx ${_cn})
        else ()
            set(_mx ${_gn})
        endif ()
        set(_diff 0)
        foreach (_i RANGE 0 ${_mx})
            if (_i LESS _cn)
                list(GET _cl ${_i} _a)
            else ()
                set(_a "<end of file>")
            endif ()
            if (_i LESS _gn)
                list(GET _gl ${_i} _b)
            else ()
                set(_b "<end of file>")
            endif ()
            if (NOT "${_a}" STREQUAL "${_b}")
                math(EXPR _diff "${_i} + 1")
                _gen_unprotect(_a "${_a}")
                _gen_unprotect(_b "${_b}")
                message(
                    FATAL_ERROR
                        "[ep-graph-generate] ${GEN_OUTPUT} is not up to date: first difference at line ${_diff}\n  committed: ${_a}\n  generated: ${_b}\n${GEN_REGEN}"
                )
            endif ()
        endforeach ()
        gen_fail("${GEN_OUTPUT} differs from the generated text (line endings?); ${GEN_REGEN}")
    endif ()
    message(STATUS "ep-graph-generate: ${GEN_OUTPUT} is up to date")
else ()
    get_filename_component(_odir "${_out_path}" DIRECTORY)
    file(MAKE_DIRECTORY "${_odir}")
    set(_tmp "${_out_path}.tmp")
    file(WRITE "${_tmp}" "${_out}")
    file(RENAME "${_tmp}" "${_out_path}")
    message(STATUS "ep-graph-generate: wrote ${GEN_OUTPUT}")
endif ()
