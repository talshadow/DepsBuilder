#!/usr/bin/env bash
# Plan stage of the dependency builder. Subcommands:
#
#   builder-plan.sh plan [--gates-only] [--dry-run] --repo R --ref REF --commit SHA
#                        --runners <file> --out <dir>
#       Gates (graph check, pin check of every leg), legs, expected nodes, carry sources, plan.json.
#       With --gates-only only the gates run (--ref, --runners, --out are not needed). With --dry-run
#       GitHub is not touched: there is no earlier release to carry from.
#   builder-plan.sh draft --repo R --plan <plan.json>
#       Creates the draft release of the run (or returns the existing draft with the same tag).
#   builder-plan.sh carry --repo R --plan <plan.json> --draft-id D [--tmp <dir>]
#       Copies every carried asset of the plan into the draft.
#
# plan.json (schema 1) is the single source for builder-leg.sh and builder-publish.sh:
#   top:  schema, repo, ref, channel (main|pr), branch, pr_id (null for main), commit, run_id, tag,
#         legs[]
#   leg:  leg_id (<platform>/<variant>), platform, variant, sanitizer, runs_on, shell, prefix,
#         toolchain_id, toolchain_file (null = none), ep_lto, build_type, sources[] ({var, mode,
#         private}), nodes[]
#   node: id, hash, recipe, status (missing|carry), names ({binaries, symbols}), source (null for
#         missing; for carry {tag, built_in, binaries: {id, sha256}, symbols: {id, sha256}})
# --runners is a JSON object by platform id with runs_on, shell and prefix (the prefix root).
#
# Outputs (GITHUB_OUTPUT, small values only): skip, legs (matrix), tag; draft_id for `draft`.

set -euo pipefail

bp_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=builder-lib.sh
source "$bp_dir/builder-lib.sh"

bp_tab="$(printf '\t')"

bp_usage() {
    die "usage: builder-plan.sh plan|draft|carry ... (see the header of $bp_dir/builder-plan.sh)"
}

# bp_need <name> <value>: a required option must be present.
bp_need() {
    [ -n "$2" ] || die "option --$1 is required"
}

# bp_profiles: absolute paths of the profiles, one per line (profiles/*.json, ext/*/profiles/*.json).
bp_profiles() {
    local root f
    root="$(bl_root)"
    shopt -s nullglob
    for f in "$root"/profiles/*.json "$root"/ext/*/profiles/*.json; do
        echo "$f"
    done
    shopt -u nullglob
}

# bp_profile_has_platform <profile> <platform>
bp_profile_has_platform() {
    jq -e --arg p "$2" '.platforms | index($p) != null' "$1" >/dev/null
}

# bp_merge_hashes <out> <tsv...>: union of "<id>\t<hash>[\t...]" files into "<id>\t<hash>" lines. The
# same id with different hashes breaks the invariant that a hash does not depend on the profile.
bp_merge_hashes() {
    local out="$1" dup
    shift
    cat "$@" | cut -f1,2 | LC_ALL=C sort -u >"$out"
    dup="$(cut -f1 "$out" | uniq -d | head -n 1)"
    if [ -n "$dup" ]; then
        die "node $dup has different hashes in different profiles of one leg; the hash must not depend on the profile: fix the profiles or the graph"
    fi
}

# bp_ref_channel <ref>: prints "<channel> <branch> <pr_id|->" or dies.
bp_ref_channel() {
    local id
    case "$1" in
    refs/heads/main)
        echo "main main -"
        return 0
        ;;
    refs/heads/pr/*)
        id="${1#refs/heads/pr/}"
        if printf '%s' "$id" | grep -Eq '^[a-z0-9][a-z0-9-]*$'; then
            echo "pr pr/$id $id"
            return 0
        fi
        die "ref $1: the pr/<id> branch id must match [a-z0-9-]+; push to pr/<id> with such an id"
        ;;
    esac
    die "ref $1: builds run only on main and pr/<id>; push to main or pr/<id>, or dispatch from one of them"
}

# bp_gates <work>: graph check and the pin check of every leg against every profile of its platform.
bp_gates() {
    local work="$1" root p v prof graph
    root="$(bl_root)"
    graph="$root/graph/ep-graph.json"
    cmake "-DDEPS_BUILD_DIR=$root" -DCHECK=ON -P "$root/scripts/ep-graph-generate.cmake" ||
        die "the committed graph is stale; run: cmake -P deps-build/scripts/ep-graph-generate.cmake and commit graph/ep-graph.json"
    bp_profiles >"$work/profiles.txt"
    [ -s "$work/profiles.txt" ] || die "no profiles found under profiles/ or ext/*/profiles/"
    bp_platforms "$work" >"$work/platforms.txt"
    while IFS= read -r p; do
        for v in $(jq -r --arg p "$p" '.platforms[$p].variants[]' "$graph"); do
            while IFS= read -r prof; do
                if bp_profile_has_platform "$prof" "$p"; then
                    bl_ep_hash "$work/pins.out" "-DGRAPH=$graph" "-DPLATFORM=$p" "-DVARIANT=$v" \
                        "-DPROFILE=$prof" -DMODE=verify-pins -DPUBLIC=ON
                else
                    log "profile $(basename "$prof") does not list $p; skipped for $p/$v"
                fi
            done <"$work/profiles.txt"
        done
    done <"$work/platforms.txt"
}

