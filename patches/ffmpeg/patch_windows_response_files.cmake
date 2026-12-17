# deps-build/patches/ffmpeg/patch_windows_response_files.cmake
#
# Called via ExternalProject PATCH_COMMAND with -DFFMPEG_SRC_DIR=<path> (mingw-rd only). GNU Make
# (both tested Windows ports, ezwinports and the WinLibs-bundled mingw32-make, with identical
# behavior) truncates a very long recipe line (hundreds of .o files for libavcodec/libavformat,
# >8000 characters) at the command-line limit before passing it to bash.exe: the last file name
# loses its ".o" suffix, and `compat/windows/makedef` ("Object does not exist: libavcodec/flvdec")
# and the ld.exe linker ("cannot find libavcod") fail identically. Verified manually (two
# independent make.exe): not a race condition, reproduces deterministically on the same object every
# time.
#
# The fix is response files (`@file`), the standard workaround for the command-line length limit: 1.
# compat/windows/makedef is taught to read the object list from @file instead of "$@" literally. 2.
# configure: SLIB_CREATE_DEF_CMD (which generates ffbuild/config.mak) writes $(OBJS) into a response
# file via the make function $(file) (GNU Make >= 4.0) BEFORE calling makedef, and passes @file
# instead of the literal list. 3. ffbuild/library.mak: SLIB linking (SLIBNAME_WITH_MAJOR) likewise
# writes the $$^ objects into a response file before calling $$(LD).
#
# All three were verified manually on this Windows machine (a separate make -j24 run,
# libavcodec/avcodec-61.dll + libavformat/avformat-61.dll linked end-to-end successfully).

if (NOT DEFINED FFMPEG_SRC_DIR)
    message(FATAL_ERROR "patch_windows_response_files.cmake: FFMPEG_SRC_DIR not set")
endif ()

set(_makedef "${FFMPEG_SRC_DIR}/compat/windows/makedef")
set(_configure "${FFMPEG_SRC_DIR}/configure")
set(_librarymak "${FFMPEG_SRC_DIR}/ffbuild/library.mak")

foreach (_f "${_makedef}" "${_configure}" "${_librarymak}")
    if (NOT EXISTS "${_f}")
        message(WARNING "patch_windows_response_files: ${_f} not found — skipping")
        return()
    endif ()
endforeach ()

