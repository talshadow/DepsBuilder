# deps-build/cmake/EpVerifyGitCommit.cmake
#
# cmake -P script: compares the HEAD of a git checkout with the expected commit SHA. A git tag is
# movable, a commit is content-addressed (submodule commits are pinned by the parent commit too), so
# this check is the equivalent of SHA256 for EPs built from a git tag rather than from a tarball.
#
# Usage: cmake -DSOURCE_DIR=<path> -DEXPECTED_COMMIT=<sha> -DEP_NAME=<name> -P
# EpVerifyGitCommit.cmake

foreach (_evgc_var SOURCE_DIR EXPECTED_COMMIT EP_NAME)
    if (NOT DEFINED ${_evgc_var} OR "${${_evgc_var}}" STREQUAL "")
        message(FATAL_ERROR "[EpVerifyGitCommit] ${_evgc_var} is not set")
    endif ()
endforeach ()

# A bare `git` is not usable: this script is run by cmake -P in the ExternalProject build step,
# where ninja on Windows runs the command through cmd.exe with the PATH of the toolchain activation
# (ci-winlibs-mcf-env.sh/env-windows-mingw.ps1) - git is deliberately absent from that PATH (minimal
# MSYS2). So git is resolved the same way as in cmake/Version.cmake.
find_package(Git QUIET)
if (NOT Git_FOUND)
    message(FATAL_ERROR "[EpVerifyGitCommit] Git not found (find_package(Git))")
endif ()

execute_process(
    COMMAND ${GIT_EXECUTABLE} rev-parse HEAD
    WORKING_DIRECTORY "${SOURCE_DIR}"
    RESULT_VARIABLE _evgc_rc
    OUTPUT_VARIABLE _evgc_head
    ERROR_VARIABLE _evgc_err
    OUTPUT_STRIP_TRAILING_WHITESPACE)
if (NOT _evgc_rc EQUAL 0)
    message(FATAL_ERROR "[${EP_NAME}] git rev-parse HEAD in ${SOURCE_DIR} failed: ${_evgc_err}")
endif ()
if (NOT _evgc_head STREQUAL EXPECTED_COMMIT)
    message(
        FATAL_ERROR
            "[${EP_NAME}] HEAD ${_evgc_head} != expected ${EXPECTED_COMMIT} — tag moved or sources replaced"
    )
endif ()
message(STATUS "[${EP_NAME}] commit ${_evgc_head} matches the pinned one")