# bp_platforms <work>: the sorted union of the platforms of all profiles.
bp_platforms() {
    local prof
    while IFS= read -r prof; do
        jq -r '.platforms[]' "$prof"
    done <"$1/profiles.txt" | LC_ALL=C sort -u
}

# bp_build_legs <work> <runners>: legs.json (array of legs without nodes) and nodes_<n>.json per leg.
bp_build_legs() {
    local work="$1" runners="$2" root graph p v prof n=0 runner
    root="$(bl_root)"
    graph="$root/graph/ep-graph.json"
    echo '[]' >"$work/legs.json"
    while IFS= read -r p; do
        runner="$(jq -c --arg p "$p" '.[$p] // empty' "$runners")"
        [ -n "$runner" ] || die "platform $p has no runner: add $p to the runner table in build.yml"
        printf '%s' "$runner" | jq -e 'has("runs_on") and has("shell") and has("prefix")' >/dev/null ||
            die "the runner entry of $p needs runs_on, shell and prefix: fix the runner table in build.yml"
        for v in $(jq -r --arg p "$p" '.platforms[$p].variants[]' "$graph"); do
            n=$((n + 1))
            bl_ep_hash "$work/leg_$n.tsv" "-DGRAPH=$graph" "-DPLATFORM=$p" "-DVARIANT=$v" -DMODE=leg
            jq -Rn --arg platform "$p" --arg variant "$v" --argjson runner "$runner" '
                [inputs | split("\t")] as $r
                | def kv($k): ([$r[] | select(.[0] == $k) | .[1]] | .[0]);
                {leg_id: "\($platform)/\($variant)", platform: $platform, variant: $variant,
                 sanitizer: kv("sanitizer"), runs_on: $runner.runs_on, shell: $runner.shell,
                 prefix: "\($runner.prefix)/\($platform)/\($variant)",
                 toolchain_id: kv("toolchain_id"),
                 toolchain_file: (kv("toolchain_file") | if . == "" then null else . end),
                 ep_lto: (kv("ep_lto") == "true"), build_type: kv("build_type"),
                 sources: [$r[] | select(.[0] == "source")
                           | {var: .[1], mode: .[2], private: (.[3] == "1")}]}' \
                "$work/leg_$n.tsv" >"$work/leg_$n.json"
            : >"$work/hashes_$n.list"
            local k=0
            while IFS= read -r prof; do
                if bp_profile_has_platform "$prof" "$p"; then
                    k=$((k + 1))
                    bl_ep_hash "$work/hash_${n}_$k.tsv" "-DGRAPH=$graph" "-DPLATFORM=$p" \
                        "-DVARIANT=$v" "-DPROFILE=$prof" -DMODE=hash -DPUBLIC=ON
                    echo "$work/hash_${n}_$k.tsv" >>"$work/hashes_$n.list"
                else
                    log "profile $(basename "$prof") does not list $p; skipped for $p/$v"
                fi
            done <"$work/profiles.txt"
            # shellcheck disable=SC2046
            bp_merge_hashes "$work/nodes_$n.tsv" $(cat "$work/hashes_$n.list")
            jq -Rn --arg platform "$p" --arg variant "$v" --slurpfile g "$graph" '
                [inputs | split("\t") | {id: .[0], hash: .[1]}]
                | map(. as $n
                      | {id: $n.id, hash: $n.hash, recipe: $g[0].nodes[$n.id].recipe,
                         names: {binaries: "\($n.id)-\($platform)-\($variant)-\($n.hash).tar.zst",
                                 symbols: "\($n.id)-\($platform)-\($variant)-\($n.hash).symbols.tar.zst"}})' \
                "$work/nodes_$n.tsv" >"$work/nodes_$n.json"
            jq --slurpfile l "$work/leg_$n.json" '. + $l' "$work/legs.json" >"$work/legs.tmp"
            mv "$work/legs.tmp" "$work/legs.json"
        done
    done <"$work/platforms.txt"
    echo "$n" >"$work/leg_count"
}

