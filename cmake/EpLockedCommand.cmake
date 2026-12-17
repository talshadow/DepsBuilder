# deps-build/cmake/EpLockedCommand.cmake
#
# cmake -P script for build-time serialization of ExternalProject steps (install/patch) that mutate
# shared resources (EXTERNAL_INSTALL_PREFIX, EP_SOURCES_DIR). Every ExternalProject step runs in a
# SEPARATE process - file(LOCK) per-process semantics therefore work correctly between steps of
# different trees.
#
# Usage: cmake -DLOCK_FILE=<path> -DSTEP_NAME=<name> -P EpLockedCommand.cmake -- <command...>
#        [AND_THEN <command...>]...
# Commands separated by the AND_THEN token run in order under one lock hold; the first failure stops.
#
# Not registered as a build target - addressed by an absolute path from ExternalProject_Add(...
# INSTALL_COMMAND ...).

if (NOT DEFINED LOCK_FILE OR LOCK_FILE STREQUAL "")
    message(FATAL_ERROR "[EpLockedCommand] LOCK_FILE is not set")
endif ()
if (NOT DEFINED STEP_NAME OR STEP_NAME STREQUAL "")
    message(FATAL_ERROR "[EpLockedCommand] STEP_NAME is not set")
endif ()

# CMAKE_ARGV0..CMAKE_ARGC-1 includes all arguments of `cmake -P ... -- <command>`. The command is
# everything after "--".
math(EXPR _elc_last "${CMAKE_ARGC} - 1")
set(_elc_n 0)
set(_elc_cmd "")
set(_elc_found_sep FALSE)
foreach (_elc_i RANGE ${_elc_last})
    set(_elc_arg "${CMAKE_ARGV${_elc_i}}")
    if (_elc_found_sep AND _elc_arg STREQUAL "AND_THEN")
        set(_elc_cmd_${_elc_n} "${_elc_cmd}")
        math(EXPR _elc_n "${_elc_n} + 1")
        set(_elc_cmd "")
    elseif (_elc_found_sep)
        list(APPEND _elc_cmd "${_elc_arg}")
    elseif (_elc_arg STREQUAL "--")
        set(_elc_found_sep TRUE)
    endif ()
endforeach ()
unset(_elc_arg)
unset(_elc_i)
unset(_elc_last)
set(_elc_cmd_${_elc_n} "${_elc_cmd}")
math(EXPR _elc_n "${_elc_n} + 1")
math(EXPR _elc_last_cmd "${_elc_n} - 1")
foreach (_elc_k RANGE ${_elc_last_cmd})
    if (_elc_cmd_${_elc_k} STREQUAL "")
        message(FATAL_ERROR "[EpLockedCommand] Empty command (after '--' or around AND_THEN)")
    endif ()
endforeach ()

file(
    LOCK "${LOCK_FILE}"
    GUARD PROCESS
    TIMEOUT 3600
    RESULT_VARIABLE _elc_lock_rc)
if (NOT _elc_lock_rc EQUAL 0)
    message(FATAL_ERROR "[${STEP_NAME}] Failed to acquire lock ${LOCK_FILE} (rc=${_elc_lock_rc})")
endif ()

foreach (_elc_k RANGE ${_elc_last_cmd})
    execute_process(COMMAND ${_elc_cmd_${_elc_k}} RESULT_VARIABLE _elc_rc)
    if (NOT _elc_rc EQUAL 0)
        message(FATAL_ERROR
                "[${STEP_NAME}] Command exited with code ${_elc_rc}: ${_elc_cmd_${_elc_k}}")
    endif ()
endforeach ()
