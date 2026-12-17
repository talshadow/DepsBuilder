#!/usr/bin/env python3
"""Select a prebuilt dependency release and report what it covers.

Usage:
  fetch_ep.py --platform <id> --variant <v> --profile <file>
              [--pr <id>] [--repo <owner/name>] (--check | --prefix <dir>)
  fetch_ep.py --scan <dir> --from <builder-prefix>

Release selection: the expected set is computed with `ep-hash.cmake` (MODE=hash, PUBLIC=ON). The
candidates are, in order, the main release (releases/latest) and, with --pr, the published
`pr-<id>-<run_id>` prereleases from the newest to the oldest. The first candidate whose
`manifest.json` covers the whole expected set wins; assets of different releases are never mixed.

Outputs: `key=value` lines on stdout, also appended to $GITHUB_OUTPUT when it is set.
  status      found | missing
  release     tag of the selected release (or of the release checked against)
  missing     comma separated node ids that no checked release provides
  prefix      (--prefix) the consumer prefix the release was fetched into
  cmake_args  configure arguments of the leg (offline, from ep-hash MODE=leg)
Diagnostics go to stderr with the prefix `fetch_ep:`.

--scan classifies what still names the builder prefix (T text, E ELF, M Mach-O: failures; S other
occurrences inside binaries: warnings) and prints `scan: T=<n> E=<n> M=<n> S=<n>`; exit 1 on T/E/M.

--prefix holds <prefix>/.superbuild.lock while it moves the staged, relocated and verified tree in;
FETCH_EP_LOCK_WAIT (seconds, default 600) bounds the wait for that lock.

Exit codes: 0 ok, 3 something is missing, 1 error, 2 usage.

External tools: cmake, gh (2.49 or newer); readelf (ELF) and otool (Mach-O) for --scan;
patchelf (ELF), install_name_tool and codesign (Mach-O) for relocation.

Python 3.8+, stdlib only.
"""

import argparse
import hashlib
import json
import os
import platform as _platform
import posixpath
import re
import shutil
import signal
import subprocess
import sys
import tarfile
import tempfile
import threading
import time

DEFAULT_REPO = "talshadow/DepsBuilder"
MIN_GH = (2, 49, 0)
MAX_RETRY_WAIT = 120

# Timeout in seconds per kind of external operation. Every subprocess.run uses one of these.
TIMEOUTS = {
    "gh_api": 60,
    "gh_download": 1800,
    "gh_attest": 120,
    "cmake_hash": 120,
    "cmake_untar": 1800,
    "binary_tool": 60,  # patchelf, readelf, otool, install_name_tool, codesign: per file
}

LOCK_WAIT = 600
STALE_STAGING_AGE = 3600
_SAFE_NAME = re.compile(r"^[A-Za-z0-9._+-]+$")
WORKFLOW = ".github/workflows/build.yml"

_gh_checked = False


class FetchError(Exception):
    """A fatal error; the message names the subject and the next action."""


class NotFound(Exception):
    """`gh api` answered HTTP 404."""


def eprint(msg):
    sys.stderr.write("fetch_ep: %s\n" % msg)
    sys.stderr.flush()


def emit(key, value):
    """The single writer of the outputs: stdout and, if set, $GITHUB_OUTPUT."""
    line = "%s=%s" % (key, value)
    sys.stdout.write(line + "\n")
    sys.stdout.flush()
    path = os.environ.get("GITHUB_OUTPUT")
    if path:
        try:
            with open(path, "a", encoding="utf-8") as fh:
                fh.write(line + "\n")
        except OSError as exc:
            raise FetchError("cannot append output '%s' to %s: %s" % (key, path, exc))


def _install_hint(tool):
    system = _platform.system()
    if tool == "gh":
        if system == "Darwin":
            return "brew install gh"
        if system == "Windows":
            return "winget install GitHub.cli"
        return "sudo apt-get install gh"
    if tool == "cmake":
        if system == "Darwin":
            return "brew install cmake"
        if system == "Windows":
            return "winget install Kitware.CMake"
        return "sudo apt-get install cmake"
    if tool == "patchelf":
        return "sudo apt-get install patchelf"
    if tool == "readelf":
        return "sudo apt-get install binutils"
    if tool in ("otool", "install_name_tool", "codesign"):
        return "xcode-select --install"
    return "install '%s'" % tool


def require_tool(name):
    if shutil.which(name) is None:
        raise FetchError(
            "required tool '%s' not found on PATH; install: %s" % (name, _install_hint(name))
        )


def run(cmd, timeout, what, cwd=None):
    """subprocess.run with a timeout; the environment is inherited."""
    try:
        return subprocess.run(
            cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=timeout, cwd=cwd
        )
    except subprocess.TimeoutExpired:
        raise FetchError("%s timed out after %ds: %s" % (what, timeout, " ".join(cmd)))
    except OSError as exc:
        raise FetchError("%s could not start (%s): %s" % (what, exc, " ".join(cmd)))


def _tail(data, lines=5):
    text = data.decode("utf-8", "replace") if isinstance(data, bytes) else data
    return "\n".join(text.strip().splitlines()[-lines:])


def check_gh_version():
    """gh must be installed and at least MIN_GH (attestation verify); checked once."""
    global _gh_checked
    if _gh_checked:
        return
    require_tool("gh")
    res = run(["gh", "--version"], TIMEOUTS["gh_api"], "gh --version")
    first = res.stdout.decode("utf-8", "replace").splitlines()[:1]
    m = re.match(r"gh version (\d+)\.(\d+)\.(\d+)", first[0] if first else "")
    if res.returncode != 0 or not m:
        raise FetchError(
            "cannot read the gh version (rc=%d): %s" % (res.returncode, _tail(res.stderr))
        )
    ver = tuple(int(x) for x in m.groups())
    if ver < MIN_GH:
        raise FetchError(
            "gh %d.%d.%d is too old (2.49+ required for attestation verify); upgrade: %s"
            % (ver + (_install_hint("gh"),))
        )
    _gh_checked = True


def _retry_base():
    try:
        return float(os.environ.get("FETCH_EP_RETRY_BASE", "5"))
    except ValueError:
        return 5.0


