#!/usr/bin/env bash
# Verifies that every library under a dependency prefix was built with the requested
# sanitizer (it references the sanitizer's instrumentation symbols). Files without
# executable code (for example ICU data libraries) are skipped.
#
# Usage:
#   check-sanitizer-prefix.sh [--format elf|macho|pe] [--allow-uninstrumented <glob>]...
#                             <tsan|asan> <prefix>
#
# Options may appear before or after <sanitizer>. --format defaults from `uname -s`.
# tsan is supported for the elf format only.
#
# Per format:
#   elf    *.so, *.so.*, *.a   nm (-D for shared objects)
#   macho  *.dylib, *.a        nm (no -D)
#   pe     *.dll               llvm-objdump -p (import table), llvm-objdump -h (sections)
#   pe     *.lib, *.a          llvm-nm; import libraries are skipped
#
# Output: [OK] / [SKIP] ... / [FAIL] <file> per file, then a [SUMMARY] line.
# Exit 1: any [FAIL], a missing tool, zero checked files or a missing prefix.
set -uo pipefail

usage() {
    echo "[FAIL] Usage: $0 [--format elf|macho|pe] [--allow-uninstrumented <glob>]... <tsan|asan> <prefix>" >&2
}

format=""
sanitizer=""
prefix=""
allow=()
positional=()

while [ "$#" -gt 0 ]; do
    case "$1" in
        --format)
            if [ "$#" -lt 2 ]; then usage; exit 1; fi
            format="$2"
            shift 2
            ;;
        --allow-uninstrumented)
            if [ "$#" -lt 2 ]; then usage; exit 1; fi
            allow+=("$2")
            shift 2
            ;;
        -*)
            echo "[FAIL] Unknown option: $1" >&2
            usage
            exit 1
            ;;
        *)
            positional+=("$1")
            shift
            ;;
    esac
done

if [ "${#positional[@]}" -ne 2 ]; then
    usage
    exit 1
fi
sanitizer="${positional[0]}"
prefix="${positional[1]}"

case "$sanitizer" in
    tsan | asan) ;;
    *)
        echo "[FAIL] Unknown sanitizer: $sanitizer (expected tsan or asan)" >&2
        exit 1
        ;;
esac

if [ -z "$format" ]; then
    case "$(uname -s)" in
        Linux) format="elf" ;;
        Darwin) format="macho" ;;
        MINGW* | MSYS* | CYGWIN*) format="pe" ;;
        *)
            echo "[FAIL] Cannot derive --format from uname; pass --format elf|macho|pe" >&2
            exit 1
            ;;
    esac
fi
case "$format" in
    elf | macho | pe) ;;
    *)
        echo "[FAIL] Unknown format: $format (expected elf, macho or pe)" >&2
        exit 1
        ;;
esac

if [ "$sanitizer" = "tsan" ] && [ "$format" != "elf" ]; then
    echo "[FAIL] tsan is supported only with --format elf" >&2
    exit 1
fi

if [ "$sanitizer" = "tsan" ]; then
    symbol="__tsan_"
elif [ "$format" = "pe" ]; then
    # clang-cl links a runtime thunk into every DLL, so only a report call proves instrumentation.
    symbol="__asan_report_"
else
    # An almost empty instrumented library (gtest_main) still references __asan_init.
    symbol="__asan_"
fi

if [ "$format" = "pe" ]; then
    tools=(llvm-nm llvm-objdump)
else
    tools=(nm)
fi
for tool in "${tools[@]}"; do
    if ! command -v "$tool" >/dev/null 2>&1; then
        echo "[FAIL] $tool not found" >&2
        exit 1
    fi
done

ok=0
skip=0
fail=0

# Matches a file against the --allow-uninstrumented globs (full path or base name).
is_allowed() {
    local file="$1" base glob
    base="$(basename "$file")"
    for glob in "${allow[@]+"${allow[@]}"}"; do
        # shellcheck disable=SC2254
        case "$file" in $glob) return 0 ;; esac
        # shellcheck disable=SC2254
        case "$base" in $glob) return 0 ;; esac
    done
    return 1
}

