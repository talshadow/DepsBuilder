# deps-build/patches/vorbis/patch_def.cmake
#
# Called via ExternalProject PATCH_COMMAND with -DWIN32_DIR=<path>.
#
# Removes bare "LIBRARY" lines (without a DLL name) from vorbis DEF files. MinGW's ld rejects
# "LIBRARY" with no argument; the directive is optional — when absent the linker derives the DLL
# name from the -o argument.

if (NOT DEFINED WIN32_DIR)
    message(FATAL_ERROR "patch_def.cmake: WIN32_DIR not set")
endif ()

foreach (_def vorbis.def vorbisenc.def vorbisfile.def)
    set(_path "${WIN32_DIR}/${_def}")
    if (NOT EXISTS "${_path}")
        message(STATUS "patch_def: ${_def} not found — skipping")
        continue()
    endif ()
    file(READ "${_path}" _content)
    # Remove lines that are exactly "LIBRARY" (optionally followed by whitespace)
    string(REGEX REPLACE "(^|\n)LIBRARY[ \t]*(\n|$)" "\\1\\2" _content "${_content}")
    file(WRITE "${_path}" "${_content}")
    message(STATUS "patch_def: removed bare LIBRARY from ${_def}")
endforeach ()