def gh_api(path, accept=None, extra=None, timeout=None):
    """GET `path` through `gh api` and return stdout bytes. Raises NotFound on HTTP 404."""
    check_gh_version()
    cmd = ["gh", "api"]
    if accept:
        cmd += ["-H", "Accept: " + accept]
    cmd += list(extra or [])
    cmd.append(path)
    if timeout is None:
        timeout = TIMEOUTS["gh_download"] if accept else TIMEOUTS["gh_api"]
    base = _retry_base()
    waited = 0.0
    attempt = 0
    while True:
        attempt += 1
        try:
            res = subprocess.run(
                cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=timeout
            )
            rc, out, err = res.returncode, res.stdout, res.stderr.decode("utf-8", "replace")
        except subprocess.TimeoutExpired:
            rc, out, err = 1, b"", "timeout after %ds" % timeout
        except OSError as exc:
            raise FetchError("gh could not start (%s): %s" % (exc, " ".join(cmd)))
        if rc == 0:
            return out
        low = err.lower()
        m = re.search(r"HTTP (\d{3})", err)
        code = int(m.group(1)) if m else 0
        cause = (err.strip().splitlines() or ["no output"])[0]
        if code == 404:
            raise NotFound(path)
        if code == 429 or "rate limit" in low:
            kind = "rate"
        elif code >= 500 or any(
            s in low for s in ("could not resolve host", "timeout", "connection")
        ):
            kind = "net"
        elif code in (401, 403):
            raise FetchError(
                "GitHub denied access to %s (HTTP %d: %s); run `gh auth login` or set GH_TOKEN"
                % (path, code, cause)
            )
        else:
            raise FetchError("gh api %s failed (rc=%d): %s" % (path, rc, _tail(err)))
        if attempt < 3:
            pause = base * (2 ** (attempt - 1))
            if waited + pause <= MAX_RETRY_WAIT:
                eprint("%s on %s; retry %d in %.0fs" % (cause, path, attempt, pause))
                time.sleep(pause)
                waited += pause
                continue
        if kind == "rate":
            raise FetchError(
                "public repository rate limit exceeded (%s); wait and re-run, or set GH_TOKEN"
                % cause
            )
        raise FetchError(
            "public repository %s unreachable (%s: %s); CI cannot obtain third-party "
            "dependencies; re-run when it is reachable" % (_REPO[0], path, cause)
        )


_REPO = [DEFAULT_REPO]
# Per release tag: the release object, the raw manifest bytes (for attestation) and the parsed one.
_RELEASES = {}


def run_ep_hash(root, workdir, mode, args):
    """Run ep-hash.cmake and return the lines of its OUT file."""
    require_tool("cmake")
    out = os.path.join(workdir, "ep-hash-%s.tsv" % mode)
    if os.path.exists(out):
        os.remove(out)
    cmd = [
        "cmake",
        "-DGRAPH=" + os.path.join(root, "graph", "ep-graph.json"),
        "-DPLATFORM=" + args.platform,
        "-DVARIANT=" + args.variant,
        "-DMODE=" + mode,
    ]
    if mode == "hash":
        cmd += ["-DPROFILE=" + args.profile, "-DPUBLIC=ON"]
    cmd += ["-DOUT=" + out, "-P", os.path.join(root, "scripts", "ep-hash.cmake")]
    res = run(cmd, TIMEOUTS["cmake_hash"], "ep-hash MODE=" + mode)
    if res.returncode != 0 or not os.path.isfile(out):
        raise FetchError(
            "ep-hash MODE=%s failed (rc=%d): %s\n%s"
            % (mode, res.returncode, " ".join(cmd), _tail(res.stderr))
        )
    with open(out, encoding="utf-8") as fh:
        return [ln for ln in fh.read().split("\n") if ln]


def expected_set(root, workdir, args):
    exp = {}
    for ln in run_ep_hash(root, workdir, "hash", args):
        parts = ln.split("\t")
        exp[parts[0]] = parts[1]
    return exp


def cmake_args(root, workdir, args):
    lto = "OFF"
    srcs = []
    for ln in run_ep_hash(root, workdir, "leg", args):
        p = ln.split("\t")
        if p[0] == "ep_lto":
            lto = "ON" if p[1] == "true" else "OFF"
        elif p[0] == "source" and len(p) >= 4:
            mode = p[2]
            if p[3] == "1":
                mode = "OFF" if mode == "OFF" else "AUTO"
            srcs.append((p[1], mode))
    out = ["-DEP_PLATFORM=%s" % args.platform, "-DEP_LTO=%s" % lto]
    out += ["-D%s=%s" % (var, mode) for var, mode in sorted(srcs)]
    return " ".join(out)


def _json(data, what):
    try:
        return json.loads(data.decode("utf-8"))
    except (ValueError, UnicodeDecodeError) as exc:
        raise FetchError("%s is not valid JSON (%s); re-run, or report the release" % (what, exc))


def candidates(repo, pr):
    """Release JSON objects in the order of preference: main, then prereleases newest first."""
    found = []
    try:
        found.append(_json(gh_api("repos/%s/releases/latest" % repo), "latest release of " + repo))
    except NotFound:
        eprint("no main release in %s" % repo)
    if pr:
        raw = _json(
            gh_api(
                "repos/%s/releases?per_page=100" % repo, extra=["--paginate", "--slurp"]
            ),
            "release list of " + repo,
        )
        flat = []
        for item in raw:
            flat.extend(item if isinstance(item, list) else [item])
        rx = re.compile(r"^pr-%s-([0-9]+)$" % re.escape(pr))
        pres = []
        for rel in flat:
            m = rx.match(rel.get("tag_name", ""))
            if m and rel.get("prerelease") and not rel.get("draft"):
                pres.append((int(m.group(1)), rel))
        pres.sort(key=lambda t: t[0], reverse=True)
        found.extend(rel for _, rel in pres)
    return found


def _safe_name(value):
    return isinstance(value, str) and value not in (".", "..") and bool(_SAFE_NAME.fullmatch(value))


