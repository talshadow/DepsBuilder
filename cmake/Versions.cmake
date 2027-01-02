# deps-build/cmake/Versions.cmake Single source of truth for all external dependency versions and
# SHA256 hashes. Versions verified: 2027-01-02 (dependency upgrade)
#
# Pure data: plain set() only (no CACHE, no message(), no function()/macro()). Every SHA256 and
# GIT_COMMIT pin must be a real value, and EP_VERIFY_SOURCES=ON
# makes a missing pin a configure error.

set(_VERSIONS_CHECKED_DATE "2027-01-02")

# ── Boost ────────────────────────────────────────────────────────────────────── Built via b2
# (bjam) — archives.boost.io tarball, no CMake superbuild needed.
set(BOOST_VERSION "1.93.0")
# Minimum accepted for SYSTEM mode: boost/asio/cancel_after.hpp appeared in 1.86. AUTO and BUILD
# never use the system package and build BOOST_VERSION.
set(BOOST_SYSTEM_MIN_VERSION "1.86.0")
string(REPLACE "." "_" _boost_ver_underscored "${BOOST_VERSION}")
set(BOOST_URL
    "https://archives.boost.io/release/${BOOST_VERSION}/source/boost_${_boost_ver_underscored}.tar.gz"
)
unset(_boost_ver_underscored)
set(BOOST_SHA256 "63439228b95bae035ca1c61c3e30fce9d85ffd1adb3ccb759ef99f017b9aa9c2")

# ── spdlog ─────────────────────────────────────────────────────────────────────
set(SPDLOG_VERSION "1.17.0")
set(SPDLOG_GIT_TAG "v1.17.0")
# Peeled commit of tag v1.17.0 (git ls-remote, 2026-12-15).
set(SPDLOG_GIT_COMMIT "79524ddd08a4ec981b7fea76afd08ee05f83755d")

# ── fmt ────────────────────────────────────────────────────────────────────── centralized from
# prior hardcoded literal in LibFmt.cmake, no CVE tracking needed
set(FMT_VERSION "12.2.1")
# Peeled commit of tag 12.2.1 (git ls-remote, 2027-01-02).
set(FMT_GIT_COMMIT "208219daff58f2a7438f6931cc2ddc358acf33ef")

# ── SQLite amalgamation ────────────────────────────────────────────────────────
set(SQLITE_VERSION "3.55.0")
set(SQLITE_ZIP_NAME "sqlite-amalgamation-3550000.zip")
set(SQLITE_URL "https://www.sqlite.org/2026/${SQLITE_ZIP_NAME}")
set(SQLITE_SHA256 "c3408626159420e3096ff78825648787eb92e3e1250ecbae1ea096cfeb1fd782")

# ── TagLib ─────────────────────────────────────────────────────────────────────
set(TAGLIB_VERSION "2.3.2")
set(TAGLIB_GIT_TAG "v2.3.2")
# Peeled commit of tag v2.3.2 (git ls-remote, 2027-01-01).
set(TAGLIB_GIT_COMMIT "deadc2990767dfbda0701e0ab35fdeea653db08f")

# ── FFmpeg ─────────────────────────────────────────────────────────────────────
set(FFMPEG_VERSION "8.1.4")
set(FFMPEG_URL "https://ffmpeg.org/releases/ffmpeg-8.1.4.tar.xz")
set(FFMPEG_SHA256 "8155bdaf6640bfcec206d543a152832d1737a225eb64edf7d9e4f912f0f04bac")
# FFMPEG_BUILD_ID — readiness-marker identity for the FFmpeg EP (LibFFmpeg.cmake's
# _ff_pinned_version), NOT just the upstream version: FFmpeg's build is also shaped by
# configure-time --enable-lib* flags (currently libmp3lame, libopus), and a flag change on an
# existing prefix must invalidate reuse even though FFMPEG_VERSION itself did not change — otherwise
# ExternalProject_Add is never even declared on a marker-ready tree, and the new flag silently never
# applies. Format: ${FFMPEG_VERSION} + one "+<lib>" per --enable-lib* in LibFFmpeg.cmake; the two
# sets must be kept in sync manually. Plain set(), NO CACHE — same non-sticky requirement as
# FFMPEG_VERSION above.
set(FFMPEG_BUILD_ID "${FFMPEG_VERSION}+libmp3lame+libopus+libvorbis+zlib")

# ── miniaudio ──────────────────────────────────────────────────────────────────
set(MINIAUDIO_VERSION "0.11.26")
set(MINIAUDIO_GIT_TAG "0.11.26")
# Peeled commit of tag 0.11.26 (git ls-remote, 2027-01-01).
set(MINIAUDIO_GIT_COMMIT "877ea4a7c2601c7b0f2a44e83dfac42e6470fea6")

# ── r8brain-free-src ─────────────────────────────────────────────────────────── No stable tag —
# pin to HEAD commit of 2026-11-11. GIT_SHALLOW must be OFF when using commit SHA.
set(R8BRAIN_GIT_COMMIT "5792291ad66b04e87fd61a3d92606214632c6cfc")
set(R8BRAIN_GIT_TAG "${R8BRAIN_GIT_COMMIT}")

