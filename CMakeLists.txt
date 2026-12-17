# deps-build/CMakeLists.txt
#
# Standalone entry of the dependency build: configures every declared ExternalProject and writes
# <build>/ep-targets.tsv (one "<id>\t<SOURCE_DIR>" row per declared node, in dependency order).
#
# Required: -DCMAKE_BUILD_TYPE=<leg build type>, -DEXTERNAL_INSTALL_PREFIX=<prefix>,
# -DEP_SOURCES_DIR=<sources>; the <LIB>_SOURCE variables select the nodes (see cmake/Lib*.cmake).

cmake_minimum_required(VERSION 3.28)
project(deps-build C CXX)

set(SUPERBUILD ON)
set(EP_BUILD_GUI ON)
set(EP_BUILD_TESTS ON)
set(EP_BUILD_BENCHMARKS ON)
set(CMAKE_CXX_STANDARD 23)

if (NOT CMAKE_BUILD_TYPE)
    message(FATAL_ERROR "[deps-build] pass -DCMAKE_BUILD_TYPE (the leg build_type)")
endif ()

include("${CMAKE_CURRENT_SOURCE_DIR}/cmake/ExternalDeps.cmake")

# Declared EP nodes in include order; dependencies not yet listed are emitted before their
# dependent.
get_property(_db_include_order GLOBAL PROPERTY EP_INCLUDE_ORDER)

if (NOT EXISTS "${EP_GRAPH_FILE}")
    message(FATAL_ERROR "[deps-build] graph file not found: ${EP_GRAPH_FILE}")
endif ()
file(READ "${EP_GRAPH_FILE}" _db_graph)

# _db_node_info(<id> <out_target> <out_deps>): EP target and dependency ids of a graph node.
function (_db_node_info id out_target out_deps)
    string(
        JSON
        _target
        ERROR_VARIABLE
        _err
        GET
        "${_db_graph}"
        nodes
        "${id}"
        target)
    if (_err)
        message(FATAL_ERROR "[deps-build] ${EP_GRAPH_FILE}: node '${id}' target: ${_err}")
    endif ()
    set(_deps "")
    string(
        JSON
        _deps_json
        ERROR_VARIABLE
        _err
        GET
        "${_db_graph}"
        nodes
        "${id}"
        deps)
    if (_err)
        message(FATAL_ERROR "[deps-build] ${EP_GRAPH_FILE}: node '${id}' deps: ${_err}")
    endif ()
    string(JSON _count ERROR_VARIABLE _err LENGTH "${_deps_json}")
    if (_err)
        message(FATAL_ERROR "[deps-build] ${EP_GRAPH_FILE}: node '${id}' deps: ${_err}")
    endif ()
    if (_count GREATER 0)
        math(EXPR _last "${_count} - 1")
        foreach (_i RANGE ${_last})
            string(
                JSON
                _dep
                ERROR_VARIABLE
                _err
                GET
                "${_deps_json}"
                ${_i}
                to)
            if (_err)
                message(
                    FATAL_ERROR "[deps-build] ${EP_GRAPH_FILE}: node '${id}' deps[${_i}]: ${_err}")
            endif ()
            list(APPEND _deps "${_dep}")
        endforeach ()
    endif ()
    set(${out_target}
        "${_target}"
        PARENT_SCOPE)
    set(${out_deps}
        "${_deps}"
        PARENT_SCOPE)
endfunction ()

# Depth-first emission: declared dependencies first, then the node itself. The result is kept in a
# global property because the recursion cannot return a list through nested function scopes.
set_property(GLOBAL PROPERTY _DB_ORDERED "")
function (_db_emit id)
    get_property(_ordered GLOBAL PROPERTY _DB_ORDERED)
    if (id IN_LIST _ordered)
        return()
    endif ()
    _db_node_info("${id}" _target _deps)
    if (NOT TARGET "${_target}")
        return()
    endif ()
    foreach (_dep IN LISTS _deps)
        _db_emit("${_dep}")
    endforeach ()
    set_property(GLOBAL APPEND PROPERTY _DB_ORDERED "${id}")
endfunction ()

foreach (_db_id IN LISTS _db_include_order)
    _db_emit("${_db_id}")
endforeach ()
get_property(_db_ordered GLOBAL PROPERTY _DB_ORDERED)

# Every declared node must have been reached by the walk.
string(JSON _db_node_count LENGTH "${_db_graph}" nodes)
math(EXPR _db_last "${_db_node_count} - 1")
foreach (_db_i RANGE ${_db_last})
    string(JSON _db_id MEMBER "${_db_graph}" nodes ${_db_i})
    _db_node_info("${_db_id}" _db_target _db_unused)
    if (TARGET "${_db_target}" AND NOT _db_id IN_LIST _db_ordered)
        message(
            FATAL_ERROR "[deps-build] declared node '${_db_id}' is missing from the include order")
    endif ()
endforeach ()

ep_graph_check_include_order("${_db_ordered}")

set(_db_tsv "")
foreach (_db_id IN LISTS _db_ordered)
    _db_node_info("${_db_id}" _db_target _db_unused)
    ExternalProject_Get_Property(${_db_target} SOURCE_DIR)
    string(APPEND _db_tsv "${_db_id}\t${SOURCE_DIR}\n")
endforeach ()
file(WRITE "${CMAKE_BINARY_DIR}/ep-targets.tsv" "${_db_tsv}")
