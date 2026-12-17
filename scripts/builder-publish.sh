#!/usr/bin/env bash
# Publish stage of the dependency builder. Subcommands:
#
#   builder-publish.sh manifest --repo R --plan <plan.json> --draft-id D --out <manifest.json>
#       Checks that the draft holds exactly the expected assets (two per node and leg; only a
#       manifest.json of an earlier attempt is allowed besides) and writes manifest.json (schema 1).
#       No binary is downloaded: sha256 and size come from the asset listing, or from the plan for
#       carried assets (the listing digest must equal it).
#   builder-publish.sh publish --repo R --plan <plan.json> --draft-id D --ref REF --manifest <file>
#       Uploads the manifest, publishes the draft and applies retention. Idempotent: an already
#       published release only runs retention. A release of the same channel with a larger run id
#       wins: the own draft is deleted and nothing else.
#   builder-publish.sh cleanup --repo R --branch B [--delete-branch]
#       For a pr/<id> branch: waits until no main run can still copy from the prereleases of the
#       branch, then deletes its older releases, drafts and tags (and with --delete-branch the branch).
#
# Retention and cleanup selection are plain functions (bp_retention_select, bp_cleanup_select,
# bp_superseded_by) that can be sourced.
#
# Environment: GITHUB_RUN_ID (cleanup), GITHUB_OUTPUT (optional), see builder-lib.sh.

set -euo pipefail

bp_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=builder-lib.sh
source "$bp_dir/builder-lib.sh"

bp_tab="$(printf '\t')"

bp_usage() {
    die "usage: builder-publish.sh manifest|publish|cleanup ... (see the header of $bp_dir/builder-publish.sh)"
}

# bp_need <name> <value>: a required option must be present.
bp_need() {
    [ -n "$2" ] || die "option --$1 is required"
}

# bp_family <tag>: "main" for main-<n>, "pr-<id>" for pr-<id>-<n>; dies on any other tag.
bp_family() {
    case "$1" in
    main-*)
        if printf '%s' "$1" | grep -Eq '^main-[0-9]+$'; then
            echo main
            return 0
        fi
        ;;
    pr-*)
        if printf '%s' "$1" | grep -Eq '^pr-[a-z0-9-]+-[0-9]+$'; then
            echo "${1%-*}"
            return 0
        fi
        ;;
    esac
    die "tag $1 is not main-<run_id> or pr-<id>-<run_id>"
}