report_ok() { echo "[OK] $1"; ok=$((ok + 1)); }
report_skip() { echo "[SKIP] $2 $1"; skip=$((skip + 1)); }
report_fail() { echo "[FAIL] $1"; fail=$((fail + 1)); }
report_tool_fail() { echo "[FAIL] $1 failed on $2"; fail=$((fail + 1)); }

# Tool output is captured into a variable and searched with a here-string: a pipe into
# `grep -q` or `head` would give the tool SIGPIPE (rc 141) on large output under pipefail.

# nm-based check (elf, macho, and static libraries on pe). $1 = file, $2 = tool, rest = args.
check_with_nm() {
    local file="$1" tool="$2" defined symbols
    shift 2
    if ! defined="$("$tool" "$@" --defined-only "$file")"; then
        report_tool_fail "$tool" "$file"
        return
    fi
    # W/i: weak and ifunc functions; a library with only those still contains code.
    if ! grep -q ' [TtWi] ' <<<"$defined"; then
        report_skip "$file" "data-only"
        return
    fi
    if ! symbols="$("$tool" "$@" "$file")"; then
        report_tool_fail "$tool" "$file"
        return
    fi
    if grep -q "$symbol" <<<"$symbols"; then
        report_ok "$file"
    else
        report_fail "$file"
    fi
}

check_pe_dll() {
    local file="$1" sections imports
    if ! sections="$(llvm-objdump -h "$file")"; then
        report_tool_fail llvm-objdump "$file"
        return
    fi
    if ! grep -q ' TEXT' <<<"$sections"; then
        report_skip "$file" "data-only"
        return
    fi
    if ! imports="$(llvm-objdump -p "$file")"; then
        report_tool_fail llvm-objdump "$file"
        return
    fi
    if grep -q "$symbol" <<<"$imports"; then
        report_ok "$file"
    else
        report_fail "$file"
    fi
}

check_pe_static() {
    local file="$1" symbols
    case "$file" in
        *.dll.a)
            report_skip "$file" "import-lib"
            return
            ;;
    esac
    if ! symbols="$(llvm-nm "$file")"; then
        report_tool_fail llvm-nm "$file"
        return
    fi
    if grep -q '__IMPORT_DESCRIPTOR_' <<<"$symbols"; then
        report_skip "$file" "import-lib"
        return
    fi
    check_with_nm "$file" llvm-nm
}

check_file() {
    local file="$1"
    if is_allowed "$file"; then
        report_skip "$file" "allowed"
        return
    fi
    case "$format" in
        elf)
            if [[ "$file" == *.a ]]; then
                check_with_nm "$file" nm
            else
                check_with_nm "$file" nm -D
            fi
            ;;
        macho) check_with_nm "$file" nm ;;
        pe)
            case "$file" in
                *.dll) check_pe_dll "$file" ;;
                *) check_pe_static "$file" ;;
            esac
            ;;
    esac
}

case "$format" in
    elf) find_args=(-name '*.so' -o -name '*.so.*' -o -name '*.a') ;;
    macho) find_args=(-name '*.dylib' -o -name '*.a') ;;
    pe) find_args=(-name '*.dll' -o -name '*.lib' -o -name '*.a') ;;
esac

if [ -d "$prefix" ]; then
    while IFS= read -r -d '' file; do
        check_file "$file"
    done < <(find "$prefix" -type f \( "${find_args[@]}" \) -print0 | sort -z)
else
    echo "[FAIL] Prefix does not exist: $prefix" >&2
    fail=$((fail + 1))
fi

echo "[SUMMARY] ok=$ok skip=$skip fail=$fail"

if [ "$fail" -ne 0 ]; then
    exit 1
fi
if [ $((ok + fail)) -eq 0 ]; then
    echo "[FAIL] No file was checked - empty or wrong prefix: $prefix" >&2
    exit 1
fi
