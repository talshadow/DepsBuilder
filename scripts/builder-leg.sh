#!/usr/bin/env bash
# Leg stage of the dependency builder: one platform/variant leg of plan.json. Subcommands:
#
#   builder-leg.sh precheck   --repo R --plan P --leg L --draft-id D
#       Output complete=true|false: whether the draft already holds both assets of every missing node.
#   builder-leg.sh configure  --plan P --leg L --repo R --draft-id D --build-dir B --prefix X --work W
#                             [--print-args]
#       Configures the superbuild on a clean prefix and restores the nodes that the draft already holds.
#       With --print-args it prints the configure arguments and exits without cmake and gh.
#   builder-leg.sh build      --plan P --leg L --pass pass-1|pass-2 --build-dir B --prefix X --work W
#                             --out O
#       Builds the declared nodes in units (adjacent nodes of one recipe), checks the file ownership
#       and writes two archives per missing node into O. Output deferred=true|false.
#   builder-leg.sh pkg        --out O [--sanitizer none|tsan|asan --prefix X]
#       Drops partial and unreadable archives and unpaired assets; output packaged=true|false.
#   builder-leg.sh upload     --repo R --draft-id D --out O
#       Uploads the archives (symbols first, then binaries) and removes each uploaded file.
#   builder-leg.sh check      --repo R --plan P --leg L --draft-id D
#       Fails unless the draft holds both assets of every missing node of the leg.
#
# Environment: BUILDER_JOB_START (epoch seconds, required by build), GITHUB_OUTPUT (optional).

set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=builder-lib.sh
source "$script_dir/builder-lib.sh"

g_tab="$(printf '\t')"
g_plan="" g_leg="" g_repo="" g_draft="" g_build="" g_prefix="" g_work="" g_out="" g_pass=""
g_sanitizer="" g_print=0

# bgl_norm <path>: on MSYS2 the form C:/... that cmake understands; unchanged elsewhere.
bgl_norm() {
    if [ "${OSTYPE:-}" = "msys" ] && [ -n "$1" ]; then
        cygpath -m "$1"
    else
        printf '%s' "$1"
    fi
}

bgl_parse() {
    while [ $# -gt 0 ]; do
        case "$1" in
        --plan) g_plan="${2:-}"; shift ;;
        --leg) g_leg="${2:-}"; shift ;;
        --repo) g_repo="${2:-}"; shift ;;
        --draft-id) g_draft="${2:-}"; shift ;;
        --build-dir) g_build="${2:-}"; shift ;;
        --prefix) g_prefix="${2:-}"; shift ;;
        --work) g_work="${2:-}"; shift ;;
        --out) g_out="${2:-}"; shift ;;
        --pass) g_pass="${2:-}"; shift ;;
        --sanitizer) g_sanitizer="${2:-}"; shift ;;
        --print-args) g_print=1 ;;
        *) die "unknown option $1 (see the header of $script_dir/builder-leg.sh)" ;;
        esac
        shift
    done
}

# bgl_need <option> <value>
bgl_need() {
    [ -n "$2" ] || die "option --$1 is required"
}

# bgl_leg_get <jq filter on the leg>: a field of the leg of --leg.
bgl_leg_get() {
    jq -r --arg l "$g_leg" ".legs[] | select(.leg_id == \$l) | $1" "$g_plan"
}

bgl_need_leg() {
    bgl_need plan "$g_plan"
    bgl_need leg "$g_leg"
    [ -f "$g_plan" ] || die "plan file $g_plan not found; download the plan artifact first"
    jq -e --arg l "$g_leg" '[.legs[] | select(.leg_id == $l)] | length == 1' "$g_plan" >/dev/null ||
        die "leg $g_leg is not in $g_plan"
}

# bgl_leg_sanitizer: none|tsan|asan of the leg.
bgl_leg_sanitizer() {
    local s
    s="$(bgl_leg_get '.sanitizer')"
    case "$s" in
    tsan | asan) printf '%s' "$s" ;;
    *) printf 'none' ;;
    esac
}