def release_manifest(repo, rel):
    tag = rel.get("tag_name", "?")
    ids = [a.get("id") for a in rel.get("assets", []) if a.get("name") == "manifest.json"]
    if not ids:
        raise FetchError("release %s has no manifest.json asset; report or rebuild the release" % tag)
    try:
        data = gh_api(
            "repos/%s/releases/assets/%s" % (repo, ids[0]), accept="application/octet-stream"
        )
    except NotFound:
        raise FetchError("release %s changed during fetch; re-run" % tag)
    man = _json(data, "manifest.json of release " + tag)
    if not isinstance(man, dict) or man.get("schema") != 1:
        raise FetchError(
            "release %s: manifest.json schema is %r, expected 1; update fetch_ep.py or the release"
            % (tag, man.get("schema") if isinstance(man, dict) else man)
        )
    for a in man.get("assets", []):
        for key in ("node", "name"):
            if key in a and not _safe_name(a[key]):
                raise FetchError(
                    "release %s: manifest %s %r is not a plain name ([A-Za-z0-9._+-]+, not '.' or "
                    "'..'); report the release" % (tag, key, a[key])
                )
    _RELEASES[tag] = {"rel": rel, "raw": data, "man": man}
    return man


def missing_nodes(expected, man, args):
    have = set()
    for a in man.get("assets", []):
        if a.get("kind") == "binaries":
            have.add((a.get("node"), a.get("platform"), a.get("variant"), a.get("hash")))
    return sorted(
        n for n, h in expected.items() if (n, args.platform, args.variant, h) not in have
    )


def select_release(repo, expected, args):
    """Return (tag, missing nodes). tag is None when no release exists at all."""
    baseline = None
    for rel in candidates(repo, args.pr):
        tag = rel.get("tag_name", "?")
        miss = missing_nodes(expected, release_manifest(repo, rel), args)
        if baseline is None:
            baseline = (tag, miss)
        if not miss:
            return tag, []
        eprint("release %s lacks: %s" % (tag, ", ".join(miss)))
    if baseline is None:
        return None, sorted(expected)
    return baseline


# --- Relocation of the builder prefix (D3) -------------------------------------------------------

_DRIVE_RX = re.compile(r"^[A-Za-z]:[/\\]")
_STAGING_NOTE = "staging discarded, prefix untouched; fix the tool or asset and re-run"
# A match of the prefix must be followed by one of these (NUL ends a string inside binaries).
_BOUNDARY = rb"""(?=[/\\"'\s\x00]|\Z)"""


def _norm_prefix(p):
    drive = bool(_DRIVE_RX.match(p))
    out = p.replace("\\", "/") if drive else p
    out = out.rstrip("/")
    if not out:
        raise FetchError("empty prefix '%s'; pass the builder prefix of the leg" % p)
    return out, drive


def _forms(p):
    """The four spellings (forward, backslash, doubled backslash, MSYS) of prefix `p`."""
    fwd, drive = _norm_prefix(p)
    back = fwd.replace("/", "\\")
    dback = fwd.replace("/", "\\\\")
    msys = ("/%s%s" % (fwd[0].lower(), fwd[2:])) if drive else fwd
    return [fwd, back, dback, msys], drive


def prefix_spellings(p):
    """Spellings of `p` to search for: all four for a drive prefix, else only the forward one."""
    forms, drive = _forms(p)
    return forms if drive else forms[:1]


def _spelling_regex(form, is_drive, msys):
    """Regex for one spelling; the drive letter matches in either case."""
    raw = form.encode("utf-8")
    if not is_drive:
        return re.compile(re.escape(raw) + _BOUNDARY)
    at = 1 if msys else 0
    letter = form[at]
    pat = (
        re.escape(raw[:at])
        + b"["
        + letter.lower().encode()
        + letter.upper().encode()
        + b"]"
        + re.escape(raw[at + 1 :])
    )
    return re.compile(pat + _BOUNDARY)


def _spelling_pairs(src, dst):
    """List of (regex of a builder spelling, replacement bytes of the same spelling)."""
    sforms, sdrive = _forms(src)
    dforms, _ = _forms(dst)
    pairs = []
    for i, form in enumerate(sforms[: 4 if sdrive else 1]):
        pairs.append((_spelling_regex(form, sdrive, sdrive and i == 3), dforms[i].encode("utf-8")))
    return pairs


def _is_regular(path):
    return os.path.isfile(path) and not os.path.islink(path)


def _walk_files(root):
    """(absolute, relative with '/') of every regular non-symlink file, sorted."""
    found = []
    for dirpath, _dirs, files in os.walk(root, followlinks=False):
        for name in files:
            path = os.path.join(dirpath, name)
            if _is_regular(path):
                found.append((path, os.path.relpath(path, root).replace(os.sep, "/")))
    found.sort(key=lambda t: t[1])
    return found


def _magic_kind(head):
    if head[:4] == b"\x7fELF":
        return "elf"
    if head[:4] in (b"\xfe\xed\xfa\xcf", b"\xcf\xfa\xed\xfe"):
        return "macho"
    if head[:4] == b"\xca\xfe\xba\xbe" and len(head) >= 8:
        if 0 < int.from_bytes(head[4:8], "big") < 64:  # larger: a Java class file
            return "macho"
    return None


def _kind(data):
    """elf | macho | bin (has a NUL byte) | text."""
    return _magic_kind(data[:8]) or ("bin" if b"\x00" in data else "text")


def _read(path, rel):
    try:
        with open(path, "rb") as fh:
            return fh.read()
    except OSError as exc:
        raise FetchError("cannot read %s: %s; check the file and re-run" % (rel, exc))


def _find_binaries(root):
    """Lists of (absolute, relative) for ELF and Mach-O files, by magic."""
    elfs, machos = [], []
    for path, rel in _walk_files(root):
        try:
            with open(path, "rb") as fh:
                kind = _magic_kind(fh.read(8))
        except OSError as exc:
            raise FetchError("cannot read %s: %s; check the file and re-run" % (rel, exc))
        if kind == "elf":
            elfs.append((path, rel))
        elif kind == "macho":
            machos.append((path, rel))
    return elfs, machos


