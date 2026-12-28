# deps-build/cmake/Versions.cmake Single source of truth for all external dependency versions and
# SHA256 hashes. Versions verified: 2026-08-30 (TagLib/Chromaprint/OpenSSL patch bump)
#
# Pure data: plain set() only (no CACHE, no message(), no function()/macro()). Every SHA256 and
# GIT_COMMIT pin must be a real value, and EP_VERIFY_SOURCES=ON
# makes a missing pin a configure error.

set(_VERSIONS_CHECKED_DATE "2026-08-30")

# ── Boost ────────────────────────────────────────────────────────────────────── Built via b2
# (bjam) — archives.boost.io tarball, no CMake superbuild needed.
set(BOOST_VERSION "1.92.0")
# Minimum accepted for SYSTEM mode: boost/asio/cancel_after.hpp appeared in 1.86. AUTO and BUILD
# never use the system package and build BOOST_VERSION.
set(BOOST_SYSTEM_MIN_VERSION "1.86.0")
string(REPLACE "." "_" _boost_ver_underscored "${BOOST_VERSION}")
set(BOOST_URL
    "https://archives.boost.io/release/${BOOST_VERSION}/source/boost_${_boost_ver_underscored}.tar.gz"
)
unset(_boost_ver_underscored)
set(BOOST_SHA256 "c4a3b310ddd2472416e091067166b0713be97c63f38c212c484ada022fd296ce")

# ── spdlog ─────────────────────────────────────────────────────────────────────
set(SPDLOG_VERSION "1.17.0")
set(SPDLOG_GIT_TAG "v1.17.0")
# Peeled commit of tag v1.17.0 (git ls-remote, 2026-12-15).
set(SPDLOG_GIT_COMMIT "79524ddd08a4ec981b7fea76afd08ee05f83755d")

# ── fmt ────────────────────────────────────────────────────────────────────── centralized from
# prior hardcoded literal in LibFmt.cmake, no CVE tracking needed
set(FMT_VERSION "11.1.4")
# Peeled commit of tag 11.1.4 (git ls-remote, 2026-12-15).
set(FMT_GIT_COMMIT "123913715afeb8a437e6388b4473fcc4753e1c9a")

# ── SQLite amalgamation ────────────────────────────────────────────────────────
set(SQLITE_VERSION "3.53.4")
set(SQLITE_ZIP_NAME "sqlite-amalgamation-3530400.zip")
set(SQLITE_URL "https://www.sqlite.org/2026/${SQLITE_ZIP_NAME}")
set(SQLITE_SHA256 "1e71ddf93849c6a6ecf58b827c0692073d2dd7ee40196158068f7b29f422e87d")

# ── TagLib ─────────────────────────────────────────────────────────────────────
set(TAGLIB_VERSION "2.3.1")
set(TAGLIB_GIT_TAG "v2.3.1")
# Peeled commit of tag v2.3.1 (git ls-remote, 2026-12-15).
set(TAGLIB_GIT_COMMIT "54ae7d8ac45755e286a5c574280f48d5bef93aef")

# ── FFmpeg ─────────────────────────────────────────────────────────────────────
set(FFMPEG_VERSION "8.1.3")
set(FFMPEG_URL "https://ffmpeg.org/releases/ffmpeg-8.1.3.tar.xz")
set(FFMPEG_SHA256 "7138d28c96d9d3e3af4ee3d8cad72741f8ffb40da90c1112235dea3ecd3178a3")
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
set(MINIAUDIO_VERSION "0.11.25")
set(MINIAUDIO_GIT_TAG "0.11.25")
# Peeled commit of tag 0.11.25 (git ls-remote, 2026-12-15).
set(MINIAUDIO_GIT_COMMIT "9634bedb5b5a2ca38c1ee7108a9358a4e233f14d")

# ── r8brain-free-src ─────────────────────────────────────────────────────────── No stable tag —
# pin to HEAD commit of 2026-05-03. GIT_SHALLOW must be OFF when using commit SHA.
set(R8BRAIN_GIT_COMMIT "5c44bebe9c477d47b1dc7037fcaae2794ff2b4e1")
set(R8BRAIN_GIT_TAG "${R8BRAIN_GIT_COMMIT}")

# ── ASIO SDK (Steinberg, proprietary) ─────────────────────────────────────────── License note:
# redistribution requires a signed agreement with Steinberg (steinberg.net/asiosdk); the download
# URL is private and comes from the private pins file.
set(ASIO_SDK_VERSION "2.3.4")
set(ASIO_SDK_SHA256 "D5EBF0C20DD2C5F43771FD0C1418F4B361BF52434EE670097CFA6B3A335E2ECA")

# ── OpenSSL ──────────────────────────────────────────────────────────────────── 3.5.x LTS
# (supported until 2030-04). 3.3.x reached EOL 2025-04.
set(OPENSSL_VERSION "3.5.8")
set(OPENSSL_URL
    "https://github.com/openssl/openssl/releases/download/openssl-3.5.8/openssl-3.5.8.tar.gz")
set(OPENSSL_SHA256 "a8f84a39918ec6415ce765d9b429d313ba97b8143169c172e734b9514464f5b2")

# ── Chromaprint ────────────────────────────────────────────────────────────────
set(CHROMAPRINT_VERSION "1.6.1")
set(CHROMAPRINT_GIT_TAG "v1.6.1")
# Peeled commit of tag v1.6.1 (git ls-remote, 2026-12-15).
set(CHROMAPRINT_GIT_COMMIT "aed8eba2202dd9d7b3b0a56c77904cc805490d72")

