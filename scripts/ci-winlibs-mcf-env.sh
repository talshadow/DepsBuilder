# shellcheck shell=sh
# Activates the WinLibs MCF GCC and the canonical CMake in the current bash/sh session (MSYS2). For
# `source` ONLY (`. deps-build/scripts/ci-winlibs-mcf-env.sh`), without `set -e`: on error it prints
# `::error::` to stderr and does `return 1`, leaving PATH unchanged.
#
# Input (Windows paths or POSIX; converted via `cygpath -u`):
#   EP_WINLIBS_BIN  WinLibs bin directory (containing gcc.exe)
#   EP_CMAKE_BIN    bin directory of the canonical CMake (containing cmake.exe)
#
# Two clients: /etc/profile.d/ep-winlibs-mcf.sh in CI (step "Activate WinLibs MCF toolchain
# (Windows)") and Invoke-Msys2 in scripts/ci-local.ps1 - so there is a single PATH policy.
#
# PATH order: EP_CMAKE_BIN, then EP_WINLIBS_BIN, then the original PATH. CMake goes BEFORE WinLibs
# deliberately: the cmake.exe bundled with WinLibs is built with GnuTLS without trust anchors and
# breaks ExternalProject downloads (status=60); the canonical CMake has Schannel TLS (see
# scripts/env-windows-mingw.ps1).
#
# CCACHE_DIR defaults to <USERPROFILE>/.ccache (forward slashes): otherwise the native ccache would
# write to %LOCALAPPDATA%, while actions/cache stores ~/.ccache.
#
# The _ep_* working variables are local to the script and are unset at the end.

if [ -z "${EP_WINLIBS_BIN:-}" ] || [ -z "${EP_CMAKE_BIN:-}" ]; then
    echo "::error::ci-winlibs-mcf-env: EP_WINLIBS_BIN and EP_CMAKE_BIN must both be set" >&2
    return 1
fi

_ep_wl="$(cygpath -u "$EP_WINLIBS_BIN")"
_ep_cm="$(cygpath -u "$EP_CMAKE_BIN")"

if [ ! -x "$_ep_wl/gcc.exe" ]; then
    echo "::error::ci-winlibs-mcf-env: no executable gcc.exe in EP_WINLIBS_BIN='$EP_WINLIBS_BIN'" >&2
    unset _ep_wl _ep_cm
    return 1
fi
if [ ! -x "$_ep_cm/cmake.exe" ]; then
    echo "::error::ci-winlibs-mcf-env: no executable cmake.exe in EP_CMAKE_BIN='$EP_CMAKE_BIN'" >&2
    unset _ep_wl _ep_cm
    return 1
fi

PATH="$_ep_cm:$_ep_wl:$PATH"
export PATH
unset _ep_wl _ep_cm

if [ -z "${CCACHE_DIR:-}" ]; then
    CCACHE_DIR="$(cygpath -m "$USERPROFILE")/.ccache"
fi
export CCACHE_DIR
