# deps-build/patches/ffmpeg/patch_msvc_response_files_detect.cmake
#
# FFmpeg configure's own RESPONSE_FILES auto-detection (ffbuild/config.mak: RESPONSE_FILES=no)
# probes AR (lib.exe on MSVC --toolchain=msvc) with a dummy "@/dev/null" response file; under Git
# Bash on Windows this POSIX path is not what lib.exe receives, so the probe spuriously fails and
# RESPONSE_FILES ends up "no" even though lib.exe/link.exe genuinely support @file (verified
# manually: "lib.exe -out:x.lib @objs.rsp" with a real object list parses the response file
# correctly). With RESPONSE_FILES=no, ffbuild/library.mak's shared-lib link rule passes the full
# literal object list to link.exe, which truncates on Windows' command-line length limit —
# "unresolved external symbol ..." (missing objects) on libavcodec/avcodec-*.dll. Runs after
# configure (config.mak doesn't exist until then), before build.

if (NOT DEFINED FFMPEG_CONFIG_MAK)
    message(FATAL_ERROR "patch_msvc_response_files_detect.cmake: FFMPEG_CONFIG_MAK not set")
endif ()

if (NOT EXISTS "${FFMPEG_CONFIG_MAK}")
    message(WARNING "patch_msvc_response_files_detect: ${FFMPEG_CONFIG_MAK} not found — skipping")
    return()
endif ()

file(READ "${FFMPEG_CONFIG_MAK}" _config_mak_content)
string(REPLACE "RESPONSE_FILES=no" "RESPONSE_FILES=yes" _config_mak_content
               "${_config_mak_content}")
file(WRITE "${FFMPEG_CONFIG_MAK}" "${_config_mak_content}")
message(STATUS "patch_msvc_response_files_detect: RESPONSE_FILES forced to yes")