def rewrite_text_tree(root, src, dst):
    """Replace the builder prefix `src` by `dst` in every text file under `root`.

    Returns the number of files changed. Binaries and symlinks are never touched.
    """
    pairs = _spelling_pairs(src, dst)
    changed = 0
    for path, rel in _walk_files(root):
        data = _read(path, rel)
        if _kind(data) != "text":
            continue
        new = data
        for rx, repl in pairs:
            new = rx.sub(lambda _m, r=repl: r, new)
        if new == data:
            continue
        tmp = None
        try:
            fd, tmp = tempfile.mkstemp(dir=os.path.dirname(path), prefix=".fetch_ep-")
            with os.fdopen(fd, "wb") as fh:
                fh.write(new)
            shutil.copymode(path, tmp)
            os.replace(tmp, path)
            tmp = None
        except OSError as exc:
            raise FetchError(
                "cannot rewrite %s: %s; %s" % (rel, exc, _STAGING_NOTE)
            )
        finally:
            if tmp and os.path.exists(tmp):
                os.remove(tmp)
        changed += 1
    return changed


def _tool(cmd, rel, what):
    """Run one binary tool on file `rel`; any failure names the file and the next action."""
    try:
        res = run(cmd, TIMEOUTS["binary_tool"], what)
    except FetchError as exc:
        raise FetchError("%s (file %s); %s" % (exc, rel, _STAGING_NOTE))
    if res.returncode != 0:
        raise FetchError(
            "%s failed on %s (rc=%d): %s; %s"
            % (what, rel, res.returncode, _tail(res.stderr), _STAGING_NOTE)
        )
    return res.stdout.decode("utf-8", "replace")


def _under(path, src):
    """Remainder of `path` below the builder prefix `src` ('' for the prefix itself), else None."""
    base = src.rstrip("/")
    if path == base:
        return ""
    if path.startswith(base + "/"):
        return path[len(base) + 1 :]
    return None


def _relative_ref(rel_target, rel_dir, dst):
    """Path of the consumer-prefix target relative to the directory of the file in that prefix."""
    target = posixpath.join(dst, rel_target) if rel_target else dst
    start = posixpath.join(dst, rel_dir) if rel_dir else dst
    rel = posixpath.relpath(target, start)
    return rel


def _readelf_entries(path, rel):
    """(tag, value) for the RPATH, RUNPATH and NEEDED entries of an ELF file."""
    out = _tool(["readelf", "-d", "-W", path], rel, "readelf")
    entries = []
    for ln in out.splitlines():
        m = re.search(r"\((RPATH|RUNPATH|NEEDED)\)[^\[]*\[(.*)\]\s*$", ln)
        if m:
            entries.append((m.group(1), m.group(2)))
    return entries


def _elf_hits(entries, src):
    hits = []
    for tag, value in entries:
        for item in value.split(":") if tag != "NEEDED" else [value]:
            if _under(item, src) is not None:
                hits.append("%s %s" % (tag, item))
    return hits


def _otool_info(path, rel):
    """(install id list, dependency list, LC_RPATH list) of a Mach-O file."""
    ids = []
    for ln in _tool(["otool", "-D", path], rel, "otool -D").splitlines():
        s = ln.strip()
        if s and not s.endswith(":") and s not in ids:
            ids.append(s)
    deps = []
    for ln in _tool(["otool", "-L", path], rel, "otool -L").splitlines():
        m = re.match(r"^\s+(.+) \(compatibility", ln)
        if m and m.group(1) not in deps and m.group(1) not in ids:
            deps.append(m.group(1))
    rpaths = []
    for ln in _tool(["otool", "-l", path], rel, "otool -l").splitlines():
        m = re.match(r"^\s+path (.+) \(offset \d+\)", ln)
        if m and m.group(1) not in rpaths:
            rpaths.append(m.group(1))
    return ids, deps, rpaths


def _macho_hits(info, src):
    ids, deps, rpaths = info
    hits = []
    for label, items in (("LC_ID_DYLIB", ids), ("LC_LOAD_DYLIB", deps), ("LC_RPATH", rpaths)):
        hits += ["%s %s" % (label, i) for i in items if _under(i, src) is not None]
    return hits


def _require_scan_tools(elfs, machos):
    if elfs:
        require_tool("readelf")
    if machos:
        require_tool("otool")


def scan_tree(root, src):
    """Classify what still names the builder prefix `src` (D3 verification).

    Returns {"T": [rel], "E": [(rel, entry)], "M": [(rel, entry)], "S": [(rel, count)]}.
    """
    if not os.path.isdir(root):
        raise FetchError("scan directory '%s' does not exist; pass an extracted prefix" % root)
    src, _ = _norm_prefix(src)
    elfs, machos = _find_binaries(root)
    _require_scan_tools(elfs, machos)
    pairs = _spelling_pairs(src, src)
    rep = {"T": [], "E": [], "M": [], "S": []}
    for path, rel in _walk_files(root):
        data = _read(path, rel)
        n = sum(len(rx.findall(data)) for rx, _r in pairs)
        if not n:
            continue
        if _kind(data) == "text":
            rep["T"].append(rel)
        else:
            rep["S"].append((rel, n))
    for path, rel in elfs:
        rep["E"] += [(rel, h) for h in _elf_hits(_readelf_entries(path, rel), src)]
    for path, rel in machos:
        rep["M"] += [(rel, h) for h in _macho_hits(_otool_info(path, rel), src)]
    return rep


def print_scan_report(rep):
    """Diagnostics to stderr, the summary line to stdout; returns the number of failures (T+E+M)."""
    for rel in rep["T"]:
        eprint("error: T %s" % rel)
    for rel, hit in rep["E"]:
        eprint("error: E %s: %s" % (rel, hit))
    for rel, hit in rep["M"]:
        eprint("error: M %s: %s" % (rel, hit))
    for rel, n in rep["S"]:
        eprint("warn: S %s: %d occurrence(s)" % (rel, n))
    sys.stdout.write(
        "scan: T=%d E=%d M=%d S=%d\n"
        % (len(rep["T"]), len(rep["E"]), len(rep["M"]), len(rep["S"]))
    )
    sys.stdout.flush()
    return len(rep["T"]) + len(rep["E"]) + len(rep["M"])


def _elf_type(path, rel):
    """e_type of an ELF file read from its header."""
    try:
        with open(path, "rb") as fh:
            head = fh.read(18)
    except OSError as exc:
        raise FetchError("cannot read %s: %s; check the file and re-run" % (rel, exc))
    if len(head) < 18:
        return 0
    return int.from_bytes(head[16:18], "big" if head[5] == 2 else "little")