# bp_source_entries <work> <tag> <id> <check_eligible:0|1> <out.json>: reads one carry source and
# writes the array of carry entries it gives (possibly empty).
bp_source_entries() {
    local work="$1" tag="$2" id="$3" check="$4" out="$5" repo="$BP_REPO" mid commit rc
    echo '[]' >"$out"
    if ! printf '%s' "$tag" | grep -Eq '^(main-[0-9]+|pr-[a-z0-9-]+-[0-9]+)$'; then
        warn "carry source $tag: the tag has an unexpected format; the source gives nothing"
        return 0
    fi
    bl_draft_assets "$repo" "$id" >"$work/src_assets.tsv"
    mid="$(awk -F'\t' '$1 == "manifest.json" {print $2}' "$work/src_assets.tsv" | head -n 1)"
    if [ -z "$mid" ]; then
        warn "carry source $tag has no manifest.json; the source gives nothing"
        return 0
    fi
    rc=0
    bl_gh -H 'Accept: application/octet-stream' "repos/$repo/releases/assets/$mid" \
        >"$work/src_manifest.json" 2>/dev/null || rc=$?
    if [ "$rc" -ne 0 ] || ! jq -e '(.commit | type == "string") and (.assets | type == "array")' \
        "$work/src_manifest.json" >/dev/null 2>&1; then
        warn "carry source $tag: manifest.json is missing or not a manifest; the source gives nothing"
        return 0
    fi
    commit="$(jq -r '.commit' "$work/src_manifest.json")"
    if ! printf '%s' "$commit" | grep -Eq '^[0-9a-f]{40}$'; then
        warn "carry source $tag: commit '$commit' in the manifest is not a 40-hex sha; the source is not eligible"
        return 0
    fi
    if [ "$check" = "1" ]; then
        if ! git -C "$(bl_root)" cat-file -e "${commit}^{commit}" 2>/dev/null; then
            warn "carry source $tag: commit $commit is unknown in this checkout; the source is not eligible"
            return 0
        fi
        rc=0
        git -C "$(bl_root)" diff --quiet "$commit" HEAD -- .github scripts CMakeLists.txt .gitattributes ||
            rc=$?
        if [ "$rc" -eq 1 ]; then
            log "carry source $tag: builder files differ from the current commit; not eligible"
            return 0
        elif [ "$rc" -ne 0 ]; then
            warn "carry source $tag: git diff failed (rc=$rc); the source is not eligible"
            return 0
        fi
    fi
    jq -n --arg tag "$tag" --slurpfile exp "$work/expected.json" \
        --slurpfile m "$work/src_manifest.json" --rawfile at "$work/src_assets.tsv" '
        ($at | split("\n") | map(select(length > 0) | split("\t") | {(.[0]): .[1]}) | add // {}) as $ids
        | def ent($h; $k):
              [$m[0].assets[]
               | select(.hash == $h and .kind == $k
                        and ((.sha256 // "") | test("^[0-9a-f]{64}$"))
                        and ((.built_in // "") | test("^(main-[0-9]+|pr-[a-z0-9-]+-[0-9]+)$")))]
              | .[0];
          [$exp[0][] | . as $e
           | ent($e.hash; "binaries") as $b | ent($e.hash; "symbols") as $s
           | select($b != null and $s != null
                    and ($ids[$e.binaries] != null) and ($ids[$e.symbols] != null))
           | {hash: $e.hash, tag: $tag, built_in: $b.built_in,
              binaries: {id: ($ids[$e.binaries] | tonumber), sha256: $b.sha256},
              symbols: {id: ($ids[$e.symbols] | tonumber), sha256: $s.sha256}}]' >"$out"
    log "carry source $tag gives $(jq 'length' "$out") node(s)"
}

# bp_collect_carry <work> <channel>: carry.json (object hash -> entry), main first. Sets
# $work/latest_ok and latest_assets.tsv for the "no change" check.
bp_collect_carry() {
    local work="$1" channel="$2" repo="$BP_REPO" rc=0 line tag id n=0
    echo '{}' >"$work/carry.json"
    echo 0 >"$work/latest_ok"
    : >"$work/latest_assets.tsv"
    : >"$work/entry_files"
    line="$(bl_gh "repos/$repo/releases/latest" --jq '[.tag_name, .id] | @tsv' 2>"$work/err.txt")" || rc=$?
    if [ "$rc" -ne 0 ]; then
        if grep -q 'HTTP 404' "$work/err.txt"; then
            log "no latest release in $repo yet: nothing to carry from main"
            line=""
        else
            cat "$work/err.txt" >&2
            die "cannot read the latest release of $repo; re-run the workflow"
        fi
    fi
    if [ -n "$line" ]; then
        tag="$(printf '%s' "$line" | cut -f1)"
        id="$(printf '%s' "$line" | cut -f2)"
        n=$((n + 1))
        bp_source_entries "$work" "$tag" "$id" 0 "$work/entries_$n.json"
        if printf '%s' "$tag" | grep -Eq '^main-[0-9]+$'; then
            cp "$work/src_assets.tsv" "$work/latest_assets.tsv"
            echo 1 >"$work/latest_ok"
        fi
        echo "$work/entries_$n.json" >>"$work/entry_files"
    fi
    if [ "$channel" = "main" ]; then
        bl_releases "$repo" | awk -F'\t' '$3 == "false" && $1 ~ /^pr-[a-z0-9-]+-[0-9]+$/ {print $1 "\t" $2}' \
            >"$work/pr_releases.tsv"
        while IFS="$bp_tab" read -r tag id; do
            n=$((n + 1))
            bp_source_entries "$work" "$tag" "$id" 1 "$work/entries_$n.json"
            echo "$work/entries_$n.json" >>"$work/entry_files"
        done <"$work/pr_releases.tsv"
    else
        log "prerelease build: carrying from main only"
    fi
    if [ -s "$work/entry_files" ]; then
        # shellcheck disable=SC2046
        jq -s 'reduce (.[][]) as $e ({}; if has($e.hash) then . else .[$e.hash] = $e end)' \
            $(cat "$work/entry_files") >"$work/carry.json"
    fi
}

bp_plan() {
    local gates_only=0 dry=0 repo="" ref="" commit="" runners="" out=""
    while [ $# -gt 0 ]; do
        case "$1" in
        --gates-only) gates_only=1 ;;
        --dry-run) dry=1 ;;
        --repo) repo="${2:-}"; shift ;;
        --ref) ref="${2:-}"; shift ;;
        --commit) commit="${2:-}"; shift ;;
        --runners) runners="${2:-}"; shift ;;
        --out) out="${2:-}"; shift ;;
        *) die "plan: unknown option $1" ;;
        esac
        shift
    done
    local work channel branch pr_id run_id tag n i legs_json total
    work="$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/builder-plan.XXXXXX")"
    # shellcheck disable=SC2064
    trap "rm -rf '$work'" EXIT
    if [ "$gates_only" -eq 1 ]; then
        bp_gates "$work"
        log "gates passed"
        return 0
    fi
    bp_need repo "$repo"
    bp_need ref "$ref"
    bp_need commit "$commit"
    bp_need runners "$runners"
    bp_need out "$out"
    [ -f "$runners" ] || die "runner table $runners not found; the workflow writes it from its env block"
    local rc_out
    rc_out="$(bp_ref_channel "$ref")" || exit 1
    channel="$(echo "$rc_out" | cut -d' ' -f1)"
    branch="$(echo "$rc_out" | cut -d' ' -f2)"
    pr_id="$(echo "$rc_out" | cut -d' ' -f3)"
    run_id="${GITHUB_RUN_ID:-}"
    if [ -z "$run_id" ] && [ "$dry" -eq 1 ]; then
        run_id=0
    fi
    printf '%s' "$run_id" | grep -Eq '^[0-9]+$' ||
        die "GITHUB_RUN_ID must be a number (got '$run_id'); run inside a workflow or use --dry-run"
    if [ "$channel" = "main" ]; then
        tag="main-$run_id"
    else
        tag="pr-$pr_id-$run_id"
    fi
    BP_REPO="$repo"
    mkdir -p "$out"

    bp_gates "$work"
    bp_build_legs "$work" "$runners"
    n="$(cat "$work/leg_count")"

    total=0
    i=1
    while [ "$i" -le "$n" ]; do
        total=$((total + $(jq 'length' "$work/nodes_$i.json")))
        i=$((i + 1))
    done
    if [ $((2 * total + 1)) -gt 1000 ]; then
        die "the plan needs $((2 * total + 1)) release assets, over the limit of 1000: reduce profiles or legs"
    fi

    : >"$work/expected.list"
    i=1
    while [ "$i" -le "$n" ]; do
        echo "$work/nodes_$i.json" >>"$work/expected.list"
        i=$((i + 1))
    done
    # shellcheck disable=SC2046
    jq -s '[.[][] | {hash, binaries: .names.binaries, symbols: .names.symbols}] | unique_by(.hash)' \
        $(cat "$work/expected.list") >"$work/expected.json"

    if [ "$dry" -eq 1 ]; then
        log "dry run: no earlier release, nothing to carry"
        echo '{}' >"$work/carry.json"
        echo 0 >"$work/latest_ok"
        : >"$work/latest_assets.tsv"
    else
        bp_collect_carry "$work" "$channel"
    fi

    # Nodes with their status, then the leg list with the nodes.
    cp "$work/legs.json" "$work/legs_full.json"
    i=1
    while [ "$i" -le "$n" ]; do
        jq --slurpfile c "$work/carry.json" --slurpfile nodes "$work/nodes_$i.json" --argjson idx "$((i - 1))" '
            .[$idx].nodes = ($nodes[0] | map(
                ($c[0][.hash]) as $e
                | if $e == null then . + {status: "missing", source: null}
                  else . + {status: "carry",
                            source: {tag: $e.tag, built_in: $e.built_in,
                                     binaries: $e.binaries, symbols: $e.symbols}} end))' \
            "$work/legs_full.json" >"$work/legs_full.tmp"
        mv "$work/legs_full.tmp" "$work/legs_full.json"
        i=$((i + 1))
    done

    local missing skip=false
    missing="$(jq '[.[].nodes[] | select(.status == "missing")] | length' "$work/legs_full.json")"
    if [ "$missing" -eq 0 ]; then
        if [ "$(cat "$work/latest_ok")" = "1" ]; then
            jq -r '.[].nodes[] | .names.binaries, .names.symbols' "$work/legs_full.json" |
                LC_ALL=C sort -u >"$work/want.txt"
            awk -F'\t' '$1 != "manifest.json" {print $1}' "$work/latest_assets.tsv" |
                LC_ALL=C sort -u >"$work/have.txt"
            if cmp -s "$work/want.txt" "$work/have.txt"; then
                log "no change: every node is carried and the set equals the latest main release"
                skip=true
            else
                log "every node is carried, but the set differs from the latest main release: publishing a new release"
            fi
        else
            log "every node is carried, but there is no usable latest main release: publishing a new release"
        fi
    fi

    jq -c -n --arg repo "$repo" --arg ref "$ref" --arg channel "$channel" --arg branch "$branch" \
        --arg pr "$pr_id" --arg commit "$commit" --argjson run_id "$run_id" --arg tag "$tag" \
        --slurpfile legs "$work/legs_full.json" '
        {schema: 1, repo: $repo, ref: $ref, channel: $channel, branch: $branch,
         pr_id: (if $pr == "-" then null else $pr end), commit: $commit, run_id: $run_id,
         tag: $tag, legs: $legs[0]}' >"$out/plan.json"

    legs_json="$(jq -c '[.legs[] | {leg_id, platform, variant, runs_on, shell, sanitizer, prefix}]' "$out/plan.json")"
    if [ "${#legs_json}" -gt 1000000 ]; then
        die "the leg matrix is over 1 MB (the job output limit): reduce profiles or legs"
    fi
    bl_out skip "$skip"
    bl_out legs "$legs_json"
    bl_out tag "$tag"
    log "plan written to $out/plan.json: $n leg(s), $missing missing node(s), tag $tag"
}

