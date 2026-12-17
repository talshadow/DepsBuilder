#!/usr/bin/env bash
# Packaging of one dependency node for the dependency builder. Subcommands:
#
#   builder-package.sh snapshot --prefix X --out <file>
#       Writes the list of the prefix files (path, size, mtime) with scripts/prefix-files.cmake.
#   builder-package.sh own --before <file> --after <file> --node <id> --owners <owners.tsv>
#       Appends the paths that are new in <after> to <owners.tsv> as "<rel>\t<node>". A path that
#       changed between the snapshots and belongs to another node (or to nobody) fails the run.
#   builder-package.sh node --plan P --leg L --node <id> --source-dir <dir> --prefix X --work W --out O
#       Separates the debug symbols of the files the node owns, copies its licences into the
#       prefix and writes the binaries and symbols archives of the node into O.
#
# Bash 3.2 compatible (see builder-lib.sh). The file can be sourced: the functions bpkg_snapshot,
# bpkg_own, bpkg_node, bpkg_licenses and bpkg_archive are then callable directly.

set -euo pipefail

bpkg_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=builder-lib.sh
source "$bpkg_dir/builder-lib.sh"

bpkg_tab="$(printf '\t')"

# bpkg_snapshot <prefix> <out>
bpkg_snapshot() {
    [ -d "$1" ] || die "snapshot: prefix $1 is not a directory"
    cmake "-DPREFIX=$1" "-DOUT=$2" -P "$bpkg_dir/prefix-files.cmake" >&2 ||
        die "snapshot of prefix $1 failed; see the message above"
}

# bpkg_own <before> <after> <node> <owners>
bpkg_own() {
    local before="$1" after="$2" node="$3" owners="$4" newf conflicts
    [ -f "$before" ] || die "own: snapshot $before not found"
    [ -f "$after" ] || die "own: snapshot $after not found"
    [ -f "$owners" ] || : >"$owners"
    newf="$(mktemp)"
    conflicts="$(awk -F'\t' -v node="$node" -v newf="$newf" '
        FILENAME == ARGV[1] { own[$1] = $2; next }
        FILENAME == ARGV[2] { old[$1] = $2 "\t" $3; next }
        {
            if (!($1 in old)) {
                print $1 "\t" node >> newf
            } else if (old[$1] != $2 "\t" $3) {
                o = ($1 in own) ? own[$1] : "(nobody)"
                if (o != node) print $1 "\t" o
            }
        }' "$owners" "$before" "$after")"
    if [ -n "$conflicts" ]; then
        local first path owner
        first="$(printf '%s\n' "$conflicts" | head -n 1)"
        path="${first%%"$bpkg_tab"*}"
        owner="${first#*"$bpkg_tab"}"
        rm -f "$newf"
        die "node $node changed $path owned by $owner; fix the recipe so that only one node installs $path"
    fi
    if [ -f "$newf" ]; then
        cat "$newf" >>"$owners"
    fi
    rm -f "$newf"
}

# bpkg_licenses <node> <source-dir> <prefix>: copies the licence files of the node into
# <prefix>/share/licenses/<node>/.
bpkg_licenses() {
    local node="$1" src="$2" prefix="$3" dest f found=0
    dest="$prefix/share/licenses/$node"
    mkdir -p "$dest"
    if [ -d "$src" ]; then
        shopt -s nullglob
        for f in "$src"/LICEN[CS]E* "$src"/COPYING* "$src"/NOTICE* "$src"/COPYRIGHT*; do
            cp -R "$f" "$dest/"
            found=1
        done
        shopt -u nullglob
    fi
    if [ "$found" -eq 0 ] && [ -d "$(bl_root)/licenses/$node" ]; then
        cp -R "$(bl_root)/licenses/$node/." "$dest/"
        found=1
    fi
    if [ "$found" -eq 0 ]; then
        rmdir "$dest" 2>/dev/null || true
        if [ -d "$src" ]; then
            log "bpkg: top of $src:"
            # A listing cut by head must not fail the pipeline (SIGPIPE under pipefail) or print the
            # "not a directory" branch for a directory with more than 30 entries.
            { ls -A "$src" | head -n 30 >&2; } || true
        else
            log "bpkg: $src is not a directory"
        fi
        die "no licence files for node $node in $src; add deps-build/licenses/$node/ with the licence text"
    fi
}