# bgl_missing <assets.tsv>: names of the missing assets of the leg.
bgl_missing() {
    bl_leg_missing_assets "$g_plan" "$g_leg" "$1"
}

bgl_precheck() {
    bgl_parse "$@"
    bgl_need repo "$g_repo"
    bgl_need draft-id "$g_draft"
    bgl_need_leg
    local assets missing
    assets="$(mktemp)"
    bl_draft_assets "$g_repo" "$g_draft" >"$assets" || {
        rm -f "$assets"
        die "cannot list the assets of draft $g_draft; re-run failed jobs"
    }
    missing="$(bgl_missing "$assets")"
    rm -f "$assets"
    if [ -z "$missing" ]; then
        log "leg $g_leg is complete: the draft holds every asset of its missing nodes"
        bl_out complete true
    else
        log "leg $g_leg is not complete: $(printf '%s\n' "$missing" | wc -l | tr -d ' ') asset(s) are not in the draft yet"
        bl_out complete false
    fi
}

bgl_check() {
    bgl_parse "$@"
    bgl_need repo "$g_repo"
    bgl_need draft-id "$g_draft"
    bgl_need_leg
    local assets missing
    assets="$(mktemp)"
    bl_draft_assets "$g_repo" "$g_draft" >"$assets" || {
        rm -f "$assets"
        die "cannot list the assets of draft $g_draft; re-run failed jobs"
    }
    missing="$(bgl_missing "$assets")"
    rm -f "$assets"
    if [ -n "$missing" ]; then
        die "leg $g_leg: the draft lacks: $(printf '%s' "$missing" | tr '\n' ' '); re-run failed jobs continues from the draft"
    fi
    log "leg $g_leg: the draft holds every asset of its missing nodes"
}

# bgl_unpack <asset-id> <asset-name> <node> <prefix> <work>: restores one node into the prefix and
# records its files in owners.tsv.
bgl_unpack() {
    local aid="$1" name="$2" node="$3" prefix="$4" work="$5" arc listing entry
    arc="$work/dl/$name"
    mkdir -p "$work/dl"
    bl_asset_get "$g_repo" "$aid" "$arc"
    listing="$work/dl/listing.txt"
    cmake -E tar tf "$arc" >"$listing" || die "cannot read archive $name; re-run all jobs: a fresh plan rebuilds the node"
    while IFS= read -r entry; do
        case "$entry" in
        /* | *:* | *\\* | ../* | */../* | */.. | ..)
            die "archive $name has an unsafe entry '$entry'; re-run all jobs: a fresh plan rebuilds the node"
            ;;
        esac
    done <"$listing"
    grep -v '/$' "$listing" | sed 's|^\./||' | awk -v n="$node" '{print $0 "\t" n}' >>"$work/owners.tsv" || true
    (cd "$prefix" && cmake -E tar xf "$arc") || die "cannot extract archive $name into $prefix"
    rm -f "$arc"
}

