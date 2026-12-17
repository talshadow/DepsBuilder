# deps-build/patches/ffmpeg/patch_libvorbis_no_pkgconfig.cmake
#
# Called via ExternalProject PATCH_COMMAND with -DFFMPEG_SRC_DIR=<path>, on ALL platforms,
# unconditionally (LibFFmpeg.cmake). Precedent: patch_libopus_no_pkgconfig.cmake.
#
# configure:~7040 detects libvorbis/libvorbisenc via require_pkg_config(), which does a hard `die`
# if pkg-config is missing (it is absent on this machine and in the CI MSYS2 set). Replaced with a
# direct header+lib probe via require(), the same mechanism that detects libmp3lame/libopus.
# `-lvorbis -logg` are resolved by the linker via --extra-ldflags=-L<prefix>/lib, the headers
# vorbis/codec.h and vorbis/vorbisenc.h via --extra-cflags=-I<prefix>/include; no new configure flag
# besides --enable-libvorbis is needed.
#
# Coexists with the other configure patches (libopus, zlib, response files): the regions do not
# overlap, all are idempotent.

if (NOT DEFINED FFMPEG_SRC_DIR)
    message(FATAL_ERROR "patch_libvorbis_no_pkgconfig.cmake: FFMPEG_SRC_DIR not set")
endif ()

set(_configure "${FFMPEG_SRC_DIR}/configure")
if (NOT EXISTS "${_configure}")
    message(FATAL_ERROR "patch_libvorbis_no_pkgconfig.cmake: ${_configure} not found")
endif ()

file(READ "${_configure}" _content)

# Idempotency: the patched form is already present, nothing to do.
set(_decoder_patched "require libvorbis vorbis/codec.h vorbis_info_init -lvorbis -logg")
string(FIND "${_content}" "${_decoder_patched}" _already_patched)
if (NOT _already_patched EQUAL -1)
    message(STATUS "patch_libvorbis_no_pkgconfig: already applied — skipping")
    return()
endif ()

# Upstream form (configure:~7040-7041, the line `enabled libvorbis && require_pkg_config ...`).
set(_decoder_needle "require_pkg_config libvorbis vorbis vorbis/codec.h vorbis_info_init")
set(_encoder_needle
    "require_pkg_config libvorbisenc vorbisenc vorbis/vorbisenc.h vorbis_encode_init")
set(_encoder_patched
    "require libvorbisenc vorbis/vorbisenc.h vorbis_encode_init -lvorbisenc -lvorbis -logg")

string(FIND "${_content}" "${_decoder_needle}" _decoder_found)
string(FIND "${_content}" "${_encoder_needle}" _encoder_found)
if (_decoder_found EQUAL -1 OR _encoder_found EQUAL -1)
    message(
        FATAL_ERROR
            "patch_libvorbis_no_pkgconfig: expected 'require_pkg_config libvorbis ...' pattern not found in ${_configure} — FFmpeg version bumped, re-verify configure:~7040"
    )
endif ()

string(REPLACE "${_decoder_needle}" "${_decoder_patched}" _content "${_content}")
string(REPLACE "${_encoder_needle}" "${_encoder_patched}" _content "${_content}")

# file(WRITE) without HEX/NEWLINE does not translate LF->CRLF (same pattern as in neighbouring
# patches).
file(WRITE "${_configure}" "${_content}")
message(
    STATUS
        "patch_libvorbis_no_pkgconfig: libvorbis detection switched to require()/-lvorbis -logg (no pkg-config)"
)
