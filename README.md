# deps-build

Self-contained build layout of the third-party dependencies: ExternalProject recipes
(`cmake/`), patches (`patches/`), toolchain files (`toolchains/`), the dependency graph
(`graph/ep-graph.json`), platform declarations (`platforms/*.json`), profiles (`profiles/*.json`)
and helper scripts (`scripts/`). Building every dependency from source is the default; a
`<NAME>_SOURCE` setting selects `BUILD`, `SYSTEM` or `OFF` per dependency.

The directory is neutral: it must not mention the including project.

## Dependency graph

`graph/ep-graph.json` is generated; do not edit it by hand. It lists every node (dependency),
its version pins, recipe files and edges. Regenerate it after changing a recipe, a pin or an
edge:

    cmake -P deps-build/scripts/ep-graph-generate.cmake

The committed file must match the generator output; regenerate it whenever one of these inputs
changes.

`common_files` of the graph (`EpIdentity.cmake`, `ClangClAsanRuntime.cmake`, `EpWindowsPath.cmake`,
and the others the generator lists) are part of the hash of every node. Editing any of them rebuilds
every EP, so a function that does not affect EP arguments must not be added to those modules; put
it into another module.

## ep-hash.cmake

Offline CLI over `cmake/EpGraph.cmake`: hashes, closures and pin checks without a configure.

    cmake -DGRAPH=<ep-graph.json> -DPLATFORM=<id> -DVARIANT=<v> \
          (-DPROFILE=<file> | -DNODES=a;b) [-DPUBLIC=ON] \
          [-DMODE=hash|closure|verify-pins] [-DEXPLAIN=<node>] [-DEP_GRAPH_ROOT=<dir>] \
          -DOUT=<file> -P deps-build/scripts/ep-hash.cmake

It prints nothing to stdout and writes one result file `OUT` at the end:

- `MODE=hash` (default): lines `<id>\t<hash>\t<0|1>`, sorted; `1` marks a private node.
- `MODE=closure`: lines `<id>\t<0|1>`, sorted.
- `MODE=verify-pins`: fails with every problem listed, or `OUT` holds the ids of the checked nodes.
- `EXPLAIN=<node>`: `OUT` is the hash manifest of that node.

Relative paths are resolved from the working directory. `EP_GRAPH_ROOT` is the root of the paths
named in the graph (default: the parent of the directory of `GRAPH`).

## Platform, toolchain identity, source verification

