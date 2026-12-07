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
- **JOB-3** (user) Run Now runs one live pass while started. Dry Run runs one pass with no writes and shows the lines; `AutoGit --dry-run` prints them.
- **JOB-4** (user) The menu shows "Running, next pass in N min" or "Stopped", and the start time and counts (approved, merged, skipped, errors) of the last live pass in the SQLite record (JOB-6, D11). Dry runs do not change it. When the record cannot be read, the menu shows the error.
- **JOB-5** (user) Open at login is a Settings switch (`SMAppService.mainApp`).
- **JOB-6** (user) Each action (approve, merge, skip, error) is recorded the moment it finishes: one row in `~/Library/Application Support/Auto Git/auto-git.sqlite` (table `actions`, D10) and one line in the log. Dry runs add rows with `dry_run` 1 and no log line.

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

## GH: GitHub account

- **GH-1** (user) The My PRs toolbar shows the signed-in GitHub account (round avatar, login); the menu shows the login as its first line. Source: `gh api user`, refreshed with the PR list.
- **GH-2** (user) gh not found (Homebrew paths, then PATH), gh not signed in (`gh auth status` non-zero) and other gh errors show as a native empty state in My PRs and a warning line in the menu; the fix command is selectable text with a Copy button.
- **GH-3** (user) Start and Run Now are off while gh is not found or not signed in.
