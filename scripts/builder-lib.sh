# shellcheck shell=bash
# Shared helpers of the dependency builder. For `source` ONLY; the sourcing script sets
# `set -euo pipefail` itself. Consumers: builder-plan.sh, builder-leg.sh, builder-publish.sh.
#
# Portability rules for every builder-*.sh (bash 3.2 on macOS, MSYS2 on Windows):
#   - no bash 4 features (array builtins that read files, associative arrays, case conversion in
#     parameter expansion) and no GNU-only options of readlink, sed and date;
#   - sha256 goes through `cmake -E sha256sum`;
#   - maps and sets live in jq documents and TSV files under the work directory;
#   - a possibly empty array is expanded as ${a[@]+"${a[@]}"} (bash 3.2 under `set -u` fails on the
#     bare form for an empty array).
#
# Output: stdout carries the data a function returns; every message goes to stderr. Outputs for
# GitHub Actions are written only through bl_out, so local runs without GitHub work.
#
# Environment: GITHUB_OUTPUT (optional), BUILDER_JOB_START (epoch seconds of the job start, used by
# the rate limit deadline in bl_gh), EP_WINLIBS_BIN and EP_CMAKE_BIN (Windows legs).

# Fails the script with a workflow error annotation. The message names what to fix or how to re-run.
die() {
    echo "::error::$*" >&2
    exit 1
}

warn() {
    echo "::warning::$*" >&2
}

# Plain message on stderr: explains every normal "nothing to do" path.
log() {
    echo "$*" >&2
}

# bl_out <key> <value>: appends key=value to $GITHUB_OUTPUT when it is set.
bl_out() {
    if [ -n "${GITHUB_OUTPUT:-}" ]; then
        printf '%s=%s\n' "$1" "$2" >>"$GITHUB_OUTPUT"
    fi
}

# bl_root: the root of the builder checkout (the parent of the directory of this file).
bl_root() {
    (cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
}

# bl_unit_estimate <recipe>: static estimate of one build unit in minutes.
bl_unit_estimate() {
    case "$1" in
    cmake/LibQt.cmake) echo 300 ;;
    *) echo 30 ;;
    esac
}

# bl_ep_hash <out> <cmake -D arguments...>: runs ep-hash.cmake and checks the result file.
bl_ep_hash() {
    local out="$1" rc=0 root
    shift
    root="$(bl_root)"
    rm -f "$out"
    cmake "$@" "-DOUT=$out" -P "$root/scripts/ep-hash.cmake" || rc=$?
    if [ "$rc" -ne 0 ] || [ ! -f "$out" ]; then
        die "ep-hash failed (rc=$rc): cmake $* -DOUT=$out -P $root/scripts/ep-hash.cmake"
    fi
}

# bl_gh <gh api arguments...>: the single wrapper over `gh api`. On a rate limit it waits (primary
# limit: until the reset time, at most 61 minutes; secondary limit: 60 s) and retries up to 3 times,
# unless the wait would pass the job deadline (BUILDER_JOB_START + 345 minutes).
bl_gh() {
    local errf outf rc attempt=0 wait reset now
    errf="$(mktemp)"
    outf="$(mktemp)"
    while :; do
        rc=0
        gh api "$@" >"$outf" 2>"$errf" || rc=$?
        if [ "$rc" -eq 0 ]; then
            cat "$outf"
            rm -f "$errf" "$outf"
            return 0
        fi
        if [ "$attempt" -lt 3 ] && grep -qi 'rate limit' "$errf"; then
            now="$(date +%s)"
            if grep -qi 'secondary rate limit' "$errf"; then
                wait=60
            else
                reset="$(gh api rate_limit 2>/dev/null | jq -r '.resources.core.reset // empty' 2>/dev/null || true)"
                case "$reset" in
                '' | *[!0-9]*) wait=60 ;;
                *) wait=$((reset - now + 1)) ;;
                esac
                if [ "$wait" -lt 1 ]; then wait=1; fi
                if [ "$wait" -gt 3660 ]; then wait=3660; fi
            fi
            if [ -n "${BUILDER_JOB_START:-}" ] && [ $((now + wait)) -gt $((BUILDER_JOB_START + 345 * 60)) ]; then
                rm -f "$errf" "$outf"
                die "rate limit wait would pass the job deadline; re-run failed jobs continues from the draft"
            fi
            attempt=$((attempt + 1))
            log "rate limit hit; waiting ${wait}s (retry ${attempt}/3)"
            sleep "$wait"
            continue
        fi
        cat "$outf"
        cat "$errf" >&2
        rm -f "$errf" "$outf"
        return "$rc"
    done
}

# bl_draft_assets <repo> <release_id>: TSV name, id, digest, size of the uploaded assets only.
bl_draft_assets() {
    bl_gh --paginate "repos/$1/releases/$2/assets" \
        --jq '.[] | select(.state == "uploaded") | [.name, .id, (.digest // ""), .size] | @tsv'
}