# 1. makedef: accept "@responsefile" in place of a literal object-file list.
file(READ "${_makedef}" _makedef_content)
if (NOT _makedef_content MATCHES "Response-file support")
    string(
        REPLACE
            "vscript=$1
shift

if [ ! -f \"$vscript\" ]; then"
            "vscript=$1
shift

# Response-file support (@file): works around a Windows command-line length limit hit by
# libraries with many object files (e.g. libavcodec) when the object list is passed as literal
# arguments through GNU Make -> bash.exe.
if [ $# -eq 1 ]; then
    case \"$1\" in
        @*)
            respfile=\${1#@}
            set -- $(cat \"$respfile\")
            ;;
    esac
fi

if [ ! -f \"$vscript\" ]; then"
            _makedef_content
            "${_makedef_content}")
    file(WRITE "${_makedef}" "${_makedef_content}")
    message(STATUS "patch_windows_response_files: makedef reads @file object lists")
endif ()

# 1. configure: SLIB_CREATE_DEF_CMD writes $(OBJS) to a response file before invoking makedef.
file(READ "${_configure}" _configure_content)
if (NOT _configure_content MATCHES "objs\\.rsp")
    string(
        REPLACE
            "SLIB_CREATE_DEF_CMD='EXTERN_PREFIX=\"$(EXTERN_PREFIX)\" AR=\"$(AR_CMD)\" NM=\"$(NM_CMD)\" $(SRC_PATH)/compat/windows/makedef $(SUBDIR)lib$(NAME).ver $(OBJS) > $$(@:$(SLIBSUF)=.def)'"
            "SLIB_CREATE_DEF_CMD=': $(file >$(SUBDIR)$(NAME)-objs.rsp,$(OBJS)) && EXTERN_PREFIX=\"$(EXTERN_PREFIX)\" AR=\"$(AR_CMD)\" NM=\"$(NM_CMD)\" $(SRC_PATH)/compat/windows/makedef $(SUBDIR)lib$(NAME).ver @$(SUBDIR)$(NAME)-objs.rsp > $$(@:$(SLIBSUF)=.def)'"
            _configure_content
            "${_configure_content}")
    file(WRITE "${_configure}" "${_configure_content}")
    message(STATUS "patch_windows_response_files: configure's SLIB_CREATE_DEF_CMD uses @file")
endif ()

# 2b. configure: the SEPARATE win32|win64 (MSVC --toolchain=msvc) case block has its OWN
# SLIB_CREATE_DEF_CMD assignment (no AR/NM vars — MSVC branch relies on dumpbin.exe, see makedef),
# textually distinct from the mingw32 one patched above — the generic "objs.rsp" guard above already
# matches from the mingw32 replacement, so this needs its own presence check (string(FIND), not
# string(MATCHES) — literal text, avoids double-escaping regex/string-literal complexity).
set(_msvc_slib_needle
    "SLIB_CREATE_DEF_CMD='EXTERN_PREFIX=\"$(EXTERN_PREFIX)\" $(SRC_PATH)/compat/windows/makedef $(SUBDIR)lib$(NAME).ver $(OBJS) > $$(@:$(SLIBSUF)=.def)'"
)
string(FIND "${_configure_content}" "${_msvc_slib_needle}" _msvc_slib_pos)
if (NOT _msvc_slib_pos EQUAL -1)
    string(
        REPLACE
            "${_msvc_slib_needle}"
            "SLIB_CREATE_DEF_CMD=': $(file >$(SUBDIR)$(NAME)-objs.rsp,$(OBJS)) && EXTERN_PREFIX=\"$(EXTERN_PREFIX)\" $(SRC_PATH)/compat/windows/makedef $(SUBDIR)lib$(NAME).ver @$(SUBDIR)$(NAME)-objs.rsp > $$(@:$(SLIBSUF)=.def)'"
            _configure_content
            "${_configure_content}")
    file(WRITE "${_configure}" "${_configure_content}")
    message(
        STATUS
            "patch_windows_response_files: configure's win32|win64 SLIB_CREATE_DEF_CMD uses @file")
endif ()
unset(_msvc_slib_needle)
unset(_msvc_slib_pos)

# 2c. FFmpeg 8.1.3 upstream changed the same win32|win64 line: it added "LDFLAGS=\"$(LDFLAGS)\" "
# before EXTERN_PREFIX, so needle 2b (without LDFLAGS) no longer matches and this branch stays
# unpatched, as reproduced on clang-cl-asan (MSVC --toolchain=msvc): "Object does not exist:
# libavcodec/elsd" (truncated file name) when linking avcodec-62.dll.
set(_msvc_slib_needle2
    "SLIB_CREATE_DEF_CMD='LDFLAGS=\"$(LDFLAGS)\" EXTERN_PREFIX=\"$(EXTERN_PREFIX)\" $(SRC_PATH)/compat/windows/makedef $(SUBDIR)lib$(NAME).ver $(OBJS) > $$(@:$(SLIBSUF)=.def)'"
)
string(FIND "${_configure_content}" "${_msvc_slib_needle2}" _msvc_slib_pos2)
if (NOT _msvc_slib_pos2 EQUAL -1)
    string(
        REPLACE
            "${_msvc_slib_needle2}"
            "SLIB_CREATE_DEF_CMD=': $(file >$(SUBDIR)$(NAME)-objs.rsp,$(OBJS)) && LDFLAGS=\"$(LDFLAGS)\" EXTERN_PREFIX=\"$(EXTERN_PREFIX)\" $(SRC_PATH)/compat/windows/makedef $(SUBDIR)lib$(NAME).ver @$(SUBDIR)$(NAME)-objs.rsp > $$(@:$(SLIBSUF)=.def)'"
            _configure_content
            "${_configure_content}")
    file(WRITE "${_configure}" "${_configure_content}")
    message(
        STATUS
            "patch_windows_response_files: configure's win32|win64 SLIB_CREATE_DEF_CMD (LDFLAGS variant) uses @file"
    )
endif ()
unset(_msvc_slib_needle2)
unset(_msvc_slib_pos2)

# 1. library.mak (FFmpeg >= 8.0 — upstream's own RESPONSE_FILES=yes feature): the stock recipe writes
#   the (potentially huge, e.g. libavcodec) object list via a shell "echo ... > $@.objs". On this
#   Windows toolchain that shell command is dispatched through cmd.exe, which silently truncates
#   recipe lines around 8191 characters — the trailing "> file" redirect is the first thing lost, so
#   the .objs response file is never created and the subsequent $(AR)/$(LD) step fails with "cannot
#   find @....objs". Fix: write the list with GNU Make's own $(file ...) built-in instead of a shell
#   echo — that happens in-process, with no subprocess/argv length limit at all.
file(READ "${_librarymak}" _librarymak_content)
if (NOT _librarymak_content MATCHES "\\$\\(file >")
    string(REPLACE "	\$(Q)echo \$^ > \$@.objs" "	\$(Q)\$(file >\$@.objs,\$^)" _librarymak_content
                   "${_librarymak_content}")
    string(REPLACE "	\$(Q)echo \$\$(filter %.o,\$\$^) > \$\$@.objs"
                   "	\$(Q)\$\$(file >\$\$@.objs,\$\$(filter %.o,\$\$^))" _librarymak_content
                   "${_librarymak_content}")
    file(WRITE "${_librarymak}" "${_librarymak_content}")
    message(
        STATUS
            "patch_windows_response_files: library.mak writes .objs via make $(file), not shell echo"
    )
endif ()
