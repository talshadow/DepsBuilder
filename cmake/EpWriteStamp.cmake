# deps-build/cmake/EpWriteStamp.cmake
#
# cmake -P build-time writer for the EP readiness marker `.ep-ready/<name>.stamp`. Called from the
# INSTALL_COMMAND of every EP target through ep_mark_ready_command() (EpReadiness.cmake) - the same
# pattern as EpQtReadinessCheck.cmake: not include()d, not registered as a build target, addressed
# by an absolute path.
#
# Usage: cmake -DEP_STAMP_FILE=<path> -DEP_STAMP_NAME=<name> -DEP_STAMP_VERSION=<version>
# -DEP_STAMP_HASH=<64 hex> -DEP_STAMP_TOOLCHAIN_ID=<id> -DEP_STAMP_VARIANT=<variant>
# -DEP_STAMP_SANITIZER=<sanitizer> -DEP_STAMP_PLATFORM=<platform> -P EpWriteStamp.cmake
#
# The single place that writes the marker format - the contract reader is ep_prefix_ready()
# (EpReadiness.cmake). Format `ep-stamp 2`: the header line, then name, version, hash, toolchain_id,
# variant, sanitizer, platform in this fixed order. The content is deterministic (no dates/hosts),
# so the marker is reproducible between trees.
#
# Write atomicity: write to a temporary file `<EP_STAMP_FILE>.tmp` in the SAME directory (not /tmp -
# a different volume would make file(RENAME) non-atomic), then file(RENAME) to the final path - on
# NTFS and POSIX RENAME within one volume is atomic, so a parallel ep_prefix_ready() reader never
# sees a partially written marker. file(WRITE) to the temp file implicitly creates missing parent
# directories - an explicit file(MAKE_DIRECTORY) is not needed.

foreach (
    _ep_stamp_var IN
    ITEMS EP_STAMP_FILE
          EP_STAMP_NAME
          EP_STAMP_VERSION
          EP_STAMP_HASH
          EP_STAMP_TOOLCHAIN_ID
          EP_STAMP_VARIANT
          EP_STAMP_SANITIZER
          EP_STAMP_PLATFORM)
    if (NOT DEFINED ${_ep_stamp_var} OR "${${_ep_stamp_var}}" STREQUAL "")
        message(
            FATAL_ERROR
                "EpWriteStamp: ${_ep_stamp_var} is not set; pass -DEP_STAMP_HASH=<64 hex> through ep_mark_ready_command (EP_STAMP_FILE/NAME/VERSION/HASH/TOOLCHAIN_ID/VARIANT/SANITIZER/PLATFORM must all be set)"
        )
    endif ()
endforeach ()
string(LENGTH "${EP_STAMP_HASH}" _ep_stamp_hash_len)
if (NOT EP_STAMP_HASH MATCHES "^[0-9a-f]+$" OR NOT _ep_stamp_hash_len EQUAL 64)
    message(
        FATAL_ERROR
            "EpWriteStamp: EP_STAMP_HASH='${EP_STAMP_HASH}' is not 64 lower-case hex digits; pass -DEP_STAMP_HASH=<64 hex> through ep_mark_ready_command"
    )
endif ()

# Guard against an empty/undefined EXTERNAL_INSTALL_PREFIX: without it the path resolves to the disk
# root (e.g. "D:/.ep-ready/x.stamp", even "/.ep-ready/x.stamp") and file(WRITE) silently creates the
# file there - found empirically. Two checks: (1) the expected `.ep-ready/` segment must be present;
# (2) what precedes it - the parent prefix - must not be empty or a bare disk root (e.g. "D:") -
# exactly this is what a missing EXTERNAL_INSTALL_PREFIX produces; the bare segment check (1) alone
# lets this case through, because "/.ep-ready/x.stamp" still contains the searched substring.
if (NOT EP_STAMP_FILE MATCHES "[.]ep-ready[/\\\\]")
    message(
        FATAL_ERROR
            "EpWriteStamp: EP_STAMP_FILE='${EP_STAMP_FILE}' does not contain the expected "
            "'.ep-ready/' path segment — EXTERNAL_INSTALL_PREFIX is likely empty or unset, "
            "refusing to write a stamp outside the readiness-marker directory")
endif ()
string(REGEX MATCH "^(.*)[/\\\\][.]ep-ready[/\\\\]" _ep_stamp_match "${EP_STAMP_FILE}")
set(_ep_stamp_parent_prefix "${CMAKE_MATCH_1}")
if (_ep_stamp_parent_prefix STREQUAL "" OR _ep_stamp_parent_prefix MATCHES "^[A-Za-z]:$")
    message(
        FATAL_ERROR
            "EpWriteStamp: EP_STAMP_FILE='${EP_STAMP_FILE}' resolves to a drive root or "
            "filesystem root as the parent prefix (EXTERNAL_INSTALL_PREFIX is likely empty or "
            "unset) — refusing to write a stamp there")
endif ()

set(_ep_stamp_tmp "${EP_STAMP_FILE}.tmp")
file(
    WRITE "${_ep_stamp_tmp}"
    "ep-stamp 2\nname=${EP_STAMP_NAME}\nversion=${EP_STAMP_VERSION}\nhash=${EP_STAMP_HASH}\ntoolchain_id=${EP_STAMP_TOOLCHAIN_ID}\nvariant=${EP_STAMP_VARIANT}\nsanitizer=${EP_STAMP_SANITIZER}\nplatform=${EP_STAMP_PLATFORM}\n"
)
file(RENAME "${_ep_stamp_tmp}" "${EP_STAMP_FILE}")
