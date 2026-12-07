#!/usr/bin/env python3
"""Fail when a tracked file or a commit message names a private term.

The repo is public. The private terms come from the user's own config, so the repo holds no list:
approve authors and owners, the owners in merge.method repos, linear_workspace, linear_team_keys,
and one extra term a line in the words file (for example an employer name).

Usage: check-private.py [--repo DIR] [--config FILE] [--words FILE]
Exit 0: clean, or no config (nothing to check). Exit 1: a match; each is printed as path:line.
"""
import argparse
import json
import os
import re
import subprocess
import sys


def terms(config_path, words_path):
    out = set()
    if os.path.exists(config_path):
        with open(config_path) as f:
            c = json.load(f)
        a, m = c.get("approve", {}), c.get("merge", {})
        out.update(a.get("authors", []) + a.get("owners", []))
        out.update(repo.split("/")[0] for repo in m.get("method", {}))
        out.update(c.get("linear_team_keys", []))
        if c.get("linear_workspace"):
            out.add(c["linear_workspace"])
    if os.path.exists(words_path):
        with open(words_path) as f:
            out.update(line.strip() for line in f if line.strip() and not line.startswith("#"))
    return {t for t in out if t}


def git(repo, *args):
    return subprocess.run(["/usr/bin/git", "-C", repo, *args], check=True, capture_output=True, text=True).stdout


def main():
    home = os.path.expanduser("~")
    p = argparse.ArgumentParser()
    p.add_argument("--repo", default=".")
    p.add_argument("--config", default=f"{home}/.config/auto-git/config.json")
    p.add_argument("--words", default=f"{home}/.config/auto-git/private-words")
    args = p.parse_args()

    found = terms(args.config, args.words)
    if not found:
        print("check-private: no config or words file, nothing to check")
        return 0
    # Whole words only, any case: "ABC" matches "abc-12" but not "abcd".
    rx = re.compile(r"(?<![A-Za-z0-9])(" + "|".join(map(re.escape, sorted(found))) + r")(?![A-Za-z0-9])", re.I)

    hits = []
    for path in git(args.repo, "ls-files", "-z", "--cached", "--others", "--exclude-standard").split("\0"):
        full = os.path.join(args.repo, path)
        if not path or not os.path.isfile(full):
            continue
        with open(full, "rb") as f:
            data = f.read()
        if b"\0" in data:
            continue  # binary
        for n, line in enumerate(data.decode("utf-8", "replace").splitlines(), 1):
            if rx.search(line):
                hits.append(f"{path}:{n}")
    log = git(args.repo, "log", "--format=%H%n%B%n%x00", "HEAD") if git(args.repo, "rev-list", "-n1", "--all").strip() else ""
    for entry in log.split("\0"):
        sha, _, body = entry.strip().partition("\n")
        if rx.search(body):
            hits.append(f"commit {sha[:7]} message")

    for h in hits:
        print(f"private term in {h}", file=sys.stderr)
    print(f"check-private: {len(found)} terms, {len(hits)} matches")
    return 1 if hits else 0


if __name__ == "__main__":
    sys.exit(main())
