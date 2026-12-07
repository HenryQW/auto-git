# PR Auto-Approve

Controls the job that approves teammates' PRs, and lists my own open PRs.

## Job

**Job**:
The launchd agent `com.henryqw.pr-autoapprove` that runs the script every 10 minutes.
_Avoid_: service, daemon

**Running / Stopped**:
Running means the job is loaded in launchd (it runs on its interval); Stopped means it is not loaded.
_Avoid_: enabled, active

**Dry run**:
The script run with `--dry-run`: it reports what it would approve and approves nothing.

## PRs

**My PRs**:
The user's own open PRs, from `gh` (author `@me`).

**Approvals**:
The number of distinct reviewers whose latest review is an approval.

**Linear key**:
A Linear issue identifier such as `ABC-3226`, found in a PR's title, branch or body.

**CI state**:
Passing, failing, pending or none, by the same rules as the script's `ci_green`.

Rules: one term per concept; the UI, the code and the docs use the same word; add a term when a new concept appears, in the same commit.
