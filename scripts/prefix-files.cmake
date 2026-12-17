# deps-build/scripts/prefix-files.cmake
#
# Lists the files of an install prefix: cmake -DPREFIX=<dir> -DOUT=<file> -P prefix-files.cmake
#
# Output rows are sorted, tab separated, with paths relative to PREFIX and forward slashes.
#
# A regular file gives "<rel>, size, mtime" (mtime in epoch seconds, UTC); a symbolic link gives
# "<rel>, link, target" and its size is never read. The lock and sanitizer marker files are skipped
# before any attribute is read.

cmake_minimum_required(VERSION 3.28)

foreach (_pf_param IN ITEMS PREFIX OUT)
    if (NOT DEFINED ${_pf_param} OR "${${_pf_param}}" STREQUAL "")
        message(FATAL_ERROR "[prefix-files] missing parameter ${_pf_param}")
    endif ()
endforeach ()
if (NOT IS_DIRECTORY "${PREFIX}")
    message(FATAL_ERROR "[prefix-files] PREFIX is not a directory: ${PREFIX}")
endif ()

set(_pf_skip .superbuild.lock .ep-tsan .ep-asan)

file(
    GLOB_RECURSE _pf_files
    LIST_DIRECTORIES false
    RELATIVE "${PREFIX}"
    "${PREFIX}/*" "${PREFIX}/.*")

set(_pf_rows "")
foreach (_pf_rel IN LISTS _pf_files)
    if (_pf_rel IN_LIST _pf_skip)
        continue()
    endif ()
    set(_pf_abs "${PREFIX}/${_pf_rel}")
    if (IS_SYMLINK "${_pf_abs}")
        file(READ_SYMLINK "${_pf_abs}" _pf_target)
        list(APPEND _pf_rows "${_pf_rel}\tlink\t${_pf_target}")
    else ()
        file(SIZE "${_pf_abs}" _pf_size)
        file(TIMESTAMP "${_pf_abs}" _pf_mtime "%s" UTC)
        list(APPEND _pf_rows "${_pf_rel}\t${_pf_size}\t${_pf_mtime}")
    endif ()
endforeach ()

list(SORT _pf_rows)
list(JOIN _pf_rows "\n" _pf_text)
if (_pf_text)
    string(APPEND _pf_text "\n")
endif ()
file(WRITE "${OUT}" "${_pf_text}")