bgl_configure() {
    bgl_parse "$@"
    bgl_need_leg
    bgl_need repo "$g_repo"
    bgl_need draft-id "$g_draft"
    bgl_need build-dir "$g_build"
    bgl_need prefix "$g_prefix"
    bgl_need work "$g_work"
    local san root plan build prefix work canon btype lto tcfile var mode priv
    san="$(bgl_leg_sanitizer)"
    bl_leg_env "$san"
    root="$(bgl_norm "$(bl_root)")"
    plan="$(bgl_norm "$g_plan")"
    build="$(bgl_norm "$g_build")"
    prefix="$(bgl_norm "$g_prefix")"
    work="$(bgl_norm "$g_work")"
    canon="$(bgl_norm "$(bgl_leg_get '.prefix')")"
    if [ "$prefix" != "$canon" ]; then
        die "prefix $prefix is not the canonical one of leg $g_leg; pass the canonical prefix from plan.json: --prefix $canon"
    fi
    if [ -d "$prefix" ] && [ -n "$(ls -A "$prefix")" ]; then
        die "prefix $prefix is not empty; use a clean prefix: remove $prefix or pick another --prefix"
    fi
    btype="$(bgl_leg_get '.build_type')"
    lto="$(bgl_leg_get 'if .ep_lto then "ON" else "OFF" end')"
    # LTO is on by default; a sanitizer leg is built without it.
    if [ "$san" != "none" ]; then
        lto=OFF
    fi
    tcfile="$(bgl_leg_get '.toolchain_file // empty')"
    local args=(-G Ninja "-DEP_PLATFORM=$(bgl_leg_get '.platform')" -DEP_VERIFY_SOURCES=ON
        "-DEXTERNAL_INSTALL_PREFIX=$prefix" "-DEP_SOURCES_DIR=$build/src"
        "-DCMAKE_BUILD_TYPE=$btype" "-DEP_BUILD_TYPE=$btype" "-DEP_LTO=$lto")
    if [ -n "$tcfile" ]; then
        args+=("-DCMAKE_TOOLCHAIN_FILE=$root/$tcfile")
    fi
    while IFS="$g_tab" read -r var mode priv; do
        if [ "$priv" = "true" ]; then
            if [ "$mode" = "OFF" ]; then
                args+=("-D$var=OFF")
            fi
        else
            args+=("-D$var=$mode")
        fi
    done < <(bgl_leg_get '.sources[] | [.var, .mode, (.private | tostring)] | @tsv')
    case "$san" in
    asan) args+=(-DEP_ASAN=ON) ;;
    tsan) args+=(-DEP_TSAN=ON) ;;
    esac
    if [ "$(uname -s)" = "Darwin" ]; then
        args+=("-DCMAKE_OSX_SYSROOT=$(xcrun --show-sdk-path)")
    fi
    if [ "$g_print" -eq 1 ]; then
        printf '%s\n' ${args[@]+"${args[@]}"}
        return 0
    fi
    mkdir -p "$work" "$prefix"
    : >"$work/owners.tsv"
    cmake -S "$root" -B "$build" ${args[@]+"${args[@]}"} >&2 || die "the first configure of leg $g_leg failed; see the message above"

    local assets nodes node bname sname bid sid
    assets="$work/assets.tsv"
    nodes="$work/leg-nodes.tsv"
    bl_draft_assets "$g_repo" "$g_draft" >"$assets" || die "cannot list the assets of draft $g_draft; re-run failed jobs"
    bgl_leg_get '.nodes[] | [.id, .names.binaries, .names.symbols] | @tsv' >"$nodes"
    local restored=0
    while IFS="$g_tab" read -r node bname sname; do
        bid="$(awk -F'\t' -v n="$bname" '$1 == n {print $2}' "$assets" | head -n 1)"
        sid="$(awk -F'\t' -v n="$sname" '$1 == n {print $2}' "$assets" | head -n 1)"
        if [ -n "$bid" ] && [ -n "$sid" ]; then
            bgl_unpack "$bid" "$bname" "$node" "$prefix" "$work"
            restored=$((restored + 1))
        fi
    done <"$nodes"
    log "restored $restored node(s) of leg $g_leg from draft $g_draft"
    cmake -S "$root" -B "$build" ${args[@]+"${args[@]}"} >&2 || die "the configure of leg $g_leg after the restore failed; see the message above"
}

# bgl_split_units <plan-nodes.tsv> <ep-targets.tsv> <dir>: unit.<n>.tsv files (id, source dir, status,
# recipe) of adjacent nodes with one recipe; prints the number of units.
bgl_split_units() {
    local nodes="$1" targets="$2" dir="$3" id src row recipe status prev="" n=0
    rm -rf "$dir"
    mkdir -p "$dir"
    : >"$dir/seen.txt"
    while IFS="$g_tab" read -r id src; do
        # ep-targets.tsv is written by CMake with CRLF on Windows: drop the CR that ends the last
        # column, or the source directory carries it into the middle of the unit lines.
        src="${src%$'\r'}"
        row="$(awk -F'\t' -v n="$id" '$1 == n {print $2 "\t" $3}' "$nodes")"
        [ -n "$row" ] || die "declared node $id is not in the plan of leg $g_leg; the graph and the plan differ: re-run the plan"
        recipe="${row%%"$g_tab"*}"
        status="${row#*"$g_tab"}"
        if [ "$recipe" != "$prev" ]; then
            if grep -Fxq -- "$recipe" "$dir/seen.txt"; then
                die "recipe $recipe is not contiguous in ep-targets.tsv (node $id); fix the declaration order"
            fi
            echo "$recipe" >>"$dir/seen.txt"
            n=$((n + 1))
            prev="$recipe"
        fi
        printf '%s\t%s\t%s\t%s\n' "$id" "$src" "$status" "$recipe" >>"$dir/unit.$n.tsv"
    done <"$targets"
    echo "$n"
}

