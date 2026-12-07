# Requirements

What must be true now.

- **This file:** what. Edit a line in place when a requirement changes; never keep a replaced line.
- **Decision log** (`docs/decisions/log.md`): why, with the options. Append only. A line here may name its D-number.
- **ADRs** (`docs/adr/`): why, for the few choices that are hard to reverse.

Rules:

- Read this file before a UI change. Do not break a line without the user's approval.
- Add or edit the line in the same commit as the change.
- IDs are stable: a new line takes the next free number in its area; a removed line's ID is not used again.
- "(user)" marks a requirement the user asked for or picked.

## GEN: General

- **GEN-1** (user) The app runs on macOS 14.0 or later and builds with Command Line Tools only (ADR 0001).
- **GEN-2** (user) Menu bar only (`MenuBarExtra`, `LSUIElement`); installed to `~/Applications`.
- **GEN-3** (user) Every failed `gh` command or file write shows a plain alert or a visible error text; no error is swallowed.

## JOB: Passes

- **JOB-1** (user) The app runs the passes itself (no launchd job, no script). Start turns the scheduler on and runs a pass at once; Stop turns it off; the state is kept across launches.
- **JOB-2** (user) A pass runs every `interval_minutes` (default 10). Two passes never overlap. After wake, an overdue pass runs at once.
- **JOB-3** (user) Run Now runs one live pass while started. Dry Run runs one pass with no writes to GitHub and shows the lines; `AutoGit --dry-run` prints them and writes nothing to the record (the app is its only writer, D12).
- **JOB-4** (user) The menu shows "Running, next pass in N min" or "Stopped", and the start time and counts (approved, merged, skipped, errors) of the last live pass in the record that has an action or an error (JOB-6, D11, D12); a pass that failed before any action counts as 1 error. Dry runs do not change it. The next pass is due one interval after the start of the last live pass in the record. When the record cannot be read, the menu shows the error.
- **JOB-5** (user) Open at login is a Settings switch (`SMAppService.mainApp`).
- **JOB-6** (user) Each pass is one row in the record `~/Library/Application Support/Auto Git/auto-git.sqlite` (table `passes`, ADR 0002, D10, D12), with its trigger and the error that stopped it before any action. Each action (approve, merge, skip, error) is recorded the moment it finishes: one row in table `actions` and one line in the log. A Dry Run in the app adds a pass with `dry_run` 1 and no log line. A pass that cannot write its record does not run. At launch the app deletes dry-run passes older than 7 days and skips older than 30 days.
- **JOB-7** The record's schema version is `PRAGMA user_version`. The app migrates an older file when it opens it, and does not open a file from a newer app (clear error). A damaged file moves aside as `<path>.corrupt-<unix ts>` with its `-wal` and `-shm` files, a new file opens, and one alert names the moved file. Times are Unix seconds (UTC).

## MRG: Auto merge

- **MRG-1** (user) Off by default. Merges only the user's own open PRs when all hold: not a draft; base in `merge.bases` (default dev, develop; never staging, master or main by default, and Settings warns when one is added); CI green (no checks is not green unless `merge.allow_without_checks`); `reviewDecision` APPROVED; `mergeStateStatus` CLEAN; no unresolved review thread; `merge.require_label` when set.
- **MRG-2** (user) Merge with `gh pr merge --match-head-commit <sha>` and the repo's default method unless `merge.method` names one for the repo. Never `--admin`. `--delete-branch` only with `merge.delete_branch`.
- **MRG-3** (user) My PRs shows "Ready to merge" or the first blocking condition for each row.

## SET: Settings

- **SET-1** (user) Settings has one section a function (auto approve, auto merge), each with an enabled switch, plus Schedule and Linear; Command-comma opens it.
- **SET-2** (user) Save writes `config.json` atomically, sectioned, and keeps unknown keys; a flat (old) file reads as the approve section.
- **SET-3** (user) Logins are trimmed, use the GitHub login characters, and have no duplicates (case-insensitive).

## PRS: My PRs

- **PRS-1** (user) My PRs lists the user's open PRs with repo, number, title, base branch, draft, CI state and approvals, newest update first; a click opens the PR.
- **PRS-2** (user) Linear-style rows: one line, 30 pt high, neutral text, a coloured CI symbol and an approvals capsule, grey hover fill.
- **PRS-4** (user) Each row shows up to 3 Linear keys after the title as muted chips that open `https://linear.app/<linear_workspace>/issue/<KEY>`; with no workspace (the default) no keys show. Keys come from the title, then the head branch (case-insensitive), then the body; no duplicates; matches in non-Linear URLs and denied prefixes (UTF, SHA, ISO and similar) do not count; a non-empty `linear_team_keys` limits the teams.
- **PRS-3** (user) Refresh button (Command-R), auto refresh every 5 minutes, "Updated <time>" in the subtitle, `gh` errors in plain text.
- **PRS-5** At launch My PRs shows the open PRs and the time of their last save from the record (table `pull_requests`, D12) until the first refresh. Each successful fetch saves the open PRs: a stored PR that is no longer open becomes `left`, and a PR that the app merged becomes `merged`. Each change of state, CI, approvals, merge state, draft or head commit of a stored PR adds one `pr_events` row; the first sight of a PR adds none.

## GH: GitHub account

- **GH-1** (user) The My PRs toolbar shows the signed-in GitHub account (round avatar, login); the menu shows the login as its first line. Source: `gh api user`, refreshed with the PR list.
- **GH-2** (user) gh not found (Homebrew paths, then PATH), gh not signed in (`gh auth status` non-zero) and other gh errors show as a native empty state in My PRs and a warning line in the menu; the fix command is selectable text with a Copy button.
- **GH-3** (user) Start and Run Now are off while gh is not found or not signed in.