bp_draft() {
    local repo="" plan="" tag commit id
    while [ $# -gt 0 ]; do
        case "$1" in
        --repo) repo="${2:-}"; shift ;;
        --plan) plan="${2:-}"; shift ;;
        *) die "draft: unknown option $1" ;;
        esac
        shift
    done
    bp_need repo "$repo"
    bp_need plan "$plan"
    [ -f "$plan" ] || die "plan file $plan not found; download the plan artifact first"
    tag="$(jq -r '.tag' "$plan")"
    commit="$(jq -r '.commit' "$plan")"
    id="$(bl_releases "$repo" | awk -F'\t' -v t="$tag" '$1 == t && $3 == "true" {print $2}' | head -n 1)"
    if [ -n "$id" ]; then
        log "draft $tag already exists (id $id): re-run reuses it"
    else
        id="$(bl_gh -X POST "repos/$repo/releases" -f "tag_name=$tag" -f "target_commitish=$commit" \
            -F draft=true --jq '.id')"
        [ -n "$id" ] || die "creating the draft $tag returned no id; re-run failed jobs"
        log "created draft $tag (id $id)"
    fi
    bl_out draft_id "$id"
    echo "$id"
}

bp_carry() {
    local repo="" plan="" draft="" tmp="${RUNNER_TEMP:-${TMPDIR:-/tmp}}" tag name id sha file got count=0
    while [ $# -gt 0 ]; do
        case "$1" in
        --repo) repo="${2:-}"; shift ;;
        --plan) plan="${2:-}"; shift ;;
        --draft-id) draft="${2:-}"; shift ;;
        --tmp) tmp="${2:-}"; shift ;;
        *) die "carry: unknown option $1" ;;
        esac
        shift
    done
    bp_need repo "$repo"
    bp_need plan "$plan"
    bp_need draft-id "$draft"
    [ -f "$plan" ] || die "plan file $plan not found; download the plan artifact first"
    local list
    list="$(mktemp "$tmp/builder-carry.XXXXXX")"
    jq -r '.legs[].nodes[] | select(.status == "carry")
           | [.source.tag, .names.symbols, .source.symbols.id, .source.symbols.sha256],
             [.source.tag, .names.binaries, .source.binaries.id, .source.binaries.sha256]
           | @tsv' "$plan" | awk '!seen[$2]++' >"$list"
    while IFS="$bp_tab" read -r tag name id sha; do
        file="$tmp/$name"
        if ! (bl_asset_get "$repo" "$id" "$file"); then
            rm -f "$list" "$file"
            die "carried asset $name of release $tag is not available; re-run all jobs: a fresh plan rebuilds the node"
        fi
        got="$(cmake -E sha256sum "$file")"
        got="${got%% *}"
        if [ "$got" != "$sha" ]; then
            rm -f "$list" "$file"
            die "carried asset $name of release $tag has sha256 $got, the manifest says $sha; re-run all jobs: a fresh plan rebuilds the node"
        fi
        bl_asset_put "$repo" "$draft" "$file"
        rm -f "$file"
        count=$((count + 1))
    done <"$list"
    rm -f "$list"
    log "carried $count asset(s) into draft $draft"
}

bp_main() {
    [ $# -ge 1 ] || bp_usage
    local cmd="$1"
    shift
    case "$cmd" in
    plan) bp_plan "$@" ;;
    draft) bp_draft "$@" ;;
    carry) bp_carry "$@" ;;
    *) bp_usage ;;
    esac
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
    bp_main "$@"
fi