bgl_build() {
    bgl_parse "$@"
    bgl_need_leg
    bgl_need pass "$g_pass"
    bgl_need build-dir "$g_build"
    bgl_need prefix "$g_prefix"
    bgl_need work "$g_work"
    bgl_need out "$g_out"
    case "$g_pass" in
    pass-1 | pass-2) ;;
    *) die "--pass must be pass-1 or pass-2" ;;
    esac
    case "${BUILDER_JOB_START:-}" in
    '' | *[!0-9]*) die "BUILDER_JOB_START is not set; export BUILDER_JOB_START as epoch seconds before build" ;;
    esac
    local san plan build prefix work out t
    san="$(bgl_leg_sanitizer)"
    bl_leg_env "$san"
    plan="$(bgl_norm "$g_plan")"
    build="$(bgl_norm "$g_build")"
    prefix="$(bgl_norm "$g_prefix")"
    work="$(bgl_norm "$g_work")"
    out="$(bgl_norm "$g_out")"
    if command -v timeout >/dev/null 2>&1; then
        t=timeout
    elif command -v gtimeout >/dev/null 2>&1; then
        t=gtimeout
    else
        die "neither timeout nor gtimeout is installed; install coreutils (brew install coreutils on macOS)"
    fi
    [ -f "$build/ep-targets.tsv" ] || die "$build/ep-targets.tsv not found; run configure first"
    mkdir -p "$work" "$out"
    [ -f "$work/owners.tsv" ] || : >"$work/owners.tsv"
    jq -r --arg l "$g_leg" '.legs[] | select(.leg_id == $l) | .nodes[] | [.id, .recipe, .status] | @tsv' \
        "$plan" >"$work/plan-nodes.tsv"

    local unit_recipe units u started=0 deferred=false elapsed est first id src status recipe
    units="$(bgl_split_units "$work/plan-nodes.tsv" "$build/ep-targets.tsv" "$work/units")"
    log "leg $g_leg $g_pass: $units unit(s) declared"
    u=1
    while [ "$u" -le "$units" ]; do
        unit_recipe="$(head -n 1 "$work/units/unit.$u.tsv" | cut -f4)"
        recipe="$unit_recipe"
        elapsed=$((($(date +%s) - BUILDER_JOB_START) / 60))
        est="$(bl_unit_estimate "$recipe")"
        if [ "$elapsed" -ge 120 ]; then
            log "unit $recipe is deferred: $elapsed min since the job start, the limit for starting a unit is 120"
            deferred=true
            break
        fi
        if [ "$g_pass" = "pass-1" ] && [ "$started" -gt 0 ] && [ $((elapsed + est)) -gt 320 ]; then
            log "unit $recipe is deferred to pass-2: $elapsed min elapsed + $est min estimate is over 320"
            deferred=true
            break
        fi
        started=$((started + 1))
        local unit_start unit_end
        unit_start="$(date +%s)"
        first=1
        local before="$work/snap.before.tsv" after="$work/snap.after.tsv"
        while IFS="$g_tab" read -r id src status recipe; do
            if [ "$first" -eq 1 ]; then
                bash "$script_dir/builder-package.sh" snapshot --prefix "$prefix" --out "$before" </dev/null
                first=0
            fi
            df -h "$prefix" "$work" >&2 || true
            bgl_build_target "$t" "$build" "$id" "$recipe" </dev/null
            bash "$script_dir/builder-package.sh" snapshot --prefix "$prefix" --out "$after" </dev/null
            bash "$script_dir/builder-package.sh" own --before "$before" --after "$after" \
                --node "$id" --owners "$work/owners.tsv" </dev/null
            df -h "$prefix" "$work" >&2 || true
            mv "$after" "$before"
        done <"$work/units/unit.$u.tsv"
        if [ "$san" != "none" ] && cut -f1 "$work/units/unit.$u.tsv" | grep -Fxq openssl; then
            bash "$script_dir/check-sanitizer-prefix.sh" "$san" "$prefix" >&2 ||
                die "sanitizer check failed for prefix $prefix after the openssl unit; the unit was built without the sanitizer"
        fi
        while IFS="$g_tab" read -r id src status recipe; do
            if [ "$status" = "missing" ]; then
                bash "$script_dir/builder-package.sh" node --plan "$plan" --leg "$g_leg" --node "$id" \
                    --source-dir "$src" --prefix "$prefix" --work "$work" --out "$out" </dev/null
                rm -rf "$build/${id}_ep-prefix/src/${id}_ep-build"
            else
                log "node $id is declared but not missing; it is not packaged"
            fi
        done <"$work/units/unit.$u.tsv"
        unit_end="$(date +%s)"
        log "unit $unit_recipe took $(((unit_end - unit_start) / 60)) min (estimate $est min)"
        u=$((u + 1))
    done
    rm -f "$work/snap.before.tsv" "$work/snap.after.tsv"
    bl_out deferred "$deferred"
}

