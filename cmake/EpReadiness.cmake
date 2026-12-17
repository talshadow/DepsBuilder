include_guard(GLOBAL)

include("${CMAKE_CURRENT_LIST_DIR}/EpGraph.cmake")

#[=[
deps-build/cmake/EpReadiness.cmake

Module for managing readiness markers of third-party dependencies (EP = ExternalProject).

== Contract ==

A marker is the file `.ep-ready/<name>.stamp`, which states that the artifacts of dependency <name>
in the EXTERNAL_INSTALL_PREFIX prefix are completely and correctly installed FOR THE IDENTITY OF
THIS CONFIGURE. Marker format `ep-stamp 2` (EpWriteStamp.cmake, the single place that writes it):
the header line `ep-stamp 2`, then `name=`, `version=` (the pinned version), `hash=` (Merkle hash
of the node from the dependency graph), `toolchain_id=`, `variant=`, `sanitizer=`, `platform=`, in
this fixed order. The reader (_ep_stamp_read parses, _ep_stamp_matches compares) checks name, version,
hash, toolchain_id, variant, sanitizer and platform against the expected identity
(_ep_expected_identity, computed from the graph and the record set by ep_readiness_init()); any
difference, a legacy marker of the first format (`<prefix>-stamp N`), an unknown header number, a duplicated key, a line
without `=` or an unreadable file degrades to FALSE (rebuild), never to a false TRUE. Unknown keys
are ignored. The marker directory of the previous layout is orphaned: it is not read and is harmless.

HOWEVER: the marker is a NECESSARY but NOT a sufficient condition for reuse. It only allows the
regular probes (find_package, EXISTS) to treat what they found as ready; it does not "declare
anything found" by itself. Any mismatch between the marker and the real contents degrades at most
to a redundant ExternalProject declaration (slow, but correct), never to a false "all ready".

== Deliberate exception: SYSTEM branches ==

Dependencies with <LIB>_SOURCE=SYSTEM are resolved via find_package() / pkg_check_modules()
WITHOUT a marker and WITHOUT a gate. This stays as is. Reasons:

1. A marker is an attribute AT THE BOUNDARY of our build tree / install prefix. System libraries
   are outside this boundary, so a marker for them **makes no sense** - we do not manage them.
2. SYSTEM branches do not produce a deadlock: they simply return FALSE on failure and introduce no
   new preconditions of the configure phase.
3. It is an explicit user declaration: `-DBOOST_SOURCE=SYSTEM` means "the dependency is outside my
   superbuild, I am responsible for it". Introducing a marker for it (which nobody writes) would
   violate the semantics of the public CLI.

== Stale cache value of a find module ==

find_package() runs only in the configure phase and caches the result in CMakeCache.txt. If the
prefix was removed by hand or reconfigured without the gate, a stale value of
`OPENSSL_INCLUDE_DIR`/`ICU_*_LIBRARY_RELEASE` may point to a non-existent or untrusted prefix. This
is handled by the function `ep_forget_prefix_cache_vars()` before the system probe.

== Behaviour with a read-only or network prefix ==

If EXTERNAL_INSTALL_PREFIX is read-only, `ep_prefix_ready()` returns FALSE (the marker cannot be
verified / created). This is fine: the tree fails later at the install step, but never enters a
deadlock loop.

== Behaviour with EP_PREBUILT_PREFIX set ==

A prebuilt prefix is accepted only for a declared platform (EP_PLATFORM) and is verified before use,
in two phases. Phase 1 (Common.cmake, _ep_scan_prefix_stamps): the sanitizer marker of the prefix
agrees with the requested sanitizer, every stamp names the requested variant/sanitizer and the
declared platform. Phase 2 (ep_check_prebuilt_stamps, called at the end of ExternalDeps.cmake):
every stamp matches the expected identity of its graph node (hash, toolchain id, variant,
sanitizer, platform). Reuse of the prebuilt readiness itself (skipping the rebuild) is not done
here: a dependency found only in the prebuilt prefix is still rebuilt in EXTERNAL_INSTALL_PREFIX.

#]=]

