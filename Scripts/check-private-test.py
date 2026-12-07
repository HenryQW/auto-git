#!/usr/bin/env python3
"""Test for check-private.py: a fake config term in a file or a commit message fails; a clean repo passes.

Python, not sh: a sandboxed runner can refuse to start a shell ("Operation not permitted").
"""
import json
import os
import subprocess
import sys
import tempfile

SCRIPT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "check-private.py")


def main():
    with tempfile.TemporaryDirectory() as d:
        repo = os.path.join(d, "repo")
        os.mkdir(repo)

        def git(*args):
            subprocess.run(["/usr/bin/git", "-C", repo, *args], check=True, capture_output=True)

        def write(name, text):
            with open(os.path.join(repo, name), "w") as f:
                f.write(text + "\n")

        def check():
            args = [sys.executable, "-I", SCRIPT, "--repo", repo,
                    "--config", os.path.join(d, "config.json"), "--words", os.path.join(d, "words")]
            return subprocess.run(args, capture_output=True).returncode == 0

        git("init", "-q")
        git("config", "user.email", "t@example.com")
        git("config", "user.name", "t")
        git("config", "commit.gpgsign", "false")
        with open(os.path.join(d, "config.json"), "w") as f:
            json.dump({"approve": {"authors": ["carol-x"], "owners": ["corp"]}, "merge": {"method": {"other/r": "squash"}},
                       "linear_workspace": "corpspace", "linear_team_keys": ["ZED"]}, f)
        with open(os.path.join(d, "words"), "w") as f:
            f.write("secretco\n")

        write("a.txt", "ABC-1 by alice, carol-xyz, corporate")
        git("add", "a.txt")
        git("commit", "-q", "-m", "clean")
        if not check():
            return "FAIL: clean repo flagged"

        for bad in ["fixes zed-12", "by Carol-X", "SecretCo app", "linear.app/corpspace/x", "repo other/r"]:
            write("b.txt", bad)
            if check():
                return f"FAIL: not flagged: {bad}"
        os.remove(os.path.join(repo, "b.txt"))

        git("commit", "-q", "--allow-empty", "-m", "feat: for corp")
        if check():
            return "FAIL: commit message not flagged"
    print("check-private-test: ok")
    return 0


if __name__ == "__main__":
    sys.exit(main())