def _relocate_elf(path, rel, src, dst):
    if _elf_type(path, rel) not in (2, 3):  # only ET_EXEC and ET_DYN carry a run path
        return False
    entries = _readelf_entries(path, rel)
    runs = [(tag, v) for tag, v in entries if tag in ("RPATH", "RUNPATH")]
    if not any(_under(item, src) is not None for _t, v in runs for item in v.split(":")):
        return False
    # patchelf edits DT_RUNPATH when present, else DT_RPATH
    cur = ([v for t, v in runs if t == "RUNPATH"] or [runs[0][1]])[0]
    olds = cur.split(":")
    news = []
    for item in olds:
        sub = _under(item, src)
        if sub is None:
            news.append(item)
            continue
        ref = _relative_ref(sub, posixpath.dirname(rel), dst)
        news.append("$ORIGIN" if ref == "." else "$ORIGIN/" + ref)
    if news == olds:
        return False
    cmd = ["patchelf"]
    if any(tag == "RPATH" for tag, _v in entries):
        cmd.append("--force-rpath")
    _tool(cmd + ["--set-rpath", ":".join(news), path], rel, "patchelf --set-rpath")
    return True


def _loader_ref(sub, rel, dst):
    ref = _relative_ref(sub, posixpath.dirname(rel), dst)
    return "@loader_path" if ref == "." else "@loader_path/" + ref


def _relocate_macho(path, rel, src, dst):
    ids, deps, rpaths = _otool_info(path, rel)
    edits = []
    for old in ids:
        if _under(old, src) is not None:
            edits.append(["-id", "@rpath/" + posixpath.basename(old)])
    for old in deps:
        sub = _under(old, src)
        if sub is not None:
            edits.append(["-change", old, _loader_ref(sub, rel, dst)])
    seen = set(rpaths)
    for old in rpaths:
        sub = _under(old, src)
        if sub is None:
            continue
        new = _loader_ref(sub, rel, dst)
        if new in seen:
            edits.append(["-delete_rpath", old])
        else:
            seen.add(new)
            edits.append(["-rpath", old, new])
    for edit in edits:
        _tool(["install_name_tool"] + edit + [path], rel, "install_name_tool " + edit[0])
    if edits:
        _tool(["codesign", "-f", "-s", "-", path], rel, "codesign")
    return bool(edits)


def relocate_binaries(root, src, dst):
    """Rewrite builder-prefix run paths of ELF and install names of Mach-O files under `root`.

    `dst` is the consumer prefix the tree will live in. Returns the number of files changed.
    """
    src, _ = _norm_prefix(src)
    dst, _ = _norm_prefix(dst)
    elfs, machos = _find_binaries(root)
    if elfs:
        require_tool("patchelf")
        require_tool("readelf")
    if machos:
        for tool in ("otool", "install_name_tool", "codesign"):
            require_tool(tool)
    changed = 0
    for path, rel in elfs:
        changed += _relocate_elf(path, rel, src, dst)
    for path, rel in machos:
        changed += _relocate_macho(path, rel, src, dst)
    return changed


# --- Fetch into a derived prefix (D2) -------------------------------------------------------------

_INCOMPLETE = "prefix %s is incomplete: remove it and fetch again"


def _first_file(path):
    """Relative path of the first file or symlink below `path`, or None for a tree of directories."""
    for dirpath, dirs, files in os.walk(path, followlinks=False):
        dirs.sort()
        for name in sorted(files) + [d for d in dirs if os.path.islink(os.path.join(dirpath, d))]:
            return os.path.relpath(os.path.join(dirpath, name), path).replace(os.sep, "/")
    return None


def prefix_extras(prefix, sanitizer):
    """Entries that make `prefix` a local build: all but .superbuild.lock, the .ep-<s> marker of the
    leg and trees of empty directories (what the configure before the fetch creates)."""
    if not os.path.lexists(prefix):
        return []
    if os.path.islink(prefix) or not os.path.isdir(prefix):
        return [prefix]
    marker = ".ep-" + sanitizer if sanitizer != "none" else None
    extras = []
    for name in sorted(os.listdir(prefix)):
        path = os.path.join(prefix, name)
        if name in (".superbuild.lock", marker) and _is_regular(path):
            continue
        if os.path.isdir(path) and not os.path.islink(path):
            inner = _first_file(path)
            if inner is None:
                continue
            name = name + "/" + inner
        extras.append(name)
    return extras


def check_prefix(prefix, sanitizer):
    extras = prefix_extras(prefix, sanitizer)
    if extras:
        raise FetchError(
            "prefix holds a local build or an earlier fetch: remove %s and fetch again, or use "
            "another BUILD_ROOT (first entries: %s)" % (prefix, ", ".join(extras[:5]))
        )


def leg_sanitizer(root, workdir, args):
    for ln in run_ep_hash(root, workdir, "leg", args):
        p = ln.split("\t")
        if p[0] == "sanitizer" and len(p) >= 2:
            return p[1] or "none"
    return "none"


def manifest_prefix(tag, man, args):
    """Builder prefix of the leg: the `legs[]` record with the same platform and variant."""
    for leg in man.get("legs", []):
        if leg.get("platform") == args.platform and leg.get("variant") == args.variant:
            if leg.get("prefix"):
                return leg["prefix"]
    raise FetchError(
        "release %s has no builder prefix for leg %s/%s in manifest legs[]; report or rebuild the "
        "release" % (tag, args.platform, args.variant)
    )


def select_assets(tag, man, expected, args):
    """node -> manifest entry: exactly one `binaries` record per closure node."""
    chosen = {}
    for node, h in sorted(expected.items()):
        found = [
            a
            for a in man.get("assets", [])
            if a.get("kind") == "binaries"
            and a.get("node") == node
            and a.get("platform") == args.platform
            and a.get("variant") == args.variant
            and a.get("hash") == h
        ]
        if len(found) != 1:
            raise FetchError(
                "release %s has %d binaries records for node %s (%s/%s, hash %s), expected 1; "
                "report or rebuild the release" % (tag, len(found), node, args.platform, args.variant, h)
            )
        a = found[0]
        if not _safe_name(a.get("name")) or not re.fullmatch(r"[0-9a-f]{64}", str(a.get("sha256"))):
            raise FetchError(
                "release %s: the record of node %s has an invalid name or sha256; report the "
                "release" % (tag, node)
            )
        chosen[node] = a
    return chosen