# _ep_graph_load_for(<graph> <root>): ep_graph_load with an optional root (empty = the default).
function (_ep_graph_load_for graph root)
    if ("${root}" STREQUAL "")
        ep_graph_load("${graph}")
    else ()
        ep_graph_load("${graph}" ROOT "${root}")
    endif ()
endfunction ()

# ---------------------------------------------------------------------------
# ep_readiness_init(GRAPH <file> [ROOT <dir>] RECORD <id> VARIANT <v> SANITIZER <s>)
#
# Loads the dependency graph and remembers the identity of this configure: the record (a platform id
# of the graph or a local record made by ep_graph_local_record), the variant and the sanitizer
# marker. Must be called once, before the first ep_prefix_ready()/ep_mark_ready_command().
# ---------------------------------------------------------------------------
function (ep_readiness_init)
    cmake_policy(PUSH)
    if (POLICY CMP0174)
        cmake_policy(SET CMP0174 NEW)
    endif ()
    cmake_parse_arguments(PARSE_ARGV 0 _ri "" "GRAPH;ROOT;RECORD;VARIANT;SANITIZER" "")
    cmake_policy(POP)
    foreach (_key IN ITEMS GRAPH RECORD VARIANT SANITIZER)
        if ("${_ri_${_key}}" STREQUAL "")
            message(FATAL_ERROR "[ep_readiness_init] ${_key} is required")
        endif ()
    endforeach ()
    _ep_graph_load_for("${_ri_GRAPH}" "${_ri_ROOT}")
    _epg_require_record("${_ri_RECORD}")
    set_property(GLOBAL PROPERTY _EP_READY_GRAPH "${_ri_GRAPH}")
    set_property(GLOBAL PROPERTY _EP_READY_ROOT "${_ri_ROOT}")
    set_property(GLOBAL PROPERTY _EP_READY_RECORD "${_ri_RECORD}")
    set_property(GLOBAL PROPERTY _EP_READY_VARIANT "${_ri_VARIANT}")
    set_property(GLOBAL PROPERTY _EP_READY_SANITIZER "${_ri_SANITIZER}")
    set_property(GLOBAL PROPERTY _EP_READY_INITIALIZED TRUE)
endfunction ()

# ---------------------------------------------------------------------------
# _ep_expected_identity(<name> <out_prefix>)
#
# The identity a stamp of node <name> must carry in this configure. Sets in the caller's scope
# <out_prefix>_hash (the Merkle hash of the node for the record/variant/sanitizer of
# ep_readiness_init()), <out_prefix>_toolchain_id (of the record), <out_prefix>_variant,
# <out_prefix>_sanitizer (both from ep_readiness_init()) and <out_prefix>_platform (of the record:
# the declared platform id, or `local`). An unknown node is a FATAL_ERROR (the graph is stale or the
# recipe name is wrong).
# ---------------------------------------------------------------------------
function (_ep_expected_identity name out_prefix)
    get_property(_init GLOBAL PROPERTY _EP_READY_INITIALIZED)
    if (NOT _init)
        message(
            FATAL_ERROR
                "[${name}] readiness identity requested before ep_readiness_init() was called")
    endif ()
    get_property(_graph GLOBAL PROPERTY _EP_READY_GRAPH)
    get_property(_root GLOBAL PROPERTY _EP_READY_ROOT)
    get_property(_rec GLOBAL PROPERTY _EP_READY_RECORD)
    get_property(_variant GLOBAL PROPERTY _EP_READY_VARIANT)
    get_property(_sanitizer GLOBAL PROPERTY _EP_READY_SANITIZER)
    # Another graph may have been loaded since: make ours the current one again (idempotent).
    _ep_graph_load_for("${_graph}" "${_root}")
    _epg_get(_present N_${name}_present)
    if (NOT _present)
        _epg_regen(_hint)
        message(
            FATAL_ERROR
                "[${name}] node '${name}' is not in the dependency graph ${_graph}; ${_hint}")
    endif ()
    ep_graph_hash(_hash ${name} ${_rec} "${_variant}" "${_sanitizer}")
    _epg_rec(_tc ${_rec} toolchain_id)
    _epg_rec(_platform ${_rec} platform)
    set(${out_prefix}_hash
        "${_hash}"
        PARENT_SCOPE)
    set(${out_prefix}_toolchain_id
        "${_tc}"
        PARENT_SCOPE)
    set(${out_prefix}_variant
        "${_variant}"
        PARENT_SCOPE)
    set(${out_prefix}_sanitizer
        "${_sanitizer}"
        PARENT_SCOPE)
    set(${out_prefix}_platform
        "${_platform}"
        PARENT_SCOPE)