# bgl_progress <log> <id>: every 30 s prints the newest progress line of the EP build log (the
# ninja "[n/N]" counter, else the last line). The EP build steps write only to their own log, so
# without this the job log stays silent until the step ends.
bgl_progress() {
    local f="$1" id="$2" last="" cur
    while sleep 30; do
        [ -f "$f" ] || continue
        cur="$(tail -c 30000 "$f" 2>/dev/null | grep -E '^\[[0-9]+/[0-9]+\]' | tail -n 1 || true)"
        if [ -z "$cur" ]; then
            cur="$(tail -c 2000 "$f" 2>/dev/null | grep -v '^[[:space:]]*$' | tail -n 1 || true)"
        fi
        if [ -n "$cur" ] && [ "$cur" != "$last" ]; then
            echo "progress ${id}_ep: ${cur:0:160}" >&2
            last="$cur"
        fi
    done
}

# bgl_build_target <timeout-tool> <build-dir> <id> <recipe>
bgl_build_target() {
    local t="$1" build="$2" id="$3" recipe="$4" remain rc=0 ppid
    remain=$((BUILDER_JOB_START + 320 * 60 - $(date +%s)))
    if [ "$remain" -lt 1 ]; then
        die "job deadline reached in unit $recipe; re-run failed jobs continues from the draft"
    fi
    bgl_progress "$build/${id}_ep-prefix/src/${id}_ep-stamp/${id}_ep-build-out.log" "$id" &
    ppid=$!
    "$t" --kill-after=60 "$remain" cmake --build "$build" --target "${id}_ep" >&2 || rc=$?
    kill "$ppid" 2>/dev/null || true
    wait "$ppid" 2>/dev/null || true
    case "$rc" in
    0) ;;
    124 | 137) die "job deadline reached in unit $recipe; re-run failed jobs continues from the draft" ;;
    *)
        # The EP build commands write to their own logs; the failing command is only named above.
        local lf
        for lf in "$build/${id}_ep-prefix/src/${id}_ep-stamp/"*"-build-"*.log \
            "$build/${id}_ep-prefix/src/${id}_ep-stamp/"*"-build-"*.err; do
            if [ -f "$lf" ]; then
                echo "---- tail of $lf" >&2
                tail -n 80 "$lf" >&2 || true
            fi
        done
        die "build of ${id}_ep failed (rc=$rc) in unit $recipe; see the message above"
        ;;
    esac
}