# bpkg_archive <cwd> <list> <out>: zstd tar of the paths of <list> relative to <cwd>. An empty list
# gives an archive without files.
bpkg_archive() {
    local cwd="$1" list="$2" out="$3" rc=0
    if [ -s "$list" ]; then
        (cd "$cwd" && cmake -E tar cf "$out" --zstd "--files-from=$list") || rc=$?
    else
        (cd "$cwd" && cmake -E tar cf "$out" --zstd "--files-from=$list") 2>/dev/null || rc=$?
        if [ "$rc" -ne 0 ]; then
            rc=0
            (cd "$cwd" && cmake -E tar cf "$out" --zstd .) || rc=$?
        fi
    fi
    [ "$rc" -eq 0 ] || die "cannot write archive $out (rc=$rc) from $cwd"
}

# bpkg_extract_symbols <node> <prefix> <work> <owned.txt>: moves the debug information of the owned
# files into <work>/sym/<node>.
bpkg_extract_symbols() {
    local node="$1" prefix="$2" work="$3" owned="$4" sym rel kind darwin=0 f
    sym="$work/sym/$node"
    if [ "$(uname -s)" = "Darwin" ]; then
        darwin=1
    fi
    : >"$work/regular.$node.txt"
    while IFS= read -r rel; do
        if [ -f "$prefix/$rel" ] && [ ! -L "$prefix/$rel" ]; then
            printf '%s\n' "$prefix/$rel" >>"$work/regular.$node.txt"
        fi
    done <"$owned"
    if [ ! -s "$work/regular.$node.txt" ]; then
        return 0
    fi
    # One file call per file: a batch run (-f) can print a different number of lines than it has
    # names, and a shifted pairing sent a header to dsymutil.
    while IFS= read -r f; do
        kind="$(file -b "$f")"
        rel="${f#"$prefix"/}"
        case "$kind" in
        *"ar archive"*)
            mkdir -p "$sym/$(dirname "$rel")"
            cp -p "$f" "$sym/$rel"
            if [ "$darwin" -eq 1 ]; then strip -S "$f"; else strip --strip-debug "$f"; fi
            ;;
        Mach-O*)
            case "$kind" in
            *"dynamically linked shared library"* | *executable* | *bundle*)
                mkdir -p "$sym/$(dirname "$rel")"
                dsymutil -o "$sym/$rel.dSYM" "$f"
                strip -S "$f"
                codesign -f -s - "$f"
                ;;
            esac
            ;;
        ELF*"shared object"* | ELF*executable* | PE32*DLL* | PE32*executable*)
            mkdir -p "$sym/$(dirname "$rel")"
            objcopy --only-keep-debug "$f" "$sym/$rel.debug"
            objcopy --strip-debug "--add-gnu-debuglink=$sym/$rel.debug" "$f"
            ;;
        esac
    done <"$work/regular.$node.txt"
    rm -f "$work/regular.$node.txt"
}

# bpkg_part_size_check <file>
bpkg_part_size_check() {
    local size
    size="$(wc -c <"$1" | tr -d ' ')"
    if [ "$size" -ge 2147483648 ]; then
        die "archive $(basename "$1") is $size bytes, over the 2 GiB asset limit; split the node or reduce its debug info"
    fi
}

