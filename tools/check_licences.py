# SPDX-FileCopyrightText: Chariox contributors
# SPDX-License-Identifier: GPL-2.0-only
"""Licence check for the device pack (policy "pack") and the public BSP (policy "bsp").

usage: check_licences.py --policy pack|bsp [--repo DIR]
                         [--oss-git DIR --oss-commit SHA [--moved-from PREFIX --moved-list FILE]]

Checks every tracked file of the repository:
  1. REUSE.toml maps it to a licence the policy allows (pack: proprietary or permissive, never GPL/LGPL/AGPL;
     bsp: GPL-2.0-only or -or-later).
  2. A file that can carry comments has both SPDX lines in its first 1024 bytes, and its identifier equals the
     REUSE.toml licence.
  3. No SPDX identifier anywhere in a file names a licence the policy refuses (catches pasted GPL blocks).
  4. pack only: no GPL/LGPL/AGPL licence text or notice, no squeekboard-derived layout, no kernel patch, no built
     module or other ELF, no device tree.
  5. pack only, with --oss-git: no file equals (after removing SPDX lines) any file of the AGPL OSS tree at
     --oss-commit, except the files the pack moved out of OSS (--moved-from + --moved-list), which the sole
     copyright holder relicensed when moving them (see provenance/moved-from-oss.txt).
Exit 0 when every file passes, 1 otherwise.
"""

import argparse
import hashlib
import re
import subprocess
import sys
import threading
import tomllib
from fnmatch import fnmatchcase
from pathlib import Path

ALLOWED = {
    "pack": {"LicenseRef-Chariox-Proprietary", "BSD-3-Clause", "MIT", "Apache-2.0", "MIT OR Apache-2.0"},
    "bsp": {"GPL-2.0-only", "GPL-2.0-or-later"},
}
NO_COMMENT_SUFFIXES = {".json", ".patch", ".png", ".jpg", ".svg", ".ko", ".bin", ".gz"}
NO_COMMENT_NAMES = {"LICENSE"}
GPL_ID = re.compile(r"\b(A|L)?GPL-[0-9]", re.I)
PACK_FORBIDDEN_TEXT = [
    (re.compile(r"GNU (AFFERO |LESSER |LIBRARY )?GENERAL PUBLIC LICEN[CS]E", re.I), "GPL-family licence text or notice"),
    (re.compile(r"under the terms of the GNU", re.I), "GPL-family licence notice"),
    (re.compile(r"MODULE_LICENSE\s*\(\s*\"[^\"]*GPL", re.I), "GPL kernel module source"),
]
# squeekboard (GPL-3.0-or-later) layouts stay in the public OSS repo; plain mentions of the program are fine.
SQUEEKBOARD_LAYOUT = re.compile(r"(Derived from upstream Purism squeekboard|^outlines:\s*$[\s\S]*^(views|buttons):)", re.M | re.I)
PACK_FORBIDDEN_PATHS = [
    ("*.patch", "kernel patch (belongs in the public BSP)"),
    ("*.ko", "built kernel module (belongs in a BSP release)"),
    ("*.dts", "device tree (belongs in the public BSP)"),
    ("*.dtsi", "device tree (belongs in the public BSP)"),
    ("*squeekboard*", "squeekboard material (stays in the public OSS repo)"),
]
SPDX_LINE = re.compile(r"SPDX-(License-Identifier|FileCopyrightText):")
SPDX_ID = re.compile(r"SPDX-License-Identifier: ((?:[A-Za-z0-9.+-]+)(?: (?:OR|AND|WITH) [A-Za-z0-9.+-]+)*)")


def git(repo, *args, binary=False):
    out = subprocess.check_output(["git", "-C", str(repo), *args])
    return out if binary else out.decode()


def load_rules(repo):
    path = Path(repo) / "REUSE.toml"
    if not path.is_file():
        raise SystemExit(f"{path}: missing (every file needs a licence mapping)")
    return tomllib.loads(path.read_text())["annotations"]


def mapped_licence(rules, name):
    matches = []
    for rule in rules:
        paths = rule["path"] if isinstance(rule["path"], list) else [rule["path"]]
        if any(fnmatchcase(name, p) for p in paths):
            matches.append(rule)
    for rule in matches:
        if rule.get("precedence") == "override":
            return rule["SPDX-License-Identifier"]
    return matches[-1]["SPDX-License-Identifier"] if matches else None


def needs_header(path, data):
    if path.suffix in NO_COMMENT_SUFFIXES or path.name in NO_COMMENT_NAMES:
        return False
    if path.parts and path.parts[0] == "LICENSES":
        return False
    return b"\0" not in data[:8192]


def normalised(data):
    lines = [l for l in data.split(b"\n") if not SPDX_LINE.search(l.decode("utf-8", "replace"))]
    return hashlib.sha256(b"\n".join(lines).strip()).hexdigest()