- `EP_PLATFORM` (cache string, default empty): names a platform from `platforms/`. The configure
  must then match its declaration (`toolchain_id`, toolchain file, cross flag, `EP_LTO`, variant
  and the `<NAME>_SOURCE` modes, including the platform's `variant_sources`); every mismatch is a
  fatal error. Without it nothing is compared.
- `EP_TOOLCHAIN_ID` (cache string, default empty): overrides the detected toolchain id of a local
  build. It cannot be combined with `EP_PLATFORM` (fatal error): the override would hide the
  platform check.
- `EP_VERIFY_SOURCES` (option, default `OFF`): when `ON`, a missing or `TODO` source pin (SHA256,
  git commit) is a configure error; when `OFF` it only warns.

The stamp (`.ep-ready/<name>.stamp`, format `ep-stamp 2`) holds, in this order, `name=`,
`version=`, `hash=` (Merkle hash of the node), `toolchain_id=`, `variant=`, `sanitizer=` and
`platform=`; a dependency is reused only when all of them match.

`variant_sources` (optional object of a platform, `platforms/*.json`) overrides the `<NAME>_SOURCE`
modes per variant: for that variant the configure must use these modes instead of the platform's
`sources`. It is validated by the graph loader and stored in `ep-graph.json`; `ep-hash.cmake` is the
reference reader, and any other consumer of the platform declarations must read it too.

## Sanitizer variants

- `EP_TSAN` (Linux gcc/clang) and `EP_ASAN` (Linux gcc/clang, AppleClang, clang-cl, llvm-mingw)
  build every from-source dependency with the sanitizer into a separate prefix (tree id suffix
  `-tsan`, `-asan`; for example `external/gcc-asan/RelWithDebInfo`). The variant name gets the
  same suffix (`relwithdebinfo-asan`). `EP_ASAN` and `EP_TSAN` exclude each other, and `EP_ASAN`
  excludes `EP_QT_ASAN`, a manual option that instruments only Qt on the MSVC ABI (prefix suffix
  `-asanqt`).
- The toolchain kind selects the flags (`ep_compute_sanitizer_flags`, `cmake/EpIdentity.cmake`):
  `gnu` (Linux gcc/clang), `apple-clang`, `clang-cl` and `llvm-mingw`. TSan exists for `gnu` only.
  `cl.exe`, MinGW GCC and cross builds are rejected for ASan.
- Under a sanitizer the value of `-DCMAKE_<LANG>_FLAGS=` of an EP also contains `$ENV{CFLAGS}` /
  `$ENV{CXXFLAGS}`, because its base is `CMAKE_<LANG>_FLAGS_INIT`; flags from the environment are
  not part of the node hash.
- On `gnu`, `ASAN_OPTIONS` must contain `detect_leaks=0` at configure time (a warning locally, a
  fatal error with `EP_PLATFORM`): instrumented build tools and configure probes fail on leaks.
- `OPENSSL_SOURCE` under `EP_TSAN` and `EP_ASAN`: `BUILD` is allowed on `gnu`, `clang-cl` and
  `llvm-mingw` (instrumented); under ASan on `apple-clang` only `SYSTEM` or `OFF`. `AUTO` is rejected
  everywhere. Dependencies taken from the system are not instrumented.
- A sanitizer prefix carries a marker file, `.ep-tsan` or `.ep-asan`, with the content
  `ep-sanitizer-marker 1` and `sanitizer=<tsan|asan>` on two lines. The previous marker content
  `EP_TSAN` in `.ep-tsan` is still accepted. A prefix with both markers, or with a malformed one,
  is an error.
- The first configure with this layout rebuilds every EP once: the hashes of the nodes changed, and
  stamps without `sanitizer=` / `platform=` no longer match.

### check-sanitizer-prefix.sh

    bash deps-build/scripts/check-sanitizer-prefix.sh [--format elf|macho|pe]
         [--allow-uninstrumented <glob>]... <tsan|asan> <prefix>

Checks that every library under the prefix references the instrumentation symbols of the
sanitizer. `--format` defaults from `uname -s` (`elf` on Linux, `macho` on macOS, `pe` in MSYS /
MinGW shells); `tsan` is supported for `elf` only. Files matching an `--allow-uninstrumented` glob
are skipped (for example `'icu*.dll'`), as are files without code. Output: `[OK]`, `[SKIP]`,
`[FAIL]` per file and a `[SUMMARY]` line; exit code 1 on any failure, a missing tool, no checked
file or a missing prefix.

### Prebuilt prefix

`EP_PREBUILT_PREFIX` (read-only prefix of ready artifacts) is verified before use and requires
`EP_PLATFORM`; without a declared platform the configure fails (pass `-UEP_PREBUILT_PREFIX`; a
ClangBuildAnalyzer binary is found on `PATH` with `CLANG_BUILD_ANALYZER_SOURCE=SYSTEM`). Phase 1:
the sanitizer marker of the prefix agrees with the requested sanitizer, and every stamp names the
requested variant and sanitizer and the declared platform; a sanitizer prefix without stamps is
rejected, since its instrumentation cannot be verified. Phase 2 (end of `ExternalDeps.cmake`):
every stamp matches the expected identity of its graph node (hash, `toolchain_id`, variant,
sanitizer, platform). A local prebuilt prefix therefore needs a verified `toolchain_id` in the
platform declaration; a placeholder such as `unverified-ubuntu-26.04-gcc` makes the configure
report a `toolchain_id` mismatch. `EP_TOOLCHAIN_ID` does not help, because it is mutually exclusive
with `EP_PLATFORM`.

### Contracts for prefixes assembled from assets

- A sanitizer prefix assembled from assets contains the marker described above, and every asset
  carries its `.ep-ready/<id>.stamp` with `sanitizer=`.
- The builder runs with `EP_PLATFORM`, with `ASAN_OPTIONS=detect_leaks=0` for `asan`, and runs
  `check-sanitizer-prefix.sh <sanitizer> <prefix>` after the build.
- `ep_check_prebuilt_stamps()` and `_ep_stamp_read` can be reused for plain prebuilt prefixes.

## Profiles

A profile (`profiles/app.json`, `"profile": "app"`) lists the root nodes and the platforms a
product needs. An application selects it with `PROFILE=deps-build/profiles/app.json` (for
`ep-hash.cmake`) and gets the closure of its roots.

## private

A node with `"private": true` is internal to the graph. `PUBLIC=ON` leaves private nodes out of
the closure, and asking for one by name (`NODES`, `EXPLAIN`) fails.

## Inputs read but not defined here

`cmake/Common.cmake` reads these variables from the including project. Each has a default, so
`cmake/ExternalDeps.cmake` can be included standalone:

| Variable | Default |
|---|---|
| `EP_BUILD_GUI` | `OFF` |
| `EP_BUILD_TESTS` | `OFF` |
| `EP_BUILD_INTEGRATION_TESTS` | `OFF` |
| `EP_BUILD_BENCHMARKS` | `OFF` |
| `EP_ENABLE_LTO` | `OFF` |
| `EP_USE_CCACHE` | `OFF` |
| `EP_ENABLE_TRACY` | `OFF` |
| `EP_HARDEN_ASAN_DLLS` | `OFF` |
| `CCACHE_PROGRAM` | found with `find_program(ccache)` when `EP_USE_CCACHE` is on and it is not set |

`EP_BUILD_TYPE` is a sticky cache string, independent of the build type of the including project
(on the MSVC ABI it follows `CMAKE_BUILD_TYPE`).

## Builder

The builder turns the dependency graph into published assets. It consists of
`.github/workflows/build.yml` and `scripts/builder-*.sh` (`builder-plan.sh`, `builder-leg.sh`,
`builder-package.sh`, `builder-publish.sh`, shared helpers in `builder-lib.sh`).

### Entry point

`CMakeLists.txt` is the standalone entry of a leg: it configures every declared node and writes
`<build>/ep-targets.tsv` (one `<id>\t<source dir>` row per node, in dependency order). The leg builds
the nodes in units (adjacent nodes of one recipe) and packages each node separately.

### Workflow

Triggers: `push` to `main` and `pr/**`, `workflow_dispatch`, `delete` and `pull_request`
(`opened`, `synchronize`, `reopened`, `closed`). A manual `workflow_dispatch` takes the optional input
`legs`: a comma-separated list of platform ids or leg ids (`macos-26-arm64`,
`ubuntu-26.04-gcc/relwithdebinfo-tsan`) that limits the run to those legs. A partial run builds and
uploads into the draft but does not publish a release. Jobs:

- `plan`: graph gates, pin checks, legs, expected nodes and the carry sources; writes `plan.json`
  (an Actions artifact, the only data besides the draft that travels between jobs). A pull request
  runs only these gates.
- `carry`: creates the draft release of the run and copies the assets that did not change from
  earlier releases.
- `pass-1`, `pass-2`: one job per leg (platform and variant). `pass-2` builds what `pass-1` could
  not finish in its time limit; it also checks that the draft is complete.
- `publish`: checks that the draft holds exactly the expected assets, writes and attests
  `manifest.json`, publishes the release and applies retention.
- `cleanup`: for a deleted or closed `pr/<id>` branch removes its releases, drafts and tags (and the
  branch of a closed pull request).

Maintainer flow: push the change to a branch `pr/<id>`; the run builds the prerelease
`pr-<id>-<run_id>`. A pull request from a fork runs the gates only (read-only token, nothing is
published); a maintainer pushes the change to `pr/<id>` to get assets.

### Recovery

"Re-run failed jobs" continues from the draft: nodes whose assets are already there are not built
again. If the source of a carried asset has disappeared, use "Re-run all jobs": a fresh `plan`
rebuilds that node.

### Assets and manifest

- Binaries: `<node>-<platform>-<variant>-<hash>.tar.zst`; symbols:
  `<node>-<platform>-<variant>-<hash>.symbols.tar.zst`. `<hash>` is the full 64-hex hash of the node.
  The `gtest` asset holds `gtest-<build_type>/` and matches the `CMAKE_BUILD_TYPE` of its leg.
- `manifest.json` (schema 1): `schema`, `release` (tag), `channel` (`main` or `pr`), `branch`,
  `commit`, `license_dir`, `legs` (`platform`, `variant`, `sanitizer`, `toolchain_id`, `prefix`) and
  `assets` (`node`, `platform`, `variant`, `sanitizer`, `toolchain_id`, `hash`, `kind`, `name`,
  `sha256`, `size`, `sources`, `built_in`).

### Retention and prereleases

Tags are `main-<run_id>` and `pr-<id>-<run_id>`, never reused. A main release is published as
latest; a pull request release is a prerelease. After publication a main run deletes the older
`main-*` releases and drafts; a `pr/<id>` run deletes its older `pr-<id>-*` ones. A failed or
incomplete run publishes and deletes nothing. A release of the same channel with a larger run id is
never replaced.

### Licences

Each binaries asset carries the licence files of its node in `share/licenses/<node>/`
(taken from the node's source directory, otherwise from `licenses/<node>/`); the manifest names the
directory in `license_dir`.

### Private nodes

A node marked `private` is not part of a public build. `ASIO_SDK_SOURCE` stays `AUTO` and the node is
skipped; on Linux the platform passes `OFF`.

### Consumer contract

- Releases: the latest main release (`GET /releases/latest`), or the newest published release whose
  tag starts with `pr-<id>-`. A run of `pr/<id>` that changes no hash (`skip=true`) creates no
  prerelease; then take the latest main release.
- Selection: compute the hash with `ep-hash.cmake` (`PUBLIC=ON`, the profile, platform and
  variant) and match `hash` in the manifest. Asset names are not parsed.
- Verification: compare `sha256` with the manifest and run
  `gh attestation verify <file> -R <repo> --signer-workflow <repo>/.github/workflows/build.yml`.
  The source ref is not pinned: a carried asset may come from a `pr/*` run; `built_in` names the
  release that produced it.
- Assembly: extract the binaries assets (and optionally the symbols assets) into one prefix. For a
  sanitizer leg write the marker `.ep-tsan` or `.ep-asan` (see "Sanitizer variants"). The `prefix` of
  the leg in the manifest is the path the assets were built at, not a path the consumer must use: a
  consumer may assemble the prefix anywhere (typically its own derived prefix) as long as it rewrites
  the paths the assets hold; `fetch_ep.py` does this (see "Consuming prebuilt artifacts").

### GitHub API budget

`GITHUB_TOKEN` allows 1000 REST requests per hour per repository. `carry` spends two requests per
carried asset (`GET` and upload) plus the listings. A leg pass spends up to four listings, one `GET`
per unpacked node and two uploads per built node. When the limit is exhausted `bl_gh` waits for the
reset; in `pass-1` and `pass-2` not beyond `BUILDER_JOB_START` plus 345 minutes, after which the job
fails and "Re-run failed jobs" continues.

### Line endings

`.gitattributes` keeps `*.sh`, `*.cmake`, `CMakeLists.txt` and `*.patch` as LF on every platform;
CRLF breaks the scripts and the hashes of recipes and patches.

## Consuming prebuilt artifacts

`scripts/fetch_ep.py` (Python 3.8 or newer, standard library only; use `python` on Windows) selects a
published release, verifies its assets and places them in the prefix a local from-source build of the
same variant would use. Assets keep the builder prefix of `legs[].prefix`; the fetch rewrites the paths
that need it to the consumer prefix.

### Order of steps

1. Configure the consumer with the `cmake_args` printed by `--check`, passed last on the configure
   command line (`-DEP_PLATFORM=...`, `-DEP_LTO=...` and one `-D<NAME>_SOURCE=<mode>` per dependency).
   Do not pass an install prefix: the configure derives it and creates it with its lock file and empty
   directories.
2. Read the configured prefix (`EXTERNAL_INSTALL_PREFIX` in `CMakeCache.txt`) and fetch into it.
3. Reconfigure, so that the covered dependencies are no longer declared as build targets.
4. Build.

        python3 scripts/fetch_ep.py --platform <id> --variant <v> \
                --profile profiles/app.json [--pr <id>] [--repo <owner/name>] --check
        python3 scripts/fetch_ep.py ... --prefix <configured prefix>

`--check` downloads only `manifest.json` and changes nothing. `--pr <id>` adds the newest published
`pr-<id>-*` prerelease as a candidate after the latest main release; the first release whose manifest
covers the whole closure of the leg is used, and assets of different releases are never mixed.

`--prefix` fetches only into an empty prefix: besides the configure's `.superbuild.lock`, the marker
`.ep-<sanitizer>` of the variant and empty directories, it must hold nothing. Fetching again into the
same prefix fails with `prefix holds a local build or an earlier fetch`; the message names the next
action: remove the prefix and fetch again, or use another build root. The fetch downloads every asset,
checks its SHA256 against the manifest and runs `gh attestation verify`; it then extracts into a
staging directory, relocates, verifies, and only then moves the tree into the prefix under the prefix
lock (`FETCH_EP_LOCK_WAIT` seconds, default 600). On any failure nothing is moved into the prefix.

### Output and exit codes

Stdout holds `key=value` lines, also appended to `$GITHUB_OUTPUT` when it is set: `status`
(`found` or `missing`), `release`, `missing` (comma separated node ids), `prefix` (with `--prefix`) and
`cmake_args`. Diagnostics go to stderr.

| Code | Meaning |
|---|---|
| 0 | done (`--check`: the whole closure is published) |
| 3 | missing: no checked release covers the whole closure; `missing` lists the nodes |
| 1 | error: verification, relocation, network or API failure, non-empty prefix |
| 2 | usage error |

### Relocation classes

| Class | What it is | Handling |
|---|---|---|
| T | text files (`.pc`, `.la`, CMake files, `.prl`, `.pri`, scripts) | every spelling of the builder prefix is rewritten to the consumer prefix; a leftover fails |
| E | ELF run paths | `patchelf` rewrites `DT_RPATH`/`DT_RUNPATH` entries to `$ORIGIN`-relative ones; a leftover in a run path or `DT_NEEDED` fails |
| M | Mach-O install names and `LC_RPATH` | `install_name_tool` rewrites them to `@rpath/<name>` or `@loader_path/<relative path>`, then `codesign` re-signs ad hoc; a leftover fails |
| S | other occurrences inside binaries (embedded directory strings, configuration strings) | not rewritten; reported as a warning per file with a count |

Binaries are never patched by byte replacement. Windows binaries have no run paths: only class T
applies. `--scan <dir> --from <builder-prefix>` runs only the classification over a directory, prints
`scan: T=<n> E=<n> M=<n> S=<n>` and exits 1 on T, E or M.

### Required tools

- all platforms: `cmake`, `gh` 2.49 or newer (`gh attestation` needs it) and a token usable by `gh`
  (`gh auth login` or `GH_TOKEN`);
- Linux: `patchelf` and `readelf`;
- macOS: the Xcode command line tools (`otool`, `install_name_tool`, `codesign`).

A missing tool is an error that names the tool and the install command.

### Private sources

A source variable of a private node is emitted as `AUTO` in `cmake_args`: strict platform checking
counts it as `BUILD`, a consumer holding the node's source builds it, and a public consumer skips it
with a status line. A private node that the platform declares `OFF` stays `OFF`.

## ext/

Out-of-tree projects will be wired in through `ext/<project>/`; the layout is defined by a
later change.