endfunction ()

# ---------------------------------------------------------------------------
# _ep_stamp_read(<out_ok> <out_reason> <file> <out_prefix>)
#
# Reads the stamp <file>. <out_ok> is TRUE only for a well-formed `ep-stamp 2` marker (header, no
# duplicated key, no line without `=`); otherwise FALSE and <out_reason> says why. Exports only the
# closed key set name, version, hash, toolchain_id, variant, sanitizer, platform as
# <out_prefix>_<key>, and the list of those present as <out_prefix>_KEYS. Other keys are ignored
# (forward compatibility), so the content of a stamp can never overwrite a service variable such as
# <out_prefix>_KEYS. Never raises an error for a bad file.
# ---------------------------------------------------------------------------
function (_ep_stamp_read out_ok out_reason file out_prefix)
    set(_ok FALSE)
    set(_reason "")
    set(_known
        name
        version
        hash
        toolchain_id
        variant
        sanitizer
        platform)

    # file(STRINGS)/file(READ) raise a fatal error on an unreadable file; `cmake -E cat` reports it.
    execute_process(
        COMMAND "${CMAKE_COMMAND}" -E cat "${file}"
        RESULT_VARIABLE _rc
        OUTPUT_VARIABLE _text
        ERROR_VARIABLE _err
        TIMEOUT 60)
    if ("${_rc}" MATCHES "timeout")
        message(FATAL_ERROR "reading the stamp timed out: cmake -E cat ${file}")
    endif ()

    if (NOT "${_rc}" STREQUAL "0")
        string(STRIP "${_err}" _err)
        set(_reason "stamp is unreadable (${_rc}): ${_err}")
    else ()
        string(REPLACE "\r" "" _text "${_text}")
        string(STRIP "${_text}" _stripped)
        if ("${_stripped}" STREQUAL "")
            set(_reason "empty stamp")
        else ()
            string(REPLACE ";" "<semicolon>" _text "${_text}")
            string(REPLACE "\n" ";" _lines "${_text}")
            list(POP_FRONT _lines _first)
            if ("${_first}" MATCHES "^ep-stamp ([0-9]+)$")
                if (NOT "${CMAKE_MATCH_1}" STREQUAL "2")
                    set(_reason "header: stamp='${_first}' expected='ep-stamp 2'")
                endif ()
            elseif ("${_first}" MATCHES "^[a-z]+(-[a-z]+)*-stamp [0-9]+$")
                set(_reason "legacy stamp ('${_first}')")
            else ()
                set(_reason "header: stamp='${_first}' expected='ep-stamp 2'")
            endif ()
        endif ()
    endif ()

    set(_keys "")
    if ("${_reason}" STREQUAL "")
        set(_seen "")
        set(_problems "")
        foreach (_line IN LISTS _lines)
            if ("${_line}" STREQUAL "")
                continue()
            endif ()
            if (NOT "${_line}" MATCHES "^([A-Za-z0-9_]+)=(.*)$")
                list(APPEND _problems "line without key=value: '${_line}'")
                continue()
            endif ()
            set(_key "${CMAKE_MATCH_1}")
            if ("${_key}" IN_LIST _seen)
                list(APPEND _problems "duplicate key '${_key}'")
                continue()
            endif ()
            list(APPEND _seen "${_key}")
            if ("${_key}" IN_LIST _known)
                list(APPEND _keys "${_key}")
                set(_value_${_key} "${CMAKE_MATCH_2}")
            endif ()
        endforeach ()
        list(JOIN _problems "; " _reason)
    endif ()

    if ("${_reason}" STREQUAL "")
        set(_ok TRUE)
        foreach (_key IN LISTS _keys)
            set(${out_prefix}_${_key}
                "${_value_${_key}}"
                PARENT_SCOPE)
        endforeach ()
        set(${out_prefix}_KEYS
            "${_keys}"
            PARENT_SCOPE)
    endif ()
    set(${out_ok}
        ${_ok}
        PARENT_SCOPE)
    set(${out_reason}
        "${_reason}"
        PARENT_SCOPE)
