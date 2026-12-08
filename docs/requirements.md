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
- **GEN-2** (user) A menu bar app (`MenuBarExtra`, `LSUIElement`); installed to `~/Applications`. While the Auto Git window is open, it is a regular app: a Dock icon, Command-Tab and the app menus (D15).
- **GEN-3** (user) Every failed `gh` command or file write shows a plain alert or a visible error text; no error is swallowed.

## JOB: Passes

- **JOB-1** (user) The app runs the passes itself (no launchd job, no script). Start turns the scheduler on and runs a pass at once; Stop turns it off; the state is kept across launches.
- **JOB-2** (user) A pass runs every `interval_minutes` (default 10). Two passes never overlap. After wake, an overdue pass runs at once.
- **JOB-3** (user) Run Now runs one live pass while started. Dry Run runs one pass with no writes to GitHub and shows it on the Dry Run page (DRY-1); `AutoGit --dry-run` prints its lines and writes nothing to the record (the app is its only writer, D12).
- **JOB-4** (user) The menu shows "Running, next pass in N min" or "Stopped", and the start time and counts (approved, merged, skipped, errors) of the last live pass in the record that has an action or an error (JOB-6, D11, D12); a pass that failed before any action counts as 1 error. Dry runs do not change it. The next pass is due one interval after the start of the last live pass in the record. When the record cannot be read, the menu shows the error.
- **JOB-5** (user) Open at login is a Settings switch (`SMAppService.mainApp`).
- **JOB-6** (user) Each pass is one row in the record `~/Library/Application Support/Auto Git/auto-git.sqlite` (table `passes`, ADR 0002, D10, D12), with its trigger and the error that stopped it before any action. Each action (approve, merge, skip, error) is recorded the moment it finishes: one row in table `actions` and one line in the log. A Dry Run in the app adds a pass with `dry_run` 1 and no log line. Approve, merge and skip rows keep the PR title, the author (not on the user's own PRs) and the skip reason as JSON in `actions.data` (D16). A pass that cannot write its record does not run. At launch the app deletes dry-run passes older than 7 days and skips older than 30 days.
- **JOB-7** The record's schema version is `PRAGMA user_version`. The app migrates an older file when it opens it, and does not open a file from a newer app (clear error). A damaged file moves aside as `<path>.corrupt-<unix ts>` with its `-wal` and `-shm` files, a new file opens, and one alert names the moved file. Times are Unix seconds (UTC).

## MRG: Auto merge

- **MRG-1** (user) Off by default. Merges only the user's own open PRs when all hold: not a draft; base in `merge.bases` (default dev, develop; never staging, master or main by default, and Settings warns when one is added); CI green (no checks is not green unless `merge.allow_without_checks`); `reviewDecision` APPROVED; `mergeStateStatus` CLEAN; no unresolved review thread; `merge.require_label` when set.
- **MRG-2** (user) Merge with `gh pr merge --match-head-commit <sha>` and the repo's default method unless `merge.method` names one for the repo. Never `--admin`. `--delete-branch` only with `merge.delete_branch`.
- **MRG-3** (user) My PRs shows a PR that can merge in the Ready to merge section, and the first blocking condition at the end of each Waiting row's subtitle, in plain words ("Needs approval", "Behind base"). CI that is not green says why, from the rollup state: FAILURE or ERROR "CI failing", PENDING or EXPECTED "CI running", no checks "No checks"; the approve function's skip reason uses the same words (D23).

## SET: Settings

- **SET-1** (user) Settings is four pages of the Auto Git window: General (Schedule, Open at login, Show open PRs in the menu bar), Auto Approve and Auto Merge (each with an enabled switch), and Linear. Command-comma and Settings… open General (WIN-3).
- **SET-2** (user) Each saved change writes `config.json` atomically, sectioned, and keeps unknown keys; a flat (old) file reads as the approve section.
- **SET-3** (user) Logins are trimmed, use the GitHub login characters, and have no duplicates (case-insensitive).
- **SET-4** (user) Each Settings page starts with its title (20 pt, semibold) and one callout line in the secondary colour on what the page is for. Each setting row shows its name and, under it, an explanation in the secondary colour that fits one line at the first window size. The labels beside a control share one maximum width (240 pt), so labels and controls read as two columns; a list shows its name and explanation above the list at the full width. An empty list shows "No <list name>" in the secondary colour. A list is as tall as its rows (one row for each entry, one row for the empty state), from 1 to 6 rows; more rows scroll. While "Approve teammates' PRs" or "Merge my PRs" is off, every other row of its page shows its labels in the secondary colour and its switches in grey, and stays editable; the switch's explanation is "Off: the settings below have no effect.". Team keys show the same while Workspace is empty. "Approve PRs with no checks" is disabled while "Require green CI" is off. The page title and the rows start at 40 pt, as the list sections do (LST-2).
- **SET-5** (user) Each change saves at once: a switch, a stepper, a picker, and an add or a remove in a list. Settings has no Save or Revert button and no Command-S. A value that is not valid is not saved: a line under its field, in the secondary colour with `exclamationmark.triangle`, names the problem, and the field keeps the text. Undo and Redo (Command-Z, Command-Shift-Z, Edit menu) step through the saved changes; each step writes `config.json`. Demo mode writes no file. Opening the window reads `config.json` again; a change on disk clears Undo. Open at login applies at once (JOB-5).
- **SET-6** (user) A text field (Pass every, Review body, Required label, Workspace) saves when the user presses Return or the field loses focus, not on each key; Quit saves a valid value that is in a field. Quit asks nothing: no setting waits for a save.

## PRS: My PRs

- **PRS-1** (user) My PRs lists the user's open PRs in the sections Ready to merge, Waiting and Drafts (from the merge rules), newest update first in each. A row shows the CI mark, the title, the repo and number, the base branch, the first blocking condition (MRG-3), the age and the approvals; a draft has a grey title and no approvals mark.
- **PRS-2** (user) Rows of the shared list (LST-2). The CI mark: a green dot passing, a red cross failing, a blue dotted ring running, a grey ring no checks.
- **PRS-4** (user) Each row shows up to 3 Linear keys under its age as grey marks that open `https://linear.app/<linear_workspace>/issue/<KEY>`; with no workspace (the default) no keys show. Keys come from the title, then the head branch (case-insensitive), then the body; no duplicates; matches in non-Linear URLs and denied prefixes (UTF, SHA, ISO and similar) do not count; a non-empty `linear_team_keys` limits the teams.
- **PRS-3** (user) Refresh button (Command-R), "Updated <time>" in the subtitle, `gh` errors in plain text. Auto refresh runs when the last fetch (a refresh or a pass) is 5 minutes old, or after a saved setting changes. Opening My PRs refreshes when the data is more than 1 minute old or the last fetch failed.
- **PRS-5** At launch My PRs shows the open PRs and the time of their last save from the record (table `pull_requests`, D12) until the first refresh. Each successful fetch saves the open PRs: a stored PR that is no longer open becomes `left`, and a PR that the app merged becomes `merged`. Each change of state, CI, approvals, merge state, draft or head commit of a stored PR adds one `pr_events` row; the first sight of a PR adds none.
- **PRS-6** (user) The row menu of a PR with failing CI has Rerun Failed Jobs, which is also an inline row button (`arrow.clockwise`, LST-3) and Command-Shift-R on the selected row. It reruns the failed jobs (`gh run rerun --failed`) of each failed, timed-out or cancelled GitHub Actions run on the head commit, then refreshes My PRs after 5 s. An alert names a failed `gh` call, or says that no failed Actions run exists (the failed check comes from another service).

- **PRS-7** (user) The row menu of a PR whose merge state is BEHIND has Update Branch, which is also an inline row button (`arrow.triangle.branch`, LST-3). It runs `gh pr update-branch <number> -R <repo>` (a merge commit, the gh default; never `--rebase`), then refreshes My PRs after 5 s. A failed call shows the alert "Could Not Update the Branch" with the gh message (D23).

## GH: GitHub account

- **GH-1** (user) The My PRs toolbar shows the signed-in GitHub account (round avatar, login); the menu shows the login as its first line. Source: `gh api user`, refreshed with the PR list.
- **GH-2** (user) gh not found (Homebrew paths, then PATH), gh not signed in (`gh auth status` non-zero) and other gh errors show as a native empty state in My PRs and a warning line in the menu; the fix command is selectable text with a Copy button.
- **GH-3** (user) Start and Run Now are off while gh is not found or not signed in.
- **GH-4** One GraphQL call per pass or refresh (D19). PR bodies (for Linear keys, PRS-4) are asked in that call only at the first fetch after launch, in Dry Run and in `AutoGit --dry-run`. Other fetches ask bodies only for new or edited PRs (`lastEditedAt`), with one extra call then. Teammates' CI is the check rollup state.

## WIN: Auto Git window

- **WIN-1** (user) One "Auto Git" window (D15): `Window` id `main`, 880 x 560 pt at first, resizable from a 600 x 452 pt window (400 pt under the toolbar; the sidebar's head, pages and foot show with no scrolling), a `NavigationSplitView` with a 230 pt sidebar. Sidebar sections: "Pull requests" (My PRs with the open PR count as a badge, Dry Run, Activity, Merged) and "Settings" (General, Auto Approve, Auto Merge, Linear).
- **WIN-2** (user) The sidebar head shows the app icon (32 pt), "Auto Git" and the version. Its foot shows Report a Bug (its icon and text aligned with the sidebar items), which opens a new issue on github.com/HenryQW/auto-git with the Auto Git and macOS versions, and the author line.
- **WIN-3** (user) The View menu opens My PRs (Command-1), Dry Run (Command-2), Activity (Command-3) and Merged (Command-4); Settings… in the app menu (Command-comma) opens General. The menu bar menu's items call the same command.
- **WIN-4** Demo mode: `--demo` shows placeholder data (owner acme; alice, bob, carol; keys like ABC-12), runs no `gh`, writes nothing to GitHub, and reads or saves no real data or settings (its record is a new file in the temp folder); Settings show no config path. `--demo-scene <my-prs|dry-run|activity|merged|general|auto-approve|auto-merge|linear>` opens that page after launch, and the window stays open. The demo record holds 142 merges of the last 90 days in 10 repos, so Merged fetches nothing. `--demo-appearance light|dark` sets the appearance. `--demo-scope dry-runs`, `--demo-open`, `--demo-select <n>`, `--demo-hover <n>`, `--demo-search <text>` and `--demo-size <w>x<h>` set the list state and the window size (else 880 x 560), so checks need no clicks. Demo windows open without taking focus, so a screenshot check never takes the user's keystrokes.

## LST: Shared list

- **LST-1** (user) My PRs, Dry Run and Activity use one list view: the toolbar title and subtitle, a search field (Command-F; no match shows the native search empty state), the page's one primary action; sections whose header (a chevron, a tracked caption title, a count or a note) folds them on a click. When the header does not fit one line, the note moves under the title. While a search runs, the matching rows behind a fold line show without the fold line.
- **LST-2** (user) Rows follow the Rounds anatomy: a 12 pt state mark at 40 pt (a wider symbol shrinks to fit), the title (body, medium, one line) at 60 pt, the subtitle (caption, secondary; two lines for an error), the time (caption2, monospaced) and grey marks under it. At narrow widths the time and the marks move under the subtitle, in one line at the leading edge. Colour is only on the mark (DESIGN.md P4); hover is a grey fill (primary at 8 %); selection is the accent with white text.
- **LST-3** (user) A click selects a row and the arrow keys move the selection. Return or a double-click opens the PR; Command-C copies its link. The row menu has Open on GitHub, Copy Link and Open <key> in Linear, then the page's own items (PRS-6, PRS-7) with their shortcuts. A page item with a symbol is also an icon button at the end of the row's text while the pointer is on the row or the row is selected; it has its title as the tooltip and the VoiceOver name, and the text gives it room, so the time keeps its column (D23).

## DRY: Dry Run

- **DRY-1** (user) Sections Would merge, Would approve, Skipped (folded) and Errors. A function that is off says so once in its section header ("Auto approve is off"), as a link that opens its Settings page (Auto Approve or Auto Merge) in the same window, and its marks are grey. The link is beside the fold button, not in it, and moves under the title when the header does not fit one line (D20, D23). An error that stops the dry run is one red row in Errors. Run Again (Command-R) runs it again. A line at the bottom says that a dry run writes nothing.

## ACT: Activity

- **ACT-1** (user) Activity replaces Open Log. It shows the last 100 passes in the record, newest first, one section a pass with its time, trigger and counts; the scope (Live or Dry Runs) is a segmented control in the toolbar, and a Dry Runs header has no trigger. Approvals, merges and errors are rows; skips are behind one fold line; a pass with only skips is folded; a pass error is one red row. A row shows its time only when its minute is not the pass time in the header. Two or more finished passes in a row with no approve, merge or error row and no pass error share one folded section: "<first time> to <last time>" (the day only once when both are on one day, "Today at 3:24 PM to 4:24 PM"), with the note "N passes, nothing to do" and one row a pass (a grey skipped mark, "<time> · <trigger>", "N skipped", no link). A single such pass between other passes, and a pass that has not finished, keep their own section (D23). Rows written before passes stored the PR facts (JOB-6) show "repo #number" as the title and the log line as the subtitle.

## MGD: Merged

- **MGD-1** (user) Merged (D22) shows the PRs that the user merged in a range: 30 Days, 90 Days or 1 Year (a segmented control in the toolbar, 90 Days at first), with Refresh (Command-R). The subtitle is "Updated <time>" (with the date when it is not today), or "<repo> · N in <range>" while a repo filter is on. Under the toolbar: the numbers (merged, repos, median open to merge, per week; monospaced digits; no repo count while a repo filter is on), the "Merged per week" bar chart (one bar a week, weeks start on the locale's first weekday, an empty week is 0, accent colour only) and "Merged per repo": by count then name, the top 5 repos, then one "N more" row, each with its name, a bar and its count. A bar is the accent; it is grey for the "N more" row and, while a repo filter is on, for the other repos. A click on a repo row filters the numbers and the week chart to that repo; a second click, or Escape, clears it; the arrow keys move it. Return or a double-click opens `https://github.com/pulls?q=is%3Apr+is%3Amerged+author%3A%40me+repo%3A<repo>+merged%3A%3E%3D<range start>`; the row menu has the same two actions. A repo row has the grey hover fill; the charts and rows have accessibility labels with their numbers. Loading shows a progress view, a gh problem the GH-2 empty state, an error its text (GEN-3), and a range with no merge "No Merged PRs".
- **MGD-2** The record keeps the merges in table `merged_prs` (repo, number, title, url, created_at, merged_at; key repo and number) and the time span that the table covers in `merged_sync` (one row: since, until, fetched_at). Schema version 3 adds both. A fetch saves each merge again (upsert) and grows the span. At launch the app deletes merges older than 400 days, and the span then starts at that day.
- **MGD-3** A fetch searches `is:pr is:merged author:@me merged:<from>..<to>` with `gh api graphql`, 100 PRs a page, and no PR bodies. GitHub search lists at most 1000 hits, so a window with more than 1000 hits is asked in two halves. Opening Merged fetches only when the last fetch of the recent merges is more than 1 hour old; Refresh always fetches. A fetch asks only the spans that the record lacks: the span before `since` when the range needs it, and from one day before `until` to now. A change of range reads the record and fetches only a missing older span. Demo mode runs no `gh`.

## MNU: Menu

- **MNU-1** (user) The menu bar menu shows the GitHub account, the state and the last pass, then one Start or Stop item whose title changes, Run Now, Dry Run (runs one and opens Dry Run), "My PRs: <counts>" (opens My PRs), Activity, Settings… (Command-comma) and Quit. Its items have no colour.
- **MNU-2** (user) The General setting "Show open PRs in the menu bar" (off by default, applies at once, kept across launches in user defaults) shows the count of the user's open PRs after the menu bar icon, in monospaced digits with no colour (D18). The count shows only when the PRs are known (PRS-5): not before the first load and not while gh or the record fails. VoiceOver reads it as "N open PRs". Demo mode shows it.