def attest(path, repo, what):
    check_gh_version()
    cmd = [
        "gh", "attestation", "verify", path, "-R", repo,
        "--signer-workflow", "%s/%s" % (repo, WORKFLOW),
    ]  # fmt: skip
    res = run(cmd, TIMEOUTS["gh_attest"], "gh attestation verify")
    if res.returncode != 0:
        raise FetchError(
            "attestation of %s failed (rc=%d): %s; the file is not from the trusted build "
            "workflow; do not use this release" % (what, res.returncode, _tail(res.stderr))
        )


def download_asset(repo, tag, asset_id, name, dest, want):
    """Stream one release asset into `dest`, hashing on the fly; the file is removed on any failure."""
    check_gh_version()
    cmd = [
        "gh", "api", "-H", "Accept: application/octet-stream",
        "repos/%s/releases/assets/%s" % (repo, asset_id),
    ]  # fmt: skip
    digest = hashlib.sha256()
    err = tempfile.TemporaryFile()
    ok = False
    try:
        try:
            proc = subprocess.Popen(cmd, stdout=subprocess.PIPE, stderr=err)
        except OSError as exc:
            raise FetchError("gh could not start (%s): %s" % (exc, " ".join(cmd)))
        timer = threading.Timer(TIMEOUTS["gh_download"], proc.kill)
        timer.start()
        try:
            with open(dest, "wb") as out:
                while True:
                    chunk = proc.stdout.read(1 << 20)
                    if not chunk:
                        break
                    digest.update(chunk)
                    out.write(chunk)
            rc = proc.wait()
        except BaseException:
            proc.kill()
            proc.wait()
            raise
        finally:
            timer.cancel()
            proc.stdout.close()
        err.seek(0)
        text = err.read().decode("utf-8", "replace")
        if rc != 0:
            if re.search(r"HTTP 404", text):
                raise FetchError("release %s changed during fetch; re-run" % tag)
            raise FetchError(
                "download of asset %s of release %s failed (rc=%d): %s; re-run"
                % (name, tag, rc, _tail(text))
            )
        if digest.hexdigest() != want:
            raise FetchError(
                "asset %s of release %s has sha256 %s, the manifest says %s; re-run, or report "
                "the release" % (name, tag, digest.hexdigest(), want)
            )
        ok = True
    finally:
        err.close()
        if not ok and os.path.lexists(dest):
            os.remove(dest)


def _inside(path, base):
    return path == base or path.startswith(base + os.sep)


def check_contained(sub, label):
    """Every entry of the extracted asset and every symlink target must stay below `sub`."""
    real = os.path.realpath(sub)
    lexical = os.path.abspath(sub)
    for dirpath, dirs, files in os.walk(sub, followlinks=False):
        for name in dirs + files:
            path = os.path.join(dirpath, name)
            rel = os.path.relpath(path, sub).replace(os.sep, "/")
            bad = not _inside(os.path.realpath(path), real)
            target = None
            if os.path.islink(path):
                target = os.readlink(path)
                lex = os.path.normpath(os.path.join(os.path.dirname(path), target))
                bad = bad or not _inside(lex, lexical)
            if bad:
                raise FetchError(
                    "asset %s: entry %s%s leaves the asset directory; do not use this release"
                    % (label, rel, " -> " + target if target else "")
                )


def _bad_member(m):
    """Reason why a tar member would leave the asset directory, else None."""
    name = posixpath.normpath(m.name)
    if m.name.startswith("/") or name == ".." or name.startswith("../"):
        return "path %s is absolute or leaves the asset" % m.name
    if m.islnk() or m.issym():
        target = m.linkname
        if m.issym():
            target = posixpath.join(posixpath.dirname(name), target)
        norm = posixpath.normpath(target)
        if m.linkname.startswith("/") or norm == ".." or norm.startswith("../"):
            return "%s %s -> %s leaves the asset" % (
                "hardlink" if m.islnk() else "symlink", m.name, m.linkname)
    return None


def precheck_archive(path, name):
    """List the archive headers before extraction and reject escaping paths and links.

    tarfile reads gzip, bzip2 and xz; an archive it cannot open (for example zstd) is left to the
    check of the extracted tree.
    """
    try:
        tf = tarfile.open(path, "r:*")
    except (tarfile.TarError, OSError, EOFError, ValueError) as exc:
        eprint("warn: asset %s: header listing unavailable (%s); checking the extracted tree only"
               % (name, exc))
        return
    try:
        for m in tf:
            why = _bad_member(m)
            if why:
                raise FetchError("asset %s: %s; do not use this release" % (name, why))
    except (tarfile.TarError, OSError, EOFError, ValueError) as exc:
        eprint("warn: asset %s: header listing stopped (%s); checking the extracted tree only"
               % (name, exc))
        return
    finally:
        tf.close()


def _check_hardlinks(sub, label):
    """A file with more links than the tree accounts for is a hardlink to a file outside it."""
    seen = {}
    for dirpath, _dirs, files in os.walk(sub, followlinks=False):
        for name in files:
            path = os.path.join(dirpath, name)
            if os.path.islink(path):
                continue
            st = os.lstat(path)
            if st.st_nlink > 1:
                seen.setdefault((st.st_dev, st.st_ino), [st.st_nlink, 0, path])[1] += 1
    for nlink, inside, path in seen.values():
        if nlink > inside:
            raise FetchError(
                "asset %s: entry %s is a hardlink to a file outside the asset; do not use this "
                "release" % (label, os.path.relpath(path, sub).replace(os.sep, "/"))
            )