# ── ASIO SDK (Steinberg, proprietary) ─────────────────────────────────────────── License note:
# redistribution requires a signed agreement with Steinberg (steinberg.net/asiosdk); the download
# URL is private and comes from the private pins file.
set(ASIO_SDK_VERSION "2.3.4")
set(ASIO_SDK_SHA256 "D5EBF0C20DD2C5F43771FD0C1418F4B361BF52434EE670097CFA6B3A335E2ECA")

# ── OpenSSL ──────────────────────────────────────────────────────────────────── 3.5.x LTS
# (supported until 2030-04). 3.3.x reached EOL 2025-04.
set(OPENSSL_VERSION "3.5.10")
set(OPENSSL_URL
    "https://github.com/openssl/openssl/releases/download/openssl-3.5.10/openssl-3.5.10.tar.gz")
set(OPENSSL_SHA256 "809c73022dfbda5dc7c6c6908cb838d59cbbace61c02f4e6b5cbf0b3c456ca03")

# ── Chromaprint ────────────────────────────────────────────────────────────────
set(CHROMAPRINT_VERSION "1.6.2")
set(CHROMAPRINT_GIT_TAG "v1.6.2")
# Peeled commit of tag v1.6.2 (git ls-remote, 2027-01-01).
set(CHROMAPRINT_GIT_COMMIT "3b38c100022bdfb49be7797c4828a476f1621d55")

# ── libebur128 ───────────────────────────────────────────────────────────────
set(EBUR128_VERSION "1.2.6")
set(EBUR128_GIT_TAG "v1.2.6")
# Peeled commit of tag v1.2.6 (git ls-remote, 2026-12-15).
set(EBUR128_GIT_COMMIT "67b33abe1558160ed76ada1322329b0e9e058b02")

# ── Tracy profiler (dev-only, EP_ENABLE_TRACY=ON) ───────────────────────────
set(TRACY_VERSION "0.15.1")
set(TRACY_GIT_TAG "v0.15.1")
# Peeled commit of tag v0.15.1 (git ls-remote, 2027-01-02).
set(TRACY_GIT_COMMIT "460c346d4ffae20469ce628e102ba13aace947e7")

# ── LAME ─────────────────────────────────────────────────────────────────────── Unchanged since
# 2017; no known CVE; pinned 3.100.
set(LAME_VERSION "3.100")
set(LAME_URL "https://downloads.sourceforge.net/lame/lame-3.100.tar.gz")
set(LAME_SHA256 "ddfe36cab873794038ae2c1210557ad34857a4b6bdc515785d1da9e175b1da1e")

# ── libopus ────────────────────────────────────────────────────────────────────
set(OPUS_VERSION "1.6.1")
set(OPUS_GIT_TAG "v1.6.1")
# Peeled commit of tag v1.6.1 (git ls-remote, 2027-01-01).
set(OPUS_GIT_COMMIT "22244de5a79bd1d6d623c32e72bf1954b56235be")

# ── zlib ─────────────────────────────────────────────────────────────────────── FFmpeg's PNG
# decoder needs zlib (--enable-zlib); latest stable release.
set(ZLIB_VERSION "1.4")
set(ZLIB_GIT_TAG "v1.4")
# Peeled commit of tag v1.4 (git ls-remote, 2027-01-01).
set(ZLIB_GIT_COMMIT "99623ef7097352da7993ba614161fd6a311e046e")

# ── libogg ─────────────────────────────────────────────────────────────────────
set(OGG_VERSION "1.3.6")
set(OGG_GIT_TAG "v1.3.6")
# Peeled commit of tag v1.3.6 (git ls-remote, 2026-12-15).
set(OGG_GIT_COMMIT "be05b13e98b048f0b5a0f5fa8ce514d56db5f822")

# ── libvorbis ──────────────────────────────────────────────────────────────────
set(VORBIS_VERSION "1.3.7")
set(VORBIS_GIT_TAG "v1.3.7")
# Peeled commit of tag v1.3.7 (git ls-remote, 2026-12-15).
set(VORBIS_GIT_COMMIT "0657aee69dec8508a0011f47f3b69d7538e9d262")

# ── ICU ──────────────────────────────────────────────────────────────────────── Note: tag uses
# dots (release-79.1), filename also uses dots (icu4c-79.1-sources.tgz). .tgz, not .zip: the
# official icu4c-79.1-sources.zip has a configure with CRLF line endings (shebang "#! /bin/sh\r") —
# on Linux/macOS CONFIGURE_COMMAND runs <SOURCE_DIR>/source/configure directly (execve), and the
# kernel looks for a nonexistent interpreter "/bin/sh\r" -> "No such file or directory" (confirmed
# by a CI run, reproduced locally: file(1) on the configure from .zip shows "with CRLF line
# terminators", from .tgz — plain LF).
set(ICU_VERSION "79.1")
set(ICU_URL
    "https://github.com/unicode-org/icu/releases/download/release-79.1/icu4c-79.1-sources.tgz")
