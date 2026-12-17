# deps-build/patches/ffmpeg/patch_libopus_no_pkgconfig.cmake
#
# Called via ExternalProject PATCH_COMMAND with -DFFMPEG_SRC_DIR=<path>, on ALL platforms,
# unconditionally (LibFFmpeg.cmake).
#
# There is no pkg-config/pkgconf binary on this machine or in the CI MSYS2 set. configure:~6997
# detects libopus via require_pkg_config(), which does a hard `die` if pkg-config is missing,
# regardless of whether libopus itself is in the prefix. Enabling a working pkg-config would also
# change OpenSSL detection (configure:~7125 tries check_pkg_config openssl FIRST), so a different
# route is taken: replace require_pkg_config with a direct header+lib probe via require(), the same
# mechanism (require(){ ... check_lib $name "$@" || die }) that ALREADY detects libmp3lame (`enabled
# libmp3lame && require "libmp3lame >= 3.98.3" lame/lame.h lame_set_VBR_quality -lmp3lame ...`).
# `-lopus` is resolved by the linker via --extra-ldflags=-L<prefix>/lib (already present for other
# code in LibFFmpeg.cmake), and the opus_multistream.h header via
# --extra-cflags=-I<prefix>/include/opus, so no new configure flag is needed.
#
# Coexists with patch_windows_response_files.cmake on the same configure (mingw-rd only): the
# regions do NOT overlap (here ~line 6997, there SLIB_CREATE_DEF_CMD), both are idempotent; the
# order is guaranteed by LibFFmpeg.cmake (this patch is unconditionally the FIRST COMMAND in
# PATCH_COMMAND, the windows patch is the second, only under _EP_WINDOWS_NATIVE).

if (NOT DEFINED FFMPEG_SRC_DIR)
    message(FATAL_ERROR "patch_libopus_no_pkgconfig.cmake: FFMPEG_SRC_DIR not set")
endif ()

set(_configure "${FFMPEG_SRC_DIR}/configure")
if (NOT EXISTS "${_configure}")
    message(FATAL_ERROR "patch_libopus_no_pkgconfig.cmake: ${_configure} not found")
endif ()

file(READ "${_configure}" _content)

# Idempotency: the patched form is already present, nothing to do.
set(_decoder_patched "require libopus opus_multistream.h opus_multistream_decoder_create -lopus")
string(FIND "${_content}" "${_decoder_patched}" _already_patched)
if (NOT _already_patched EQUAL -1)
    message(STATUS "patch_libopus_no_pkgconfig: already applied — skipping")
    return()
endif ()

# Upstream form (configure:6999,7002, inside the enabled libopus && { ... } block).
set(_decoder_needle
    "require_pkg_config libopus opus opus_multistream.h opus_multistream_decoder_create")
set(_encoder_needle
    "require_pkg_config libopus opus opus_multistream.h opus_multistream_surround_encoder_create")
set(_encoder_patched
    "require libopus opus_multistream.h opus_multistream_surround_encoder_create -lopus")

string(FIND "${_content}" "${_decoder_needle}" _decoder_found)
string(FIND "${_content}" "${_encoder_needle}" _encoder_found)
if (_decoder_found EQUAL -1 OR _encoder_found EQUAL -1)
    message(
        FATAL_ERROR
            "patch_libopus_no_pkgconfig: expected 'require_pkg_config libopus ...' pattern not found in ${_configure} — FFmpeg version bumped, re-verify configure:~6997"
    )
endif ()

string(REPLACE "${_decoder_needle}" "${_decoder_patched}" _content "${_content}")
string(REPLACE "${_encoder_needle}" "${_encoder_patched}" _content "${_content}")

# file(WRITE) without HEX/NEWLINE does not translate LF->CRLF (the same pattern with which
# patch_windows_response_files.cmake already writes this same configure).
file(WRITE "${_configure}" "${_content}")
message(
    STATUS
        "patch_libopus_no_pkgconfig: libopus detection switched to require()/-lopus (no pkg-config)"
)