bgl_pkg() {
    bgl_parse "$@"
    bgl_need out "$g_out"
    local san="${g_sanitizer:-none}" out prefix="" f b s pairs=0
    case "$san" in
    none | tsan | asan) ;;
    *) die "--sanitizer must be none, tsan or asan" ;;
    esac
    if [ "$san" != "none" ]; then
        [ -n "$g_prefix" ] || die "--prefix is required with --sanitizer $san"
        prefix="$(bgl_norm "$g_prefix")"
    fi
    out="$(bgl_norm "$g_out")"
    mkdir -p "$out" || die "output directory $out is not available"
    shopt -s nullglob
    for f in "$out"/*.part; do
        rm -f "$f"
    done
    for f in "$out"/*.tar.zst; do
        if ! cmake -E tar tf "$f" >/dev/null 2>&1; then
            warn "archive $(basename "$f") is not readable; removed"
            rm -f "$f"
        fi
    done
    for f in "$out"/*.tar.zst; do
        case "$f" in
        *.symbols.tar.zst)
            b="${f%.symbols.tar.zst}.tar.zst"
            if [ ! -f "$b" ]; then
                warn "symbols archive $(basename "$f") has no binaries archive; removed"
                rm -f "$f"
            fi
            ;;
        *)
            s="${f%.tar.zst}.symbols.tar.zst"
            if [ ! -f "$s" ]; then
                warn "binaries archive $(basename "$f") has no symbols archive; removed"
                rm -f "$f"
            fi
            ;;
        esac
    done
    for f in "$out"/*.tar.zst; do
        case "$f" in
        *.symbols.tar.zst) ;;
        *) pairs=$((pairs + 1)) ;;
        esac
    done
    if [ "$pairs" -gt 0 ] && [ "$san" != "none" ]; then
        if ! bash "$script_dir/check-sanitizer-prefix.sh" "$san" "$prefix" >&2; then
            for f in "$out"/*.tar.zst; do
                rm -f "$f"
            done
            shopt -u nullglob
            bl_out packaged false
            die "sanitizer check failed for prefix $prefix; uninstrumented archives were not uploaded"
        fi
    fi
    shopt -u nullglob
    if [ "$pairs" -gt 0 ]; then
        log "$pairs complete archive pair(s) in $out"
        bl_out packaged true
    else
        log "no complete archive pair in $out"
        bl_out packaged false
    fi
}

bgl_upload() {
    bgl_parse "$@"
    bgl_need repo "$g_repo"
    bgl_need draft-id "$g_draft"
    bgl_need out "$g_out"
    local out f b n=0
    out="$(bgl_norm "$g_out")"
    shopt -s nullglob
    for f in "$out"/*.symbols.tar.zst; do
        b="${f%.symbols.tar.zst}.tar.zst"
        bl_asset_put "$g_repo" "$g_draft" "$f"
        rm -f "$f"
        n=$((n + 1))
        if [ -f "$b" ]; then
            bl_asset_put "$g_repo" "$g_draft" "$b"
            rm -f "$b"
            n=$((n + 1))
        fi
    done
    for f in "$out"/*.tar.zst; do
        warn "binaries archive $(basename "$f") has no symbols archive; not uploaded"
    done
    shopt -u nullglob
    if [ "$n" -eq 0 ]; then
        log "nothing to upload"
    else
        log "uploaded $n asset(s) to draft $g_draft"
    fi
}

bgl_main() {
    [ $# -ge 1 ] || die "usage: builder-leg.sh precheck|configure|build|pkg|upload|check ... (see the header of $script_dir/builder-leg.sh)"
    local cmd="$1"
    shift
    case "$cmd" in
    precheck) bgl_precheck "$@" ;;
    configure) bgl_configure "$@" ;;
    build) bgl_build "$@" ;;
    pkg) bgl_pkg "$@" ;;
    upload) bgl_upload "$@" ;;
    check) bgl_check "$@" ;;
    *) die "unknown subcommand $cmd; use precheck, configure, build, pkg, upload or check" ;;
    esac
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
    bgl_main "$@"
fi
