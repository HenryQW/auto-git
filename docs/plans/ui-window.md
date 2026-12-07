# Plan: one window, one list view (D15)

Goal: every list and setting in one "Auto Git" window with a sidebar, one reusable list view, and an Activity page that reads SQLite and replaces Open Log. Mockup A in `.context/mockups/index.html` (local, git-ignored) and the scan in `.context/mockups/scan.md` are the reference. Delete this plan when done.

## Slice 1: window, list view, Activity (one commit): done

Done 2026-12-08. Choices the plan did not settle: D16. Requirements: WIN, LST, DRY, ACT, MNU.


- Demo mode first (AGENTS.md): `--demo` shows fixed placeholder data (owner acme, alice, bob, carol, ABC-12), reads and writes no real data or settings, runs no `gh`; `--demo-scene <my-prs|dry-run|activity|settings>` opens that page, and the window stays open.
- One `Window("Auto Git", id: "main")` with `NavigationSplitView`: sidebar sections "Pull requests" (My PRs, Dry Run, Activity) and "Settings" (the current Settings form as one page in this slice). Sidebar 230 pt: head with the app icon, name and version; foot with Report a Bug (opens a new GitHub issue on HenryQW/auto-git) and the author line. Remove the Dry Run and My PRs `Window` scenes. Keep the `Settings` scene only as a route: Command-comma opens the main window on Settings.
- Activation: `.regular` while the main window is open (Dock icon, Command-Tab), `.accessory` after it closes.
- `PRListView`: toolbar (title, subtitle, search Command-F, one primary action), sections that fold with a count, rows that select (arrow keys), open (Return or double-click), copy the URL (Command-C) and have a row menu (Open, Copy Link). `ContentUnavailableView` for empty and no-search-result.
- `PRRow`: one model type that each page maps its data to: mark (symbol, colour, VoiceOver name), title, subtitle (reason), time, grey marks (approvals, Linear keys) under the time. Rounds row anatomy and spacing (Rounds `DESIGN.md`).
- My PRs: sections Ready to merge, Waiting, Drafts (from `MergeRules.block`); mark is CI; the subtitle is the first blocking condition. Toolbar: Refresh (Command-R), the account (GH-1). The layout adapts at narrow widths: time and marks move under the text.
- Dry Run: sections Would merge, Would approve, Skipped (folded), Errors; rows open the PR; Run Again (Command-R). A function that is off says so once in its section header, and its marks are grey.
- Activity: one section a pass from `passes(limit:)` (time, trigger, counts), rows from `actions(passID:)`; skips fold; a pass error is one red row. Scope: Live, Dry Runs. Passes store `{title, author}` in `actions.data` for approve, merge and skip rows (add `title` to the approve search query if it is missing); old rows show "repo #number" as the title.
- Menu: no colour on items; one Start or Stop item whose title changes; the PR count once; items open pages (My PRs, Dry Run runs and opens Dry Run, Activity in place of Open Log, Settings).
- Tests: the mapping from each data source to row sections and marks, in `AutoGitCore`.

## Slice 2: Settings pages (one commit): done

Done 2026-12-08. Choices the plan did not settle: D17. Requirements: SET-1, SET-4, SET-5, WIN-1, WIN-3, WIN-4.


- Sidebar Settings pages General (Schedule, Open at login), Auto Approve, Auto Merge, Linear, each with a 20 pt semibold title and one callout line. Labels share one width; each row has its one-line explanation.
- Save and Revert show only while a change is unsaved (Command-S). Open at login applies at once.
- General has no Updates group yet; the Sparkle slice adds it.

## Out of scope

Sparkle and Updates, notifications, update branch, staging tracker, CI rerun.
