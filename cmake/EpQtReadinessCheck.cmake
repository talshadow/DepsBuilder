# deps-build/cmake/EpQtReadinessCheck.cmake
#
# cmake -P build-time readiness check for QT_SOURCE=BUILD (third-party EP build moved out of CMake
# configure into the `cmake --build` phase). Runs as the last step of the including project's
# third-party target (root CMakeLists.txt): after `cmake --build` finishes the Qt-EP targets
# declared by LibQt.cmake, this script proves Qt is actually fully installed before the next
# configure is told it is safe to re-run — closing the "no-op build -> silently stays in bootstrap
# forever" failure path (stamp files present but EXTERNAL_INSTALL_PREFIX emptied by hand).
#
# Not find_package: creating imported targets is unavailable in `cmake -P` mode, so Qt6Config.cmake
# would simply not run there — the check relies only on EXISTS/file(READ) of the fixed lib/cmake/...
# layout of our own ExternalProject_Add (INSTALL_LIBDIR is not overridden).
#
# Usage: cmake -DEP_QT_VERSION=<ver> -DEP_QT_PREFIXES=<a|b|...> -DEP_QT_COMPONENTS=<C1|C2|...>
# [-DEP_QT_HOST_PREFIX=<prefix> -DEP_QT_HOST_COMPONENTS=<C1|C2|...>] -P EpQtReadinessCheck.cmake
# Separator "|" (not ";"): a ";"-list inside a -D argument of add_custom_target(COMMAND ...) is
# split into separate command-line arguments.
#
# The optional EP_QT_HOST_PREFIX/EP_QT_HOST_COMPONENTS pair (cross-build: host Qt with tools) is
# checked with the same logic as the target, with the diagnostic "host Qt". Setting only one of the
# pair is an error. The check lives in a function that returns the error text via an out variable
# (FATAL_ERROR inside a function would print the CMake Call Stack); message(FATAL_ERROR) is used
# only at top level.
#
# Not registered as a target in the build — addressed by absolute path from CMakeLists.txt
# (EP_THIRDPARTY_READY_CHECK_COMMAND, LibQt.cmake).