# bp_select_older <family> <run_id> <tag...>: tags of exactly <family>-<number> with a smaller number.
bp_select_older() {
    local fam="$1" cur="$2" t n
    shift 2
    for t in "$@"; do
        if printf '%s' "$t" | grep -Eq "^${fam}-[0-9]+\$"; then
            n="${t##*-}"
            if [ $((10#$n)) -lt $((10#$cur)) ]; then
                echo "$t"
            fi
        fi
    done
}

# bp_retention_select <current_tag> <tag...>: the tags of the channel of the current tag with a
# smaller run id. Newer tags and other channels are never selected.
bp_retention_select() {
    local cur="$1" fam
    shift
    fam="$(bp_family "$cur")" || exit 1
    bp_select_older "$fam" "${cur##*-}" "$@"
}

# bp_cleanup_select <pr_id> <own_run_id> <tag...>: the tags of exactly pr-<id>-<number> with a run id
# smaller than the own one. pr-1-2-7 does not belong to id 1.
bp_cleanup_select() {
    local id="$1" own="$2"
    shift 2
    bp_select_older "pr-$id" "$own" "$@"
}

# bp_superseded_by <current_tag> <tag...>: the tag of the same channel with the largest run id above
# the current one, or nothing.
bp_superseded_by() {
    local cur="$1" fam t n best="" best_n
    shift
    fam="$(bp_family "$cur")" || exit 1
    best_n=$((10#${cur##*-}))
    for t in "$@"; do
        if printf '%s' "$t" | grep -Eq "^${fam}-[0-9]+\$"; then
            n=$((10#${t##*-}))
            if [ "$n" -gt "$best_n" ]; then
                best_n="$n"
                best="$t"
            fi
        fi
    done
    if [ -n "$best" ]; then
        echo "$best"
    fi
}

# bp_expected_names <plan> <out>: the expected asset names, sorted, one per line.
bp_expected_names() {
    jq -r '.legs[].nodes[] | .names.binaries, .names.symbols' "$1" | LC_ALL=C sort >"$2"
}

bp_manifest() {
    local repo="" plan="" draft="" out=""
    while [ $# -gt 0 ]; do
        case "$1" in
        --repo) repo="${2:-}"; shift ;;
        --plan) plan="${2:-}"; shift ;;
        --draft-id) draft="${2:-}"; shift ;;
        --out) out="${2:-}"; shift ;;
        *) die "manifest: unknown option $1" ;;
        esac
        shift
    done
    bp_need repo "$repo"
    bp_need plan "$plan"
    bp_need draft-id "$draft"
    bp_need out "$out"
    [ -f "$plan" ] || die "plan file $plan not found; download the plan artifact first"
    local work root graph
    work="$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/builder-manifest.XXXXXX")"
    # shellcheck disable=SC2064
    trap "rm -rf '$work'" EXIT
    root="$(bl_root)"
    graph="$root/graph/ep-graph.json"

    bl_draft_assets "$repo" "$draft" >"$work/assets.tsv"
    bp_expected_names "$plan" "$work/want.txt"
    cut -f1 "$work/assets.tsv" | LC_ALL=C sort | grep -vx 'manifest.json' >"$work/have_all.txt" || true
    LC_ALL=C uniq "$work/have_all.txt" >"$work/have.txt"
    LC_ALL=C uniq -d "$work/have_all.txt" >"$work/dup.txt"
    LC_ALL=C comm -23 "$work/want.txt" "$work/have.txt" >"$work/missing.txt"
    LC_ALL=C comm -13 "$work/want.txt" "$work/have.txt" >"$work/extra.txt"
    cat "$work/dup.txt" >>"$work/extra.txt"
    if [ -s "$work/missing.txt" ] || [ -s "$work/extra.txt" ]; then
        die "draft $draft of $repo does not hold exactly the expected assets; missing: [$(tr '\n' ' ' <"$work/missing.txt")] unexpected: [$(tr '\n' ' ' <"$work/extra.txt")]; re-run failed jobs so the leg jobs upload the missing assets, and delete unexpected ones from the draft"
    fi

    jq -r --rawfile at "$work/assets.tsv" '
        ($at | split("\n") | map(select(length > 0) | split("\t") | {(.[0]): {digest: (.[2] // "")}}) | add // {}) as $a
        | .legs[].nodes[] | . as $n
        | ("binaries", "symbols") as $k
        | $n.names[$k] as $name
        | ($a[$name].digest // "") as $d
        | if $n.status == "carry" then
              (if $d != ("sha256:" + $n.source[$k].sha256)
               then "\($name) (listing digest \"\($d)\", plan sha256 \($n.source[$k].sha256))" else empty end)
          else
              (if ($d | test("^sha256:[0-9a-f]{64}$") | not)
               then "\($name) (no sha256 digest in the listing: \"\($d)\")" else empty end)
          end' "$plan" >"$work/bad.txt"
    if [ -s "$work/bad.txt" ]; then
        die "asset digest check failed for: $(tr '\n' ';' <"$work/bad.txt"); the asset differs from its source or was not uploaded completely: re-run all jobs so a fresh plan rebuilds the node"
    fi

    # One EXPLAIN per node: the pins are shared by all legs.
    jq -r '[.legs[] | . as $l | .nodes[] | {id, platform: $l.platform, variant: $l.variant}]
           | unique_by(.id) | .[] | [.id, .platform, .variant] | @tsv' "$plan" >"$work/nodes.tsv"
    local n=0 id plat var
    : >"$work/src_files"
    while IFS="$bp_tab" read -r id plat var; do
        n=$((n + 1))
        bl_ep_hash "$work/explain.out" "-DGRAPH=$graph" "-DPLATFORM=$plat" "-DVARIANT=$var" \
            "-DNODES=$id" -DPUBLIC=ON "-DEXPLAIN=$id"
        { grep '^pin=' "$work/explain.out" || true; } |
            jq -Rn --arg id "$id" '{($id): [inputs]}' >"$work/src_$n.json"
        echo "$work/src_$n.json" >>"$work/src_files"
    done <"$work/nodes.tsv"
    if [ -s "$work/src_files" ]; then
        # shellcheck disable=SC2046
        jq -s 'add // {}' $(cat "$work/src_files") >"$work/sources.json"
    else
        echo '{}' >"$work/sources.json"
    fi

    jq -n --slurpfile p "$plan" --slurpfile src "$work/sources.json" --rawfile at "$work/assets.tsv" '
        ($at | split("\n") | map(select(length > 0) | split("\t") | {(.[0]): {digest: (.[2] // ""), size: (.[3] | tonumber)}}) | add // {}) as $a
        | $p[0] as $P
        | {schema: 1, release: $P.tag, channel: $P.channel, branch: $P.branch, commit: $P.commit,
           license_dir: "share/licenses/<node>/",
           legs: [$P.legs[] | {platform, variant, sanitizer, toolchain_id, prefix}],
           assets: [$P.legs[] as $l | $l.nodes[] as $n | ("binaries", "symbols") as $k
                    | $a[$n.names[$k]] as $e
                    | {node: $n.id, platform: $l.platform, variant: $l.variant,
                       sanitizer: $l.sanitizer, toolchain_id: $l.toolchain_id, hash: $n.hash,
                       kind: $k, name: $n.names[$k],
                       sha256: (if $n.status == "carry" then $n.source[$k].sha256
                                else ($e.digest | sub("^sha256:"; "")) end),
                       size: $e.size, sources: $src[0][$n.id],
                       built_in: (if $n.status == "carry" then $n.source.built_in else $P.tag end)}]}' \
        >"$work/manifest.json"
    jq -e '.assets | length > 0' "$work/manifest.json" >/dev/null ||
        die "the manifest has no assets: the plan has no nodes"
    mkdir -p "$(dirname "$out")"
    cp "$work/manifest.json" "$out"
    log "manifest written to $out: $(jq '.assets | length' "$out") asset(s)"
}

# bp_ref_matches <ref> <channel> <pr_id|null>: the ref of the run must give the channel of the plan.
bp_ref_matches() {
    case "$2" in
    main) [ "$1" = "refs/heads/main" ] ;;
    pr) [ "$3" != "null" ] && [ "$1" = "refs/heads/pr/$3" ] ;;
    *) return 1 ;;
    esac
}

# bp_retention_run <repo> <current_tag> <releases.tsv>: deletes the older releases and drafts of the
# channel of the current tag.
bp_retention_run() {
    local repo="$1" cur="$2" tsv="$3" sel tag id draft pre
    # shellcheck disable=SC2046
    sel="$(bp_retention_select "$cur" $(cut -f1 "$tsv"))"
    if [ -z "$sel" ]; then
        log "retention: nothing older than $cur"
        return 0
    fi
    while IFS="$bp_tab" read -r tag id draft pre; do
        if printf '%s\n' "$sel" | grep -Fxq -- "$tag"; then
            log "retention: deleting $tag (release id $id, draft=$draft)"
            if [ "$draft" = "true" ]; then
                bl_release_delete "$repo" "$id" -
            else
                bl_release_delete "$repo" "$id" "$tag"
            fi
        fi
    done <"$tsv"
}

bp_publish() {
    local repo="" plan="" draft="" ref="" manifest=""
    while [ $# -gt 0 ]; do
        case "$1" in
        --repo) repo="${2:-}"; shift ;;
        --plan) plan="${2:-}"; shift ;;
        --draft-id) draft="${2:-}"; shift ;;
        --ref) ref="${2:-}"; shift ;;
        --manifest) manifest="${2:-}"; shift ;;
        *) die "publish: unknown option $1" ;;
        esac
        shift
    done
    bp_need repo "$repo"
    bp_need plan "$plan"
    bp_need draft-id "$draft"
    bp_need ref "$ref"
    bp_need manifest "$manifest"
    [ -f "$plan" ] || die "plan file $plan not found; download the plan artifact first"
    [ -f "$manifest" ] || die "manifest $manifest not found; run the manifest step first"
    [ "$(basename "$manifest")" = "manifest.json" ] || die "the manifest file must be named manifest.json"
    local channel tag pr_id commit work own_draft newer
    channel="$(jq -r '.channel' "$plan")"
    tag="$(jq -r '.tag' "$plan")"
    pr_id="$(jq -r '.pr_id' "$plan")"
    commit="$(jq -r '.commit' "$plan")"
    bp_ref_matches "$ref" "$channel" "$pr_id" ||
        die "ref $ref does not match the channel of the plan ($channel, pr id $pr_id); publish only from the ref the plan was made for"
    work="$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/builder-publish.XXXXXX")"
    # shellcheck disable=SC2064
    trap "rm -rf '$work'" EXIT

    bl_releases "$repo" >"$work/rel.tsv"
    own_draft="$(awk -F'\t' -v id="$draft" '$2 == id {print $3}' "$work/rel.tsv" | head -n 1)"
    [ -n "$own_draft" ] || die "release $draft of $repo not found; re-run all jobs: a fresh plan creates the draft"

    if [ "$own_draft" = "false" ]; then
        log "release $tag is already published; running retention only"
        bp_retention_run "$repo" "$tag" "$work/rel.tsv"
        return 0
    fi
    # shellcheck disable=SC2046
    newer="$(bp_superseded_by "$tag" $(awk -F'\t' '$3 == "false" {print $1}' "$work/rel.tsv"))"
    if [ -n "$newer" ]; then
        log "superseded by $newer: deleting the own draft $tag and publishing nothing"
        bl_release_delete "$repo" "$draft" -
        return 0
    fi

    bl_asset_put "$repo" "$draft" "$manifest"

    if [ "$channel" = "pr" ]; then
        local head rc=0
        bl_gh "repos/$repo/branches/pr/$pr_id" --jq '.commit.sha' >"$work/head.txt" 2>"$work/head.err" || rc=$?
        if [ "$rc" -ne 0 ]; then
            if grep -q 'HTTP 404' "$work/head.err"; then
                head=""
            else
                cat "$work/head.err" >&2
                die "cannot read branch pr/$pr_id of $repo (rc=$rc); re-run failed jobs"
            fi
        else
            head="$(cat "$work/head.txt")"
        fi
        if [ "$head" != "$commit" ]; then
            log "branch gone or moved: pr/$pr_id is at '${head:-none}', the plan is for $commit; deleting the own draft $tag"
            bl_release_delete "$repo" "$draft" -
            return 0
        fi
    fi

    if [ "$channel" = "main" ]; then
        bl_gh -X PATCH "repos/$repo/releases/$draft" -F draft=false -f make_latest=true >/dev/null
    else
        bl_gh -X PATCH "repos/$repo/releases/$draft" -F draft=false -F prerelease=true \
            -f make_latest=false >/dev/null
    fi
    log "published $tag"

    bl_releases "$repo" >"$work/rel.tsv"
    bp_retention_run "$repo" "$tag" "$work/rel.tsv"
}

# bp_blocking_runs <repo> <workflow_id> <own_run_id>: ids of the main runs of the workflow that may
# still copy from prereleases: not started yet, or without a finished carry job.
bp_blocking_runs() {
    local repo="$1" wid="$2" own="$3" rid st cs f
    f="$(mktemp)"
    # The caller runs this in $(...), where errexit is off: a failed listing must end the function
    # explicitly, or it reads as "no blocking runs" and cleanup deletes releases a main run may carry.
    bl_gh "repos/$repo/actions/workflows/$wid/runs?branch=main&per_page=100" --jq \
        ".workflow_runs[] | select((.event == \"push\" or .event == \"workflow_dispatch\") and .id != $own and .status != \"completed\") | [.id, .status] | @tsv" >"$f" || {
        rm -f "$f"
        die "cannot list the main runs of workflow $wid in $repo (needs actions: read); re-run cleanup"
    }
    while IFS="$bp_tab" read -r rid st; do
        case "$st" in
        queued | pending | requested | waiting) echo "$rid" ;;
        in_progress)
            cs="$(bl_gh "repos/$repo/actions/runs/$rid/jobs?per_page=100" \
                --jq '[.jobs[] | select(.name == "carry") | .status] | .[0] // "none"')"
            if [ "$cs" != "completed" ]; then
                echo "$rid"
            fi
            ;;
        esac
    done <"$f"
    rm -f "$f"
}

bp_cleanup() {
    local repo="" branch="" del_branch=0
    while [ $# -gt 0 ]; do
        case "$1" in
        --repo) repo="${2:-}"; shift ;;
        --branch) branch="${2:-}"; shift ;;
        --delete-branch) del_branch=1 ;;
        *) die "cleanup: unknown option $1" ;;
        esac
        shift
    done
    bp_need repo "$repo"
    local id own wid deadline now blockers work
    id="$(printf '%s' "$branch" | sed -n 's|^pr/\([a-z0-9-][a-z0-9-]*\)$|\1|p')"
    if [ -z "$id" ]; then
        log "not a pr/<id> branch: '$branch'; nothing to clean up"
        return 0
    fi
    own="${GITHUB_RUN_ID:-}"
    printf '%s' "$own" | grep -Eq '^[0-9]+$' || die "GITHUB_RUN_ID must be a number (got '$own'); run inside a workflow"

    wid="$(bl_gh "repos/$repo/actions/runs/$own" --jq '.workflow_id')"
    [ -n "$wid" ] || die "cannot read the workflow id of run $own; re-run cleanup"
    deadline=$(($(date +%s) + 3600))
    while :; do
        blockers="$(bp_blocking_runs "$repo" "$wid" "$own")"
        if [ -z "$blockers" ]; then
            break
        fi
        now="$(date +%s)"
        if [ $((now + 30)) -gt "$deadline" ]; then
            die "main run(s) $(echo "$blockers" | tr '\n' ' ')still queued or before the end of carry after 60 minutes; re-run cleanup"
        fi
        log "waiting for main run(s) $(echo "$blockers" | tr '\n' ' ')to pass carry"
        sleep 30
    done

    work="$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/builder-cleanup.XXXXXX")"
    # shellcheck disable=SC2064
    trap "rm -rf '$work'" EXIT
    bl_releases "$repo" >"$work/rel.tsv"
    local sel tag rid draft pre
    # shellcheck disable=SC2046
    sel="$(bp_cleanup_select "$id" "$own" $(cut -f1 "$work/rel.tsv"))"
    while IFS="$bp_tab" read -r tag rid draft pre; do
        if [ -n "$sel" ] && printf '%s\n' "$sel" | grep -Fxq -- "$tag"; then
            log "cleanup: deleting $tag (release id $rid, draft=$draft)"
            if [ "$draft" = "true" ]; then
                bl_release_delete "$repo" "$rid" -
            else
                bl_release_delete "$repo" "$rid" "$tag"
            fi
        fi
    done <"$work/rel.tsv"
    if [ "$del_branch" -eq 1 ]; then
        _bl_delete_endpoint "repos/$repo/git/refs/heads/pr/$id"
    fi
    log "cleanup of pr/$id done"
}

bp_main() {
    [ $# -ge 1 ] || bp_usage
    local cmd="$1"
    shift
    case "$cmd" in
    manifest) bp_manifest "$@" ;;
    publish) bp_publish "$@" ;;
    cleanup) bp_cleanup "$@" ;;
    *) bp_usage ;;
    esac
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
    bp_main "$@"
fi