endfunction ()

# ---------------------------------------------------------------------------
# _ep_stamp_matches(<out_ok> <out_reason> <file> <want_prefix>)
#
# Reads the stamp <file> (_ep_stamp_read) and compares it with the expected identity held in
# <want_prefix>_name, _version, _hash, _toolchain_id, _variant, _sanitizer and _platform. <out_ok>
# is TRUE only for a well-formed `ep-stamp 2` marker whose name, version, hash, toolchain_id,
# variant, sanitizer and platform all match; otherwise FALSE and <out_reason> lists every
# difference. A missing sanitizer= or platform= line is a difference, like a missing variant= line.
# Never raises an error for a bad file.
# ---------------------------------------------------------------------------
function (_ep_stamp_matches out_ok out_reason file want_prefix)
    set(_ok FALSE)
    _ep_stamp_read(_read_ok _reason "${file}" _got)

    if (_read_ok)
        set(_problems "")
        if (NOT "hash" IN_LIST _got_KEYS)
            list(APPEND _problems "legacy stamp: no hash= line")
        endif ()
        foreach (
            _field IN
            ITEMS name
                  version
                  hash
                  toolchain_id
                  variant
                  sanitizer
                  platform)
            set(_want "${${want_prefix}_${_field}}")
            if (NOT "${_field}" IN_LIST _got_KEYS)
                if (NOT "${_field}" STREQUAL "hash")
                    list(APPEND _problems
                         "${_field}: stamp has no ${_field}= line, expected='${_want}'")
                endif ()
            elseif (NOT "${_got_${_field}}" STREQUAL "${_want}")
                list(APPEND _problems "${_field}: stamp='${_got_${_field}}' expected='${_want}'")
            endif ()
        endforeach ()
        list(JOIN _problems "; " _reason)
    endif ()

    if ("${_reason}" STREQUAL "")
        set(_ok TRUE)
    endif ()
    set(${out_ok}
        ${_ok}
        PARENT_SCOPE)
    set(${out_reason}
        "${_reason}"
        PARENT_SCOPE)
endfunction ()

# ---------------------------------------------------------------------------
# _ep_scan_prefix_stamps(<out_diffs> <prefix> <requested> REQUIRE_FIELDS <ON|OFF>)
#
# Scans every `.ep-ready/*.stamp` of <prefix>. <requested> is the sanitizer marker of the configure
# (none, asan, tsan or asanqt, as in _EP_SANITIZER_MARKER). The sanitizer of the variant= line
# (ep_variant_sanitizer) and the sanitizer= line, when present, must equal <requested>. With
# REQUIRE_FIELDS ON a missing sanitizer= or platform= line is a difference and platform= must equal
# EP_PLATFORM. <out_diffs> is a list of lines `stamp .ep-ready/<file>: ..., expected ...`. A stamp
# that _ep_stamp_read rejects is skipped with REQUIRE_FIELDS OFF (ep_prefix_ready rejects it and the
# node is rebuilt) and is a difference with REQUIRE_FIELDS ON.
# ---------------------------------------------------------------------------
function (_ep_scan_prefix_stamps out_diffs prefix requested)
    cmake_parse_arguments(_sp "" "REQUIRE_FIELDS" "" ${ARGN})
    set(_diffs "")
    file(GLOB _stamps "${prefix}/.*ep-ready/*.stamp")
    foreach (_stamp IN LISTS _stamps)
        get_filename_component(_file "${_stamp}" NAME)
        set(_label "stamp .ep-ready/${_file}")
        _ep_stamp_read(_ok _reason "${_stamp}" _got)
        if (NOT _ok)
            if (_sp_REQUIRE_FIELDS)
                string(REPLACE ";" "," _reason "${_reason}")
                list(APPEND _diffs "${_label}: ${_reason}")
            endif ()
            continue()
        endif ()
        if ("variant" IN_LIST _got_KEYS)
            ep_variant_sanitizer(_variant_sanitizer "${_got_variant}")
            if (NOT "${_variant_sanitizer}" STREQUAL "${requested}")
                list(
                    APPEND
                    _diffs
                    "${_label}: variant='${_got_variant}' (sanitizer ${_variant_sanitizer}), expected sanitizer '${requested}'"
                )
            endif ()
        endif ()
        if ("sanitizer" IN_LIST _got_KEYS)
            if (NOT "${_got_sanitizer}" STREQUAL "${requested}")
                list(APPEND _diffs
                     "${_label}: sanitizer='${_got_sanitizer}', expected '${requested}'")
            endif ()
        elseif (_sp_REQUIRE_FIELDS)
            list(APPEND _diffs "${_label}: no sanitizer= line, expected '${requested}'")
        endif ()
        if (_sp_REQUIRE_FIELDS)
            if (NOT "platform" IN_LIST _got_KEYS)
                list(APPEND _diffs "${_label}: no platform= line, expected '${EP_PLATFORM}'")
            elseif (NOT "${_got_platform}" STREQUAL "${EP_PLATFORM}")
                list(APPEND _diffs
                     "${_label}: platform='${_got_platform}', expected '${EP_PLATFORM}'")
            endif ()
        endif ()
    endforeach ()
    set(${out_diffs}
        "${_diffs}"
        PARENT_SCOPE)