# bpkg_node <plan> <leg> <node> <source-dir> <prefix> <work> <out>
bpkg_node() {
    local plan="$1" leg="$2" node="$3" src="$4" prefix="$5" work="$6" out="$7"
    local names bin_name sym_name owned list sym
    names="$(jq -r --arg l "$leg" --arg n "$node" \
        '.legs[] | select(.leg_id == $l) | .nodes[] | select(.id == $n) | [.names.binaries, .names.symbols] | @tsv' \
        "$plan")"
    [ -n "$names" ] || die "node $node is not in leg $leg of $plan"
    bin_name="${names%%"$bpkg_tab"*}"
    sym_name="${names#*"$bpkg_tab"}"
    [ -f "$work/owners.tsv" ] || die "no $work/owners.tsv: the node $node was not built in this run"
    mkdir -p "$out" "$work/sym"
    owned="$work/owned.$node.txt"
    list="$work/list.$node.txt"
    awk -F'\t' -v n="$node" '$2 == n {print $1}' "$work/owners.tsv" >"$owned"
    [ -f "$prefix/.ep-ready/$node.stamp" ] || die "node $node has no .ep-ready/$node.stamp in $prefix; the recipe did not finish"

    bpkg_licenses "$node" "$src" "$prefix"
    sym="$work/sym/$node"
    rm -rf "$sym"
    mkdir -p "$sym"
    bpkg_extract_symbols "$node" "$prefix" "$work" "$owned"

    {
        cat "$owned"
        echo ".ep-ready/$node.stamp"
        echo "share/licenses/$node"
    } | LC_ALL=C sort -u >"$list"
    bpkg_archive "$prefix" "$list" "$out/$bin_name.part"
    bpkg_part_size_check "$out/$bin_name.part"

    : >"$work/symlist.$node.txt"
    (cd "$sym" && find . -mindepth 1 \( -type f -o -type l \) | sed 's|^\./||' | LC_ALL=C sort) \
        >"$work/symlist.$node.txt"
    bpkg_archive "$sym" "$work/symlist.$node.txt" "$out/$sym_name.part"
    bpkg_part_size_check "$out/$sym_name.part"

    mv "$out/$sym_name.part" "$out/$sym_name"
    mv "$out/$bin_name.part" "$out/$bin_name"
    rm -rf "$sym"
    rm -f "$owned" "$list" "$work/symlist.$node.txt"
    log "packaged node $node: $bin_name, $sym_name"
}

bpkg_need() {
    [ -n "$2" ] || die "option --$1 is required"
}

bpkg_main() {
    [ $# -ge 1 ] || die "usage: builder-package.sh snapshot|own|node ... (see the header of $bpkg_dir/builder-package.sh)"
    local cmd="$1" prefix="" out="" before="" after="" node="" owners="" plan="" leg="" src="" work=""
    shift
    while [ $# -gt 0 ]; do
        case "$1" in
        --prefix) prefix="${2:-}"; shift ;;
        --out) out="${2:-}"; shift ;;
        --before) before="${2:-}"; shift ;;
        --after) after="${2:-}"; shift ;;
        --node) node="${2:-}"; shift ;;
        --owners) owners="${2:-}"; shift ;;
        --plan) plan="${2:-}"; shift ;;
        --leg) leg="${2:-}"; shift ;;
        --source-dir) src="${2:-}"; shift ;;
        --work) work="${2:-}"; shift ;;
        *) die "$cmd: unknown option $1" ;;
        esac
        shift
    done
    case "$cmd" in
    snapshot)
        bpkg_need prefix "$prefix"
        bpkg_need out "$out"
        bpkg_snapshot "$prefix" "$out"
        ;;
    own)
        bpkg_need before "$before"
        bpkg_need after "$after"
        bpkg_need node "$node"
        bpkg_need owners "$owners"
        bpkg_own "$before" "$after" "$node" "$owners"
        ;;
    node)
        bpkg_need plan "$plan"
        bpkg_need leg "$leg"
        bpkg_need node "$node"
        bpkg_need source-dir "$src"
        bpkg_need prefix "$prefix"
        bpkg_need work "$work"
        bpkg_need out "$out"
        bpkg_node "$plan" "$leg" "$node" "$src" "$prefix" "$work" "$out"
        ;;
    *) die "unknown subcommand $cmd; use snapshot, own or node" ;;
    esac
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
    bpkg_main "$@"
fi