# bl_asset_get <repo> <asset_id> <file>: downloads one release asset.
bl_asset_get() {
    local rc=0
    bl_gh -H 'Accept: application/octet-stream' "repos/$1/releases/assets/$2" >"$3" || rc=$?
    if [ "$rc" -ne 0 ] || [ ! -s "$3" ]; then
        rm -f "$3"
        die "cannot download asset id $2 of $1 (rc=$rc); re-run all jobs: a fresh plan rebuilds the node"
    fi
}

# bl_asset_put <repo> <release_id> <file>: uploads a file as an asset of the release (a draft
# without a tag included). Only on a 422 already_exists answer: one listing of the release assets
# (every state), DELETE of the same-named ones by id and one retry.
bl_asset_put() {
    local repo="$1" rid="$2" file="$3" name url errf outf rc=0 aid
    name="$(basename "$file")"
    url="$(bl_gh "repos/$repo/releases/$rid" --jq '.upload_url' | sed 's/{.*//')"
    [ -n "$url" ] || die "release $rid of $repo has no upload_url"
    errf="$(mktemp)"
    outf="$(mktemp)"
    bl_gh -X POST -H 'Content-Type: application/octet-stream' --input "$file" "$url?name=$name" \
        >"$outf" 2>"$errf" || rc=$?
    if [ "$rc" -ne 0 ]; then
        if grep -q 'already_exists' "$outf" "$errf"; then
            log "asset $name already exists in release $rid; replacing it"
            for aid in $(bl_gh --paginate "repos/$repo/releases/$rid/assets" \
                --jq ".[] | select(.name == \"$name\") | .id"); do
                bl_gh -X DELETE "repos/$repo/releases/assets/$aid" >/dev/null
            done
            rc=0
            bl_gh -X POST -H 'Content-Type: application/octet-stream' --input "$file" "$url?name=$name" \
                >"$outf" 2>"$errf" || rc=$?
        fi
        if [ "$rc" -ne 0 ]; then
            cat "$outf" "$errf" >&2
            rm -f "$errf" "$outf"
            die "cannot upload $name to release $rid of $repo (rc=$rc); re-run failed jobs"
        fi
    fi
    rm -f "$errf" "$outf"
}

# bl_releases <repo>: TSV tag, id, draft, prerelease of all releases.
bl_releases() {
    bl_gh --paginate "repos/$1/releases" \
        --jq '.[] | [.tag_name, .id, .draft, .prerelease] | @tsv'
}

# _bl_delete_endpoint <endpoint>: DELETE; a 404 is a success.
_bl_delete_endpoint() {
    local errf rc=0
    errf="$(mktemp)"
    bl_gh -X DELETE "$1" >/dev/null 2>"$errf" || rc=$?
    if [ "$rc" -ne 0 ]; then
        if grep -q 'HTTP 404' "$errf"; then
            log "$1 is already gone (404); nothing to delete"
        else
            cat "$errf" >&2
            rm -f "$errf"
            die "DELETE $1 failed (rc=$rc); re-run failed jobs"
        fi
    fi
    rm -f "$errf"
}

# bl_release_delete <repo> <id> <tag|->: deletes the release and, for a tagged one, its tag.
bl_release_delete() {
    _bl_delete_endpoint "repos/$1/releases/$2"
    if [ "$3" != "-" ]; then
        _bl_delete_endpoint "repos/$1/git/refs/tags/$3"
    fi
}

# bl_leg_missing_assets <plan> <leg_id> <assets.tsv>: names of the assets of the missing nodes of a
# leg that are absent from the asset listing.
bl_leg_missing_assets() {
    local need have
    need="$(mktemp)"
    have="$(mktemp)"
    jq -r --arg leg "$2" \
        '.legs[] | select(.leg_id == $leg) | .nodes[] | select(.status == "missing") | .names.binaries, .names.symbols' \
        "$1" | LC_ALL=C sort -u >"$need"
    cut -f1 "$3" | LC_ALL=C sort -u >"$have"
    LC_ALL=C comm -23 "$need" "$have"
    rm -f "$need" "$have"
}

# bl_leg_env <sanitizer>: the environment of a leg for the current process. Every workflow step is a
# separate process, so each leg subcommand calls it on entry.
bl_leg_env() {
    local d rc=0
    if [ -n "${EP_WINLIBS_BIN:-}" ]; then
        d="$(bl_root)/scripts"
        set +u
        # shellcheck source=/dev/null
        source "$d/ci-winlibs-mcf-env.sh" || rc=$?
        set -u
        [ "$rc" -eq 0 ] || die "cannot activate the WinLibs toolchain (EP_WINLIBS_BIN=$EP_WINLIBS_BIN, EP_CMAKE_BIN=${EP_CMAKE_BIN:-})"
    fi
    if [ "$1" = "asan" ]; then
        export ASAN_OPTIONS=detect_leaks=0
    fi
    if [ "$1" = "tsan" ]; then
        # Instrumented build tools (moc, rcc, qsb, protoc) run during the build: any TSan report
        # would fail it with exit 66 (the linux-gcc-tsan preset sets the same value).
        export TSAN_OPTIONS=report_bugs=0
    fi
    if [ "$(uname -s)" = "Darwin" ]; then
        SDKROOT="$(xcrun --show-sdk-path)"
        export SDKROOT
    fi
}