endfunction ()

# ---------------------------------------------------------------------------
# ep_check_prebuilt_stamps(PREFIX <prefix>)
#
# Phase 2 of the prebuilt verification: every `.ep-ready/*.stamp` of <prefix> must be a stamp of a
# node of the dependency graph and, for a node built in this configure, must match the expected
# identity (_ep_stamp_matches against _ep_expected_identity: hash, toolchain_id, variant, sanitizer,
# platform). The version is taken from the stamp itself: the hash covers every pin of the node, so
# another version gives another hash. A node that is not built here (SYSTEM/OFF) is skipped with a
# STATUS line. All differences are reported in one FATAL_ERROR. Does nothing for an empty prefix.
# ---------------------------------------------------------------------------
function (ep_check_prebuilt_stamps)
    cmake_parse_arguments(_cp "" "PREFIX" "" ${ARGN})
    if ("${_cp_PREFIX}" STREQUAL "")
        return()
    endif ()
    get_property(_graph GLOBAL PROPERTY _EP_READY_GRAPH)
    get_property(_root GLOBAL PROPERTY _EP_READY_ROOT)
    get_property(_rec GLOBAL PROPERTY _EP_READY_RECORD)
    get_property(_variant GLOBAL PROPERTY _EP_READY_VARIANT)
    _ep_graph_load_for("${_graph}" "${_root}")
    set(_diffs "")
    file(GLOB _stamps "${_cp_PREFIX}/.*ep-ready/*.stamp")
    foreach (_stamp IN LISTS _stamps)
        get_filename_component(_id "${_stamp}" NAME_WE)
        get_filename_component(_file "${_stamp}" NAME)
        _epg_get(_present N_${_id}_present)
        if (NOT _present)
            list(
                APPEND
                _diffs
                "stamp .ep-ready/${_file}: node '${_id}' is not in the dependency graph, cannot be verified"
            )
            continue()
        endif ()
        ep_graph_node_built(_built ${_id} ${_rec})
        if (NOT _built)
            message(
                STATUS
                    "[ExternalDeps] prebuilt stamp ${_id}: node is not built here (SYSTEM/OFF), skipped"
            )
            continue()
        endif ()
        _ep_expected_identity(${_id} _want)
        set(_want_name "${_id}")
        _ep_stamp_read(_read_ok _read_reason "${_stamp}" _got)
        if (NOT _read_ok)
            string(REPLACE ";" "," _read_reason "${_read_reason}")
            list(APPEND _diffs "stamp .ep-ready/${_file}: ${_read_reason}")
            continue()
        endif ()
        set(_want_version "${_got_version}")
        _ep_stamp_matches(_ok _reason "${_stamp}" _want)
        if (NOT _ok)
            string(REPLACE ";" "," _reason "${_reason}")
            list(APPEND _diffs "stamp .ep-ready/${_file}: ${_reason}")
        endif ()
    endforeach ()
    if (_diffs)
        list(JOIN _diffs "\n  " _text)
        message(
            FATAL_ERROR
                "[ExternalDeps] EP_PREBUILT_PREFIX ${_cp_PREFIX} does not match this configure:\n  ${_text}\nuse a prefix built for variant ${_variant} or pass -UEP_PREBUILT_PREFIX"
        )
    endif ()