def extract_assets(files, staging, repo_tag):
    """Extract each asset into staging/a/<node> and merge the results into staging/root."""
    top = os.path.join(staging, "a")
    root = os.path.join(staging, "root")
    os.mkdir(top)
    os.mkdir(root)
    require_tool("cmake")
    made = []
    for node, (path, name) in sorted(files.items()):
        sub = os.path.join(top, node)
        os.mkdir(sub)
        made.append(node)
        precheck_archive(path, name)
        res = run(["cmake", "-E", "tar", "xf", path], TIMEOUTS["cmake_untar"], "cmake -E tar", cwd=sub)
        if res.returncode != 0:
            raise FetchError(
                "cannot extract asset %s of release %s (rc=%d): %s; re-run"
                % (name, repo_tag, res.returncode, _tail(res.stderr))
            )
        if sorted(os.listdir(staging)) != ["a", "root"] or sorted(os.listdir(top)) != sorted(made):
            raise FetchError(
                "asset %s writes outside its directory; do not use this release" % name
            )
        check_contained(sub, name)
        _check_hardlinks(sub, name)
    owner = {}
    for node in sorted(files):
        sub = os.path.join(top, node)
        for dirpath, dirs, names in os.walk(sub, topdown=True, followlinks=False):
            rel_dir = os.path.relpath(dirpath, sub)
            dest_dir = root if rel_dir == "." else os.path.join(root, rel_dir)
            leaves = list(names) + [d for d in dirs if os.path.islink(os.path.join(dirpath, d))]
            dirs[:] = [d for d in dirs if not os.path.islink(os.path.join(dirpath, d))]
            if os.path.lexists(dest_dir) and not os.path.isdir(dest_dir):
                raise FetchError(
                    "assets %s and %s both provide %s; report the release"
                    % (files[owner.get(dest_dir, node)][1], files[node][1], rel_dir)
                )
            os.makedirs(dest_dir, exist_ok=True)
            for d in dirs:
                os.makedirs(os.path.join(dest_dir, d), exist_ok=True)
            for leaf in leaves:
                dst = os.path.join(dest_dir, leaf)
                if os.path.lexists(dst):
                    raise FetchError(
                        "assets %s and %s both provide %s; report the release"
                        % (
                            files[owner.get(dst, node)][1],
                            files[node][1],
                            os.path.relpath(dst, root).replace(os.sep, "/"),
                        )
                    )
                os.replace(os.path.join(dirpath, leaf), dst)
                owner[dst] = node
    return root


def verify_staged(root, builder_prefix):
    rep = scan_tree(root, builder_prefix)
    for rel, n in rep["S"]:
        eprint("warn: S %s: %d occurrence(s)" % (rel, n))
    bad = (
        ["T " + rel for rel in rep["T"]]
        + ["E %s: %s" % t for t in rep["E"]]
        + ["M %s: %s" % t for t in rep["M"]]
    )
    if bad:
        raise FetchError(
            "relocation left the builder prefix %s in %d place(s): %s; %s"
            % (builder_prefix, len(bad), "; ".join(bad[:10]), _STAGING_NOTE)
        )


def write_marker(root, prefix, sanitizer):
    if sanitizer == "none" or os.path.lexists(os.path.join(prefix, ".ep-" + sanitizer)):
        return
    fd, tmp = tempfile.mkstemp(dir=root, prefix=".fetch_ep-")
    with os.fdopen(fd, "w", encoding="utf-8") as fh:
        fh.write("ep-sanitizer-marker 1\nsanitizer=%s\n" % sanitizer)
    os.replace(tmp, os.path.join(root, ".ep-" + sanitizer))


def check_stamps(root, expected, tag):
    for node, h in sorted(expected.items()):
        stamp = os.path.join(root, ".ep-ready", node + ".stamp")
        lines = []
        if os.path.isfile(stamp):
            lines = _read(stamp, node + ".stamp").decode("utf-8", "replace").splitlines()
        if "hash=" + h not in lines:
            raise FetchError(
                "node %s: release %s is inconsistent (stamp hash mismatch); prefix untouched; "
                "re-run or report the release" % (node, tag)
            )


def _lock_wait():
    try:
        return float(os.environ.get("FETCH_EP_LOCK_WAIT", LOCK_WAIT))
    except ValueError:
        return float(LOCK_WAIT)


def _try_lock(fd):
    if os.name == "nt":
        import msvcrt

        os.lseek(fd, 0, os.SEEK_SET)
        msvcrt.locking(fd, msvcrt.LK_NBLCK, 1)
    else:
        import fcntl

        fcntl.lockf(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)


def acquire_lock(prefix):
    """Take <prefix>/.superbuild.lock (created if missing); returns the open descriptor."""
    path = os.path.join(prefix, ".superbuild.lock")
    fd = os.open(path, os.O_RDWR | os.O_CREAT, 0o644)
    deadline = time.monotonic() + _lock_wait()
    while True:
        try:
            _try_lock(fd)
            return fd
        except OSError:
            if time.monotonic() >= deadline:
                os.close(fd)
                raise FetchError(
                    "another configure, build or fetch holds %s; wait for it to finish and re-run"
                    % path
                )
            time.sleep(1)


def remove_stale_staging(prefix, own):
    parent = os.path.dirname(prefix)
    stem = ".fetch_ep-%s-" % os.path.basename(prefix)
    for name in sorted(os.listdir(parent)):
        path = os.path.join(parent, name)
        if not name.startswith(stem) or os.path.abspath(path) == os.path.abspath(own):
            continue
        try:
            if time.time() - os.lstat(path).st_mtime <= STALE_STAGING_AGE:
                continue
            if os.path.isdir(path) and not os.path.islink(path):
                shutil.rmtree(path)
            else:
                os.remove(path)
            eprint("removed stale staging %s" % path)
        except OSError as exc:
            eprint("warn: cannot remove stale staging %s: %s" % (path, exc))


def plan_moves(src, dst, ops, conflicts):
    """(from, to) moves of the staged tree into `dst`; existing directories are merged."""
    for name in sorted(os.listdir(src)):
        s = os.path.join(src, name)
        d = os.path.join(dst, name)
        if os.path.isdir(s) and not os.path.islink(s):
            if not os.path.lexists(d):
                ops.append((s, d))
            elif os.path.isdir(d) and not os.path.islink(d):
                plan_moves(s, d, ops, conflicts)
            else:
                conflicts.append(d)
        elif os.path.lexists(d):
            conflicts.append(d)
        else:
            ops.append((s, d))