def oss_hashes(oss_git, commit, skip):
    """Normalised content hash -> OSS path, for every OSS blob under 2 MB except the skipped paths."""
    listing = git(oss_git, "ls-tree", "-r", "-l", "-z", commit).split("\0")
    wanted = []
    for entry in filter(None, listing):
        meta, path = entry.split("\t", 1)
        mode, kind, oid, size = meta.split()
        if kind != "blob" or size == "-" or int(size) > 2_000_000 or int(size) < 200 or path in skip:
            continue
        wanted.append((oid, path))
    proc = subprocess.Popen(["git", "-C", str(oss_git), "cat-file", "--batch"],
                            stdin=subprocess.PIPE, stdout=subprocess.PIPE)
    def feed():
        # a writer thread: cat-file answers while we still send ids, so one thread alone would deadlock
        proc.stdin.write("".join(f"{oid}\n" for oid, _ in wanted).encode())
        proc.stdin.close()

    writer = threading.Thread(target=feed)
    writer.start()
    found = {}
    for oid, path in wanted:
        header = proc.stdout.readline().split()
        size = int(header[2])
        data = proc.stdout.read(size)
        proc.stdout.read(1)
        found.setdefault(normalised(data), path)
    writer.join()
    proc.wait()
    return found


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--policy", choices=sorted(ALLOWED), required=True)
    ap.add_argument("--repo", default=".")
    ap.add_argument("--oss-git")
    ap.add_argument("--oss-commit")
    ap.add_argument("--moved-from", default="")
    ap.add_argument("--moved-list")
    args = ap.parse_args()
    repo = Path(git(args.repo, "rev-parse", "--show-toplevel").strip())
    rules = load_rules(repo)
    allowed = ALLOWED[args.policy]
    names = [n for n in git(repo, "ls-files", "-z").split("\0") if n]
    problems = []

    oss = {}
    if args.oss_git:
        if not re.fullmatch(r"[0-9a-f]{40}", args.oss_commit or ""):
            raise SystemExit("--oss-commit must be a full 40-hex commit")
        skip = set()
        if args.moved_list:
            skip = {args.moved_from + l.strip() for l in Path(args.moved_list).read_text().splitlines()
                    if l.strip() and not l.startswith("#")}
        oss = oss_hashes(args.oss_git, args.oss_commit, skip)

    for name in names:
        path = repo / name
        if path.is_symlink() or not path.is_file():
            continue
        rel = Path(name)
        data = path.read_bytes()
        text = data.decode("utf-8", "replace")
        licence = mapped_licence(rules, name)
        if licence is None:
            problems.append(f"{name}: REUSE.toml maps no licence")
        elif licence not in allowed:
            problems.append(f"{name}: REUSE.toml licence {licence} is not allowed in a {args.policy} repository")
        if needs_header(rel, data):
            head = text[:1024]
            m = SPDX_ID.search(head)
            got = m[1] if m else None
            if not m or not re.search(r"SPDX-FileCopyrightText: \S", head):
                problems.append(f"{name}: needs both SPDX lines (licence {licence})")
            elif got != licence:
                problems.append(f"{name}: header says {got}, REUSE.toml says {licence}")
        for m in SPDX_ID.finditer(text):
            ident = m[1]
            if ident not in allowed and rel.parts[0] != "LICENSES" and name != "LICENSE":
                problems.append(f"{name}: names licence {ident}, not allowed in a {args.policy} repository")
        if args.policy == "pack":
            if data[:4] == b"\x7fELF":
                problems.append(f"{name}: built binary in the pack repository")
            for pattern, why in PACK_FORBIDDEN_PATHS:
                if fnmatchcase(name, pattern) or fnmatchcase(rel.name, pattern):
                    problems.append(f"{name}: {why}")
            # the checker and its fixtures necessarily spell out what they refuse
            if rel.parts[0] != "LICENSES" and name not in {"tools/check_licences.py", "tools/test_check_licences.py"}:
                if SQUEEKBOARD_LAYOUT.search(text):
                    problems.append(f"{name}: squeekboard layout (GPL-3.0-or-later, stays in the public OSS repo)")
                for regex, why in PACK_FORBIDDEN_TEXT:
                    hit = regex.search(text)
                    if hit:
                        line = text.count("\n", 0, hit.start()) + 1
                        problems.append(f"{name}:{line}: {why}")
                        break
                for m in GPL_ID.finditer(text):
                    line_text = text[text.rfind("\n", 0, m.start()) + 1:text.find("\n", m.start())]
                    if "SPDX-License-Identifier" in line_text:
                        problems.append(f"{name}: GPL-family SPDX identifier")
                        break
            if oss and len(data) >= 200:
                twin = oss.get(normalised(data))
                if twin:
                    problems.append(f"{name}: same content as AGPL OSS file {twin} @ {args.oss_commit[:10]}")

    for p in problems:
        print(p)
    against = f", compared with {len(oss)} AGPL OSS files @ {args.oss_commit[:10]}" if args.oss_git else ""
    print(f"licence check ({args.policy}): {len(names)} files{against}, {len(problems)} problems")
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