endfunction ()

# ---------------------------------------------------------------------------
# ep_prefix_ready(<name> <version> <out_var> [REASON <reason_var>])
#
# Checks whether the marker `.ep-ready/<name>.stamp` exists in the EXTERNAL_INSTALL_PREFIX prefix
# AND carries the expected identity of node <name> (pinned <version>, graph hash, toolchain id,
# variant, sanitizer, platform). Writes TRUE/FALSE to <out_var>.
#
# REASON <reason_var> receives the text of the diagnostic ("" when the marker is ready).
#
# <version> is mandatory and non-empty (otherwise a FATAL_ERROR guard fires). <name> must be a node
# of the dependency graph (otherwise a FATAL_ERROR that points at the generator).
#
# If EXTERNAL_INSTALL_PREFIX is empty, read-only, or does not exist - returns FALSE (does not fail).
#
# Three branches: - no marker (or the marker path is a directory): FALSE; if the `.ep-ready`
# directory exists (the mechanism is alive, but this particular dependency is "half-ready") - prints
# a diagnostic line `[<name>] readiness marker ... is missing...` (loud diagnostics). If there is no
# directory (empty prefix) - stays silent (a marker per dependency would be noise: many identical
# lines). - marker exists and matches: TRUE, no message (by design silent). - marker exists but
# differs/is malformed/unreadable: FALSE + a diagnostic line naming the node, the marker path and
# every differing field with both values.
# ---------------------------------------------------------------------------
function (ep_prefix_ready name version out_var)
    cmake_parse_arguments(_pr "" "REASON" "" ${ARGN})
    set(_diagnostic "")
    if (version STREQUAL "")
        message(
            FATAL_ERROR
                "[${name}] ep_prefix_ready: version not provided — see deps-build/cmake/Versions.cmake"
        )
    endif ()

    _ep_expected_identity(${name} _want)
    set(_want_name "${name}")
    set(_want_version "${version}")

    set(_ready FALSE)
    set(_marker_path "${EXTERNAL_INSTALL_PREFIX}/.ep-ready/${name}.stamp")

    # file(TIMESTAMP) uses stat(): unlike EXISTS (which tests readability) it also sees a stamp that
    # exists but cannot be read, so that case reports the reason instead of "missing".
    file(TIMESTAMP "${_marker_path}" _marker_timestamp)
    if (NOT "${_marker_timestamp}" STREQUAL "" AND NOT IS_DIRECTORY "${_marker_path}")
        _ep_stamp_matches(_ok _reason "${_marker_path}" _want)
        if (_ok)
            set(_ready TRUE)
        else ()
            set(_diagnostic "stamp ${_marker_path} does not match: ${_reason}")
            message(
                STATUS
                    "[${name}] readiness stamp ${_marker_path} does not match: ${_reason} — artifacts will not be reused, dependency will be rebuilt"
            )
        endif ()
    else ()
        set(_diagnostic "readiness marker ${_marker_path} is missing")
        # Loud diagnostics only if the mechanism is already activated (.ep-ready/ exists)
        if (IS_DIRECTORY "${EXTERNAL_INSTALL_PREFIX}/.ep-ready")
            message(
                STATUS
                    "[${name}] readiness marker at ${_marker_path} "
                    "is missing — artifacts will not be reused, dependency will be declared as ExternalProject"
            )
        endif ()
    endif ()

    set(${out_var}
        ${_ready}
        PARENT_SCOPE)
    if (NOT "${_pr_REASON}" STREQUAL "")
        set(${_pr_REASON}
            "${_diagnostic}"
            PARENT_SCOPE)
    endif ()
endfunction ()