set(ICU_SHA256 "06fa63ecb521048f8082f12ad988f6b678d90cbd88aafce24cbc94902b191d99")
# MSVC ABI: official prebuilt binary release — no autotools/MSYS2 build path for ICU on MSVC exists
# in this project, and ICU's own build system doesn't support MSVC natively without Visual Studio
# project files this SuperBuild doesn't generate.
set(ICU_WIN64_MSVC_URL
    "https://github.com/unicode-org/icu/releases/download/release-79.1/icu4c-79.1-Win64-MSVC2026.zip"
)
set(ICU_WIN64_MSVC_SHA256 "c4ae1cbadb4187007f76f8b1bcf3a10deb699395ab3c74df01362bfdfa0f1ac2")

# ── GoogleTest ─────────────────────────────────────────────────────────────────
set(GTEST_VERSION "1.18.0")
set(GTEST_GIT_TAG "v1.18.0")
# Peeled commit of tag v1.18.0 (git ls-remote, 2026-12-15).
set(GTEST_GIT_COMMIT "063de7e9578f82b369302001269680b4b1553359")

# ── Google Benchmark ───────────────────────────────────────────────────────────
set(BENCHMARK_VERSION "1.10.0")
set(BENCHMARK_GIT_TAG "v1.10.0")
# Peeled commit of tag v1.10.0 (git ls-remote, 2027-01-02).
set(BENCHMARK_GIT_COMMIT "a6b4a9f00b36c19af9997d68a1cf6e0b5b3d032c")

# ── ClangBuildAnalyzer ───────────────────────────────────────────────────────── Optional host
# utility for -ftime-trace analysis (ENABLE_BUILD_METRICS + Clang). Tag v1.6.0 (git ls-remote,
# 2026-11-24) points directly at this commit; SHA256 is that of the commit archive (downloaded once
# and recomputed with `cmake -E sha256sum`).
set(CLANG_BUILD_ANALYZER_VERSION "1.6.0")
set(CLANG_BUILD_ANALYZER_GIT_COMMIT "bae0cb488cce944bfc3da9850a69ad621701ebef")
set(CLANG_BUILD_ANALYZER_URL
    "https://github.com/aras-p/ClangBuildAnalyzer/archive/${CLANG_BUILD_ANALYZER_GIT_COMMIT}.tar.gz"
)
set(CLANG_BUILD_ANALYZER_SHA256 "ce35d99f924250bd0e963584918bce9d1f90318ef9ab19b779d4ffe2ffbb33d1")

# ── Qt ───────────────────────────────────────────────────────────────────────── Qt 6.12.1 — latest
# stable release. BUILD artifact: source ~800 MB, build ~30-40 GB, install ~3-5 GB. CI BUILD-jobs
# require a runner with ≥ 50 GB free disk space.
set(QT_VERSION "6.12.1")
set(QT_MIN_VERSION "6.8")
# SHA256 of the per-module submodule tarballs
# (download.qt.io/.../submodules/<module>-everywhere-src- <QT_VERSION>.tar.xz), taken from the
# published .sha256 files and confirmed with `cmake -E sha256sum`.
set(QT_QTBASE_SHA256 "cd837bb9fd631e20439a04eaa0c2f252f19ad92fdf5adf10229d0fbc2fab2d53")
set(QT_QTSHADERTOOLS_SHA256 "f8c5b9c91eca0927198918c537d1b4d515f96dc9a3b178a88a1ff1d2f85c7877")
set(QT_QTSVG_SHA256 "6a7157a9a0556a129ae6582c7fbe57a0d6c0b83083cfcbd38d5d4a93b30c46e1")
set(QT_QTDECLARATIVE_SHA256 "91853e52d7ba958bfd85ea46b5efcf4a3b28b02e7bcd0e7c97a7b797ed6d1ecc")
set(QT_QTTOOLS_SHA256 "0d3d1a7eba32d1477f36211fb527c2c75f60cb10f3ddc41fdb804fd94147b640")

# ── protobuf ─────────────────────────────────────────────────────────────────── Only for the
# Spotify Connect plugin (lite runtime). The version applies to the BUILD branch (pulls the Abseil
# submodule); SYSTEM uses whatever is installed (apt, brew).
set(PROTOBUF_VERSION "29.3")
set(PROTOBUF_GIT_TAG "v29.3")
# Peeled commit of tag v29.3 (git ls-remote, 2026-10-04); the BUILD branch checks the checkout HEAD
# against it.
set(PROTOBUF_GIT_COMMIT "b407e8416e3893036aee5af9a12bd9b6a0e2b2e6")
# SHA256 of the release protobuf-29.3.zip: matches the integrity published independently in the
# Bazel Central Registry (modules/protobuf/29.3/source.json, 2026-10-05); the upstream release does
# not publish its own checksums. The BUILD branch takes the git tag (the Abseil submodule is needed,
# which the archives lack) and verifies its commit via PROTOBUF_GIT_COMMIT
# (EpVerifyGitCommit.cmake), so the hash is used only in the cache key (cache_key) and for
# EP_VERIFY_SOURCES.
set(PROTOBUF_SHA256 "e9b9ac1910b1041065839850603caf36e29d3d3d230ddf52bd13778dd31b9046")
