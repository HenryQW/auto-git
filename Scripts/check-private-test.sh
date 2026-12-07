#!/bin/sh
# Test for check-private.py: a fake config term in a file or a commit message fails; a clean repo passes.
set -eu
script="$(cd "$(dirname "$0")" && pwd)/check-private.py"
dir="$(mktemp -d)"
trap 'rm -rf "$dir"' EXIT
git="/usr/bin/git -C $dir/repo"
mkdir "$dir/repo"
$git init -q
$git config user.email t@example.com
$git config user.name t
$git config commit.gpgsign false
printf '{"approve": {"authors": ["carol-x"], "owners": ["corp"]}, "merge": {"method": {"other/r": "squash"}},
 "linear_workspace": "corpspace", "linear_team_keys": ["ZED"]}\n' > "$dir/config.json"
printf 'secretco\n' > "$dir/words"
check() { python3 -I "$script" --repo "$dir/repo" --config "$dir/config.json" --words "$dir/words" >/dev/null 2>&1; }

echo "ABC-1 by alice, carol-xyz, corporate" > "$dir/repo/a.txt"
$git add a.txt && $git commit -q -m "clean"
check || { echo "FAIL: clean repo flagged"; exit 1; }

for bad in "fixes zed-12" "by Carol-X" "SecretCo app" "linear.app/corpspace/x" "repo other/r"; do
  echo "$bad" > "$dir/repo/b.txt"
  if check; then echo "FAIL: not flagged: $bad"; exit 1; fi
done
rm "$dir/repo/b.txt"

$git commit -q --allow-empty -m "feat: for corp"
if check; then echo "FAIL: commit message not flagged"; exit 1; fi
echo "check-private-test: ok"