# ---------------------------------------------------------------------------
# ep_mark_ready_command(<out_var> <name> <version>)
#
# Builds the COMMAND list that writes the marker `.ep-ready/<name>.stamp` (via EpWriteStamp.cmake -
# the single place that writes the format). The expected identity (hash, toolchain id, variant,
# sanitizer, platform) is computed here, at configure time, and passed to the writer. The result is
# stored in <out_var> in a form ready to be added to the INSTALL_COMMAND of an EP target:
# INSTALL_COMMAND ... ${_mark_cmd}
#
# <version> is mandatory and non-empty (otherwise a FATAL_ERROR guard fires); it is written into the
# marker and later compared by ep_prefix_ready() with the pinned version.
# ---------------------------------------------------------------------------
function (ep_mark_ready_command out_var name version)
    if (version STREQUAL "")
        message(
            FATAL_ERROR
                "[${name}] ep_mark_ready_command: version not provided — see deps-build/cmake/Versions.cmake"
        )
    endif ()

    _ep_expected_identity(${name} _want)

    set(${out_var}
        COMMAND
        ${CMAKE_COMMAND}
        "-DEP_STAMP_FILE=${EXTERNAL_INSTALL_PREFIX}/.ep-ready/${name}.stamp"
        "-DEP_STAMP_NAME=${name}"
        "-DEP_STAMP_VERSION=${version}"
        "-DEP_STAMP_HASH=${_want_hash}"
        "-DEP_STAMP_TOOLCHAIN_ID=${_want_toolchain_id}"
        "-DEP_STAMP_VARIANT=${_want_variant}"
        "-DEP_STAMP_SANITIZER=${_want_sanitizer}"
        "-DEP_STAMP_PLATFORM=${_want_platform}"
        -P
        "${CMAKE_CURRENT_FUNCTION_LIST_DIR}/EpWriteStamp.cmake"
        PARENT_SCOPE)
endfunction ()

# ---------------------------------------------------------------------------
# ep_forget_prefix_cache_vars(<name_regex> [<name_regex>…])
#
# Removes from CMakeCache.txt the variables whose names match ANY of the passed regexes AND whose
# value STARTS WITH EXTERNAL_INSTALL_PREFIX (compared via string(FIND ... EQUAL 0) after normalizing
# `\`->`/` - not a regex, so the path need not be escaped).
#
# Variadic: ep_forget_prefix_cache_vars("^OPENSSL_" "^LIB_EAY" "^SSL_EAY") removes all variables
# whose names match ANY of these three regexes.
#
# Every removal is logged via message(STATUS).
#
# Used to handle a stale cache value of a find module: ep_forget_prefix_cache_vars("^ICU_") #
# LibICU.cmake
# ---------------------------------------------------------------------------
function (ep_forget_prefix_cache_vars)
    # ARGV holds the list of regexes
    set(_regexes ${ARGV})

    # Get all cache variables
    get_cmake_property(_cache_vars CACHE_VARIABLES)

    foreach (_var IN LISTS _cache_vars)
        # Check whether the variable name matches any regex
        set(_name_matches FALSE)
        foreach (_regex IN LISTS _regexes)
            if (_var MATCHES "${_regex}")
                set(_name_matches TRUE)
                break()
            endif ()
        endforeach ()

        if (_name_matches)
            # Get the variable value
            get_property(
                _value
                CACHE "${_var}"
                PROPERTY VALUE)

            # Normalize prefix and value: \ -> /
            string(REPLACE "\\" "/" _normalized_prefix "${EXTERNAL_INSTALL_PREFIX}")
            string(REPLACE "\\" "/" _normalized_value "${_value}")

            # Check that the value starts with the prefix AT A DIRECTORY BOUNDARY: a bare
            # string(FIND) EQUAL 0 would also match "<prefix>-old/include" (a different directory
            # with the same prefix string). Compare either an exact match or a match with "/" right
            # after the prefix.
            set(_prefix_boundary_matches FALSE)
            if (_normalized_value STREQUAL _normalized_prefix)
                set(_prefix_boundary_matches TRUE)
            else ()
                string(FIND "${_normalized_value}" "${_normalized_prefix}/" _pos)
                if (_pos EQUAL 0)
                    set(_prefix_boundary_matches TRUE)
                endif ()
            endif ()

            if (_prefix_boundary_matches)
                # Remove the variable from the cache
                unset("${_var}" CACHE)
                message(
                    STATUS
                        "[ep_forget_prefix_cache_vars] Removed ${_var} (value pointed into EP prefix)"
                )
            endif ()
        endif ()
    endforeach ()
endfunction ()
