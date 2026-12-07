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
- **GEN-3** (user) Every failed `launchctl` or `gh` command shows a plain alert or a visible error text; no error is swallowed.

## JOB: Job control

- **JOB-1** (user) The menu shows Running or Stopped from `launchctl print`, and the last run time and counts from the log.
- **JOB-2** (user) Start is `launchctl bootstrap`, Stop is `launchctl bootout`, Run Now is `launchctl kickstart -k` and is enabled only while the job is loaded.
- **JOB-3** (user) Dry Run runs the job's own command with `--dry-run` and shows the result list in a window.
- **JOB-4** The menu bar icon shows the state: `checkmark.seal.fill` running, `seal` stopped, `exclamationmark.triangle` unknown.

## SET: Settings

- **SET-1** (user) Settings edits authors, owners, the three rules, excluded base branches and the review body; Command-comma opens it.
- **SET-2** (user) Save writes `config.json` atomically and keeps unknown keys.
- **SET-3** (user) Logins are trimmed, use the GitHub login characters, and have no duplicates (case-insensitive).

## PRS: My PRs

- **PRS-1** (user) My PRs lists the user's open PRs with repo, number, title, base branch, draft, CI state and approvals, newest update first; a click opens the PR.
- **PRS-2** (user) Linear-style rows: one line, 30 pt high, neutral text, a coloured CI symbol and an approvals capsule, grey hover fill.
- **PRS-4** (user) Each row shows up to 3 Linear keys after the title as muted chips that open `https://linear.app/<linear_workspace>/issue/<KEY>`. Keys come from the title, then the head branch (case-insensitive), then the body; no duplicates; matches in non-Linear URLs and denied prefixes (UTF, SHA, ISO and similar) do not count; a non-empty `linear_team_keys` limits the teams.
- **PRS-3** (user) Refresh button (Command-R), auto refresh every 5 minutes, "Updated <time>" in the subtitle, `gh` errors in plain text.

## GH: GitHub account

- **GH-1** (user) The My PRs toolbar shows the signed-in GitHub account (round avatar, login); the menu shows the login as its first line. Source: `gh api user`, refreshed with the PR list.
- **GH-2** (user) gh not found (Homebrew paths, then PATH), gh not signed in (`gh auth status` non-zero) and other gh errors show as a native empty state in My PRs and a warning line in the menu; the fix command is selectable text with a Copy button.
- **GH-3** (user) Start and Run Now are off while gh is not found or not signed in.