# ---------------------------------------------------------------------------
# _qrc_check(label prefixes_piped components_piped out_error) label -- "" for target, "host " for
# host (inserted before "Qt" in the error text). Does not raise FATAL: on success out_error = "",
# otherwise the error text.
# ---------------------------------------------------------------------------
function (_qrc_check label prefixes_piped components_piped out_error)
    string(REPLACE "|" ";" _qrc_prefixes "${prefixes_piped}")
    string(REPLACE "|" ";" _qrc_components "${components_piped}")

    # --- collect ALL prefixes where lib/cmake/Qt6/Qt6ConfigVersion.cmake (or the file it includes,
    # Qt6ConfigVersionImpl.cmake -- where a real official/EP-built Qt keeps `set(PACKAGE_VERSION
    # ...)`) contains the exact version -- candidates are checked in turn below ---
    set(_qrc_version_prefixes "")
    foreach (_qrc_p IN LISTS _qrc_prefixes)
        set(_qrc_version_file "${_qrc_p}/lib/cmake/Qt6/Qt6ConfigVersion.cmake")
        set(_qrc_version_impl_file "${_qrc_p}/lib/cmake/Qt6/Qt6ConfigVersionImpl.cmake")
        set(_qrc_version_text "")
        if (EXISTS "${_qrc_version_file}")
            file(READ "${_qrc_version_file}" _qrc_version_text)
        endif ()
        if (EXISTS "${_qrc_version_impl_file}")
            file(READ "${_qrc_version_impl_file}" _qrc_version_impl_text)
            string(APPEND _qrc_version_text "${_qrc_version_impl_text}")
        endif ()
        string(FIND "${_qrc_version_text}" "set(PACKAGE_VERSION \"${EP_QT_VERSION}\")" _qrc_ver_pos)
        if (NOT _qrc_ver_pos EQUAL -1)
            list(APPEND _qrc_version_prefixes "${_qrc_p}")
        endif ()
    endforeach ()

    if (NOT _qrc_version_prefixes)
        set(${out_error}
            "${label}Qt ${EP_QT_VERSION} is not fully installed under ${prefixes_piped}; no candidate prefix confirms version ${EP_QT_VERSION}. Check the corresponding <module>_ep build log, then re-run 'cmake --build'."
            PARENT_SCOPE)
        return()
    endif ()

    # --- for each version-confirmed candidate (in order of appearance) check ALL components ONLY
    # under that prefix -- component lookup never leaves its own candidate, otherwise a component
    # from another, non-version-confirmed prefix would be wrongly accepted ---
    set(_qrc_accepted "")
    set(_qrc_first_prefix "")
    set(_qrc_first_missing "")
    foreach (_qrc_p IN LISTS _qrc_version_prefixes)
        set(_qrc_missing "")
        foreach (_qrc_c IN LISTS _qrc_components)
            if (NOT EXISTS "${_qrc_p}/lib/cmake/Qt6${_qrc_c}/Qt6${_qrc_c}Config.cmake")
                list(APPEND _qrc_missing "${_qrc_c}")
            endif ()
        endforeach ()
        if (NOT _qrc_first_prefix)
            set(_qrc_first_prefix "${_qrc_p}")
            set(_qrc_first_missing "${_qrc_missing}")
        endif ()
        if (NOT _qrc_missing)
            set(_qrc_accepted "${_qrc_p}")
            break()
        endif ()
    endforeach ()

    if (NOT _qrc_accepted)
        set(${out_error}
            "${label}Qt ${EP_QT_VERSION} is not fully installed under ${_qrc_first_prefix}; missing components: ${_qrc_first_missing}. Check the corresponding <module>_ep build log, then re-run 'cmake --build'."
            PARENT_SCOPE)
        return()
    endif ()

    set(${out_error}
        ""
        PARENT_SCOPE)
endfunction ()

if (NOT DEFINED EP_QT_VERSION
    OR EP_QT_VERSION STREQUAL ""
    OR NOT DEFINED EP_QT_PREFIXES
    OR EP_QT_PREFIXES STREQUAL ""
    OR NOT DEFINED EP_QT_COMPONENTS
    OR EP_QT_COMPONENTS STREQUAL "")
    message(
        FATAL_ERROR
            "EpQtReadinessCheck: EP_QT_VERSION/EP_QT_PREFIXES/EP_QT_COMPONENTS must all be set")
endif ()

set(_qrc_has_host_prefix FALSE)
set(_qrc_has_host_components FALSE)
if (DEFINED EP_QT_HOST_PREFIX AND NOT EP_QT_HOST_PREFIX STREQUAL "")
    set(_qrc_has_host_prefix TRUE)
endif ()
if (DEFINED EP_QT_HOST_COMPONENTS AND NOT EP_QT_HOST_COMPONENTS STREQUAL "")
    set(_qrc_has_host_components TRUE)
endif ()
if (NOT _qrc_has_host_prefix STREQUAL _qrc_has_host_components)
    message(
        FATAL_ERROR
            "EpQtReadinessCheck: EP_QT_HOST_PREFIX and EP_QT_HOST_COMPONENTS must be set together")
endif ()

_qrc_check("" "${EP_QT_PREFIXES}" "${EP_QT_COMPONENTS}" _qrc_err)
if (_qrc_err)
    message(FATAL_ERROR "${_qrc_err}")
endif ()

if (_qrc_has_host_prefix)
    _qrc_check("host " "${EP_QT_HOST_PREFIX}" "${EP_QT_HOST_COMPONENTS}" _qrc_err)
    if (_qrc_err)
        message(FATAL_ERROR "${_qrc_err}")
    endif ()
endif ()

message(
    STATUS
        "[SuperBuild] Third-party ready -- re-run configure (cmake --preset <your preset>) to get application targets"
)