# ── libebur128 ───────────────────────────────────────────────────────────────
set(EBUR128_VERSION "1.2.6")
set(EBUR128_GIT_TAG "v1.2.6")
# Peeled commit of tag v1.2.6 (git ls-remote, 2026-12-15).
set(EBUR128_GIT_COMMIT "67b33abe1558160ed76ada1322329b0e9e058b02")

# ── Tracy profiler (dev-only, EP_ENABLE_TRACY=ON) ───────────────────────────
set(TRACY_VERSION "0.15.0")
set(TRACY_GIT_TAG "v0.15.0")
# Peeled commit of tag v0.15.0 (git ls-remote, 2026-12-15).
set(TRACY_GIT_COMMIT "f2a4f2529e7e71844c9e434b877770a21ecf7587")

# ── LAME ─────────────────────────────────────────────────────────────────────── Unchanged since
# 2017; no known CVE; pinned 3.100.
set(LAME_VERSION "3.100")
set(LAME_URL "https://downloads.sourceforge.net/lame/lame-3.100.tar.gz")
set(LAME_SHA256 "ddfe36cab873794038ae2c1210557ad34857a4b6bdc515785d1da9e175b1da1e")

# ── libopus ────────────────────────────────────────────────────────────────────
set(OPUS_VERSION "1.5.2")
set(OPUS_GIT_TAG "v1.5.2")
# Peeled commit of tag v1.5.2 (git ls-remote, 2026-12-15).
set(OPUS_GIT_COMMIT "ddbe48383984d56acd9e1ab6a090c54ca6b735a6")

# ── zlib ─────────────────────────────────────────────────────────────────────── FFmpeg's PNG
# decoder needs zlib (--enable-zlib); latest stable release.
set(ZLIB_VERSION "1.3.1")
set(ZLIB_GIT_TAG "v1.3.1")
# Peeled commit of tag v1.3.1 (git ls-remote, 2026-12-15).
set(ZLIB_GIT_COMMIT "51b7f2abdade71cd9bb0e7a373ef2610ec6f9daf")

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
# dots (release-78.3), filename also uses dots (icu4c-78.3-sources.tgz). .tgz, not .zip: the
# official icu4c-78.3-sources.zip has a configure with CRLF line endings (shebang "#! /bin/sh\r") —
# on Linux/macOS CONFIGURE_COMMAND runs <SOURCE_DIR>/source/configure directly (execve), and the
# kernel looks for a nonexistent interpreter "/bin/sh\r" -> "No such file or directory" (confirmed
# by a CI run, reproduced locally: file(1) on the configure from .zip shows "with CRLF line
# terminators", from .tgz — plain LF).
set(ICU_VERSION "78.3")
set(ICU_URL
    "https://github.com/unicode-org/icu/releases/download/release-78.3/icu4c-78.3-sources.tgz")
set(ICU_SHA256 "3a2e7a47604ba702f345878308e6fefeca612ee895cf4a5f222e7955fabfe0c0")
# MSVC ABI: official prebuilt binary release — no autotools/MSYS2 build path for ICU on MSVC exists
# in this project, and ICU's own build system doesn't support MSVC natively without Visual Studio
# project files this SuperBuild doesn't generate.
set(ICU_WIN64_MSVC_URL
    "https://github.com/unicode-org/icu/releases/download/release-78.3/icu4c-78.3-Win64-MSVC2022.zip"
)
set(ICU_WIN64_MSVC_SHA256 "446b671f9437227daa79e221d4521d75793f9ecd65ac44c06e34dd848f201ac2")

# ── GoogleTest ─────────────────────────────────────────────────────────────────
set(GTEST_VERSION "1.18.0")
set(GTEST_GIT_TAG "v1.18.0")
# Peeled commit of tag v1.18.0 (git ls-remote, 2026-12-15).
set(GTEST_GIT_COMMIT "063de7e9578f82b369302001269680b4b1553359")

# ── Google Benchmark ───────────────────────────────────────────────────────────
set(BENCHMARK_VERSION "1.9.5")
set(BENCHMARK_GIT_TAG "v1.9.5")
# Peeled commit of tag v1.9.5 (git ls-remote, 2026-12-15).
set(BENCHMARK_GIT_COMMIT "192ef10025eb2c4cdd392bc502f0c852196baa48")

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

# ── Qt ───────────────────────────────────────────────────────────────────────── Qt 6.12.0 — latest
# stable release. BUILD artifact: source ~800 MB, build ~30-40 GB, install ~3-5 GB. CI BUILD-jobs
# require a runner with ≥ 50 GB free disk space.
set(QT_VERSION "6.12.0")
set(QT_MIN_VERSION "6.8")
# SHA256 of the per-module submodule tarballs
# (download.qt.io/.../submodules/<module>-everywhere-src- <QT_VERSION>.tar.xz), taken from the
# published .sha256 files and confirmed with `cmake -E sha256sum`.
set(QT_QTBASE_SHA256 "a951bd163c7b80fc6b8c88d7668fb56abf91c152373e13c10666763238131307")
set(QT_QTSHADERTOOLS_SHA256 "c7d84f436e1aaef39fdcadebf2bd71bdf24dc69497e13f2e0198873cbbfea2ab")
set(QT_QTSVG_SHA256 "e4ab39534ec97987b1b9b60ef7f4d3253d5912a69f8c713a01753174a4029331")
set(QT_QTDECLARATIVE_SHA256 "311f3a2603e1973bb59baef9dfa740a376de713157d4782ee043681e889c9260")
set(QT_QTTOOLS_SHA256 "8dab8f3611496486a470ad5f115ceea584f36bc22a2b8b6f6ebdbafbb8160693")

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
