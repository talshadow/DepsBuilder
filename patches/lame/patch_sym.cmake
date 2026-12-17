# deps-build/patches/lame/patch_sym.cmake
#
# Called via ExternalProject PATCH_COMMAND with -DSYM_FILE=<path>.
#
# Removes lame_init_old from libmp3lame.sym. That symbol is only compiled when HAVE_MPGLIB is set;
# macOS and Windows linkers require every symbol listed in the .sym export file to be defined —
# omitting it allows a shared-library build to succeed on all platforms.
#
# Optional -DNASM_MAKEFILE_IN=<path to libmp3lame/i386/Makefile.in>: lame's .nas.o/.nas.lo suffix
# rules list prerequisites ("$< nasm.h"), which GNU make 4.4+ reports as "warning: ignoring
# prerequisites on suffix rule definition" on every make run. The prerequisites are dropped; the
# rules (used only by --enable-nasm builds) keep their recipes.

if (NOT DEFINED SYM_FILE)
    message(FATAL_ERROR "patch_sym.cmake: SYM_FILE not set")
endif ()

if (NOT EXISTS "${SYM_FILE}")
    message(WARNING "patch_sym.cmake: ${SYM_FILE} not found — skipping")
    return()
endif ()

file(READ "${SYM_FILE}" _content)
string(REGEX REPLACE "[^\n]*lame_init_old[^\n]*\n?" "" _content "${_content}")
file(WRITE "${SYM_FILE}" "${_content}")
message(STATUS "patch_sym: removed lame_init_old from ${SYM_FILE}")

if (DEFINED NASM_MAKEFILE_IN AND EXISTS "${NASM_MAKEFILE_IN}")
    file(READ "${NASM_MAKEFILE_IN}" _mk)
    string(REGEX REPLACE "(\n\\.nas\\.l?o:)[^\n]*" "\\1" _mk "${_mk}")
    file(WRITE "${NASM_MAKEFILE_IN}" "${_mk}")
    message(STATUS "patch_sym: dropped suffix-rule prerequisites in ${NASM_MAKEFILE_IN}")
endif ()