def move_into_prefix(root, prefix):
    """Move the staged tree in; `.ep-ready` last. On failure the moved items go back."""
    ops, conflicts = [], []
    plan_moves(root, prefix, ops, conflicts)
    if conflicts:
        raise FetchError(
            "prefix changed during fetch: %s already exist; remove %s and fetch again"
            % (", ".join(conflicts[:5]), prefix)
        )
    ready = os.path.join(prefix, ".ep-ready")
    ops.sort(key=lambda op: _inside(op[1], ready))
    done = []
    try:
        for s, d in ops:
            os.replace(s, d)
            done.append((s, d))
    except BaseException as exc:
        try:
            for s, d in reversed(done):
                os.replace(d, s)
        except OSError as back:
            raise FetchError(
                (_INCOMPLETE + " (move failed: %s; rollback failed: %s)") % (prefix, exc, back)
            )
        if isinstance(exc, OSError):
            raise FetchError("cannot move the fetched tree into %s: %s; prefix restored" % (prefix, exc))
        raise


def fetch_prefix(args, root, workdir, expected, tag, sanitizer):
    prefix = args.prefix
    repo = args.repo
    entry = _RELEASES[tag]
    man = entry["man"]
    builder = manifest_prefix(tag, man, args)
    mpath = os.path.join(workdir, "manifest.json")
    with open(mpath, "wb") as fh:
        fh.write(entry["raw"])
    attest(mpath, repo, "manifest.json of release %s" % tag)
    chosen = select_assets(tag, man, expected, args)
    listing = {a.get("name"): a.get("id") for a in entry["rel"].get("assets", [])}
    dl = os.path.join(workdir, "assets")
    os.mkdir(dl)
    files = {}
    for node, a in sorted(chosen.items()):
        name = a["name"]
        if listing.get(name) is None:
            raise FetchError("release %s changed during fetch; re-run" % tag)
        path = os.path.join(dl, name)
        download_asset(repo, tag, listing[name], name, path, a["sha256"])
        attest(path, repo, "asset %s of release %s" % (name, tag))
        files[node] = (path, name)
    parent = os.path.dirname(prefix)
    os.makedirs(parent, exist_ok=True)
    staging = tempfile.mkdtemp(prefix=".fetch_ep-%s-" % os.path.basename(prefix), dir=parent)
    fd = None
    try:
        staged = extract_assets(files, staging, tag)
        rewrite_text_tree(staged, builder, prefix)
        relocate_binaries(staged, builder, prefix)
        verify_staged(staged, builder)
        write_marker(staged, prefix, sanitizer)
        check_stamps(staged, expected, tag)
        os.makedirs(prefix, exist_ok=True)
        fd = acquire_lock(prefix)
        check_prefix(prefix, sanitizer)
        remove_stale_staging(prefix, staging)
        move_into_prefix(staged, prefix)
    finally:
        if fd is not None:
            os.close(fd)
        try:
            shutil.rmtree(staging)
        except OSError as exc:
            eprint("warn: cannot remove staging %s: %s" % (staging, exc))


def _pr_id(value):
    if not re.fullmatch(r"[a-z0-9][a-z0-9-]*", value):
        raise argparse.ArgumentTypeError(
            "invalid PR id %r: lowercase letters, digits and '-', not starting with '-'" % value
        )
    return value


def parse_args(argv):
    p = argparse.ArgumentParser(prog="fetch_ep.py", description="Select a prebuilt EP release.")
    p.add_argument("--platform")
    p.add_argument("--variant")
    p.add_argument("--profile")
    p.add_argument("--pr", type=_pr_id)
    p.add_argument("--repo", default=DEFAULT_REPO)
    g = p.add_mutually_exclusive_group()
    g.add_argument("--check", action="store_true", help="download only manifest.json")
    g.add_argument("--prefix", help="consumer prefix to fetch into")
    p.add_argument("--scan", metavar="DIR", help="classify builder-prefix leftovers in DIR")
    p.add_argument("--from", dest="from_prefix", metavar="PREFIX", help="builder prefix for --scan")
    args = p.parse_args(argv)
    leg = [args.platform, args.variant, args.profile, args.pr, args.check or None, args.prefix]
    if args.scan is not None:
        if any(v is not None for v in leg):
            p.error("--scan cannot be combined with the leg options")
        if not args.from_prefix:
            p.error("--scan requires --from <builder-prefix>")
    else:
        if args.from_prefix:
            p.error("--from is only valid with --scan")
        for name in ("platform", "variant", "profile"):
            if getattr(args, name) is None:
                p.error("--%s is required" % name)
        if not (args.check or args.prefix):
            p.error("one of --check or --prefix is required")
    return args


def _on_signal(signum, frame):
    raise KeyboardInterrupt()


def _run_scan(args):
    return 1 if print_scan_report(scan_tree(args.scan, args.from_prefix)) else 0


def _run(args):
    if args.scan is not None:
        return _run_scan(args)
    root = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
    _REPO[0] = args.repo
    check_gh_version()
    with tempfile.TemporaryDirectory(prefix="fetch_ep-") as workdir:
        expected = expected_set(root, workdir, args)
        cargs = cmake_args(root, workdir, args)
        sanitizer = None
        if args.prefix:
            args.prefix = os.path.normpath(args.prefix)
            if not os.path.isabs(args.prefix):
                raise FetchError("--prefix '%s' is not absolute; pass an absolute path" % args.prefix)
            sanitizer = leg_sanitizer(root, workdir, args)
            check_prefix(args.prefix, sanitizer)
        tag, miss = select_release(args.repo, expected, args)
        if miss or not args.prefix:
            emit("status", "missing" if miss else "found")
            emit("release", tag or "")
            emit("missing", ",".join(miss))
            emit("cmake_args", cargs)
            return 3 if miss else 0
        fetch_prefix(args, root, workdir, expected, tag, sanitizer)
        emit("status", "found")
        emit("release", tag)
        emit("missing", "")
        emit("prefix", args.prefix)
        emit("cmake_args", cargs)
        return 0


def main(argv=None):
    args = parse_args(sys.argv[1:] if argv is None else argv)
    signal.signal(signal.SIGTERM, _on_signal)
    if hasattr(signal, "SIGHUP"):
        signal.signal(signal.SIGHUP, _on_signal)
    try:
        return _run(args)
    except FetchError as exc:
        eprint(str(exc))
        return 1
    except KeyboardInterrupt:
        eprint("interrupted; temporary files removed")
        return 1


if __name__ == "__main__":
    sys.exit(main())
