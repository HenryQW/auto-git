# Decision log

Append only. One entry per decision: `D<n>`, date, the question, the options, the choice, and the evidence.

## D1: Command Line Tools only

- Question: build with Xcode or with SwiftPM on Command Line Tools?
- Choice: SwiftPM and `make` on Command Line Tools (ADR 0001).

## D2: One GraphQL call for My PRs

- Question: `gh search prs` plus one `gh pr view` per PR, or one `gh api graphql` search?
- Choice: one GraphQL search query (`MyPullRequests.query`), probed read-only on 2026-12-07. Limit: first 100 PRs and 100 checks per PR.

## D3: Refresh My PRs always, not only while the window is open

- Question: the menu shows a PR count, so the data must exist without the window.
- Choice: one app-wide refresh every 5 minutes, plus one when the window opens and on Refresh.

## D4: No demo mode

- Question: the template asks for `--demo` before UI checks.
- Choice: skipped. The app reads real data only, and a check never needs Start. Add it when screenshots must not show real data.

## D5: Ad hoc signing

- Choice: `make app` signs ad hoc. The app needs no macOS permission, so a new signature at each build loses nothing.

## D6: Linear keys from PR text, not from the Linear API

- Question: ask Linear for issues linked to each PR, or read keys from the PR's own text?
- Choice: read the title, head branch and body (one GraphQL query, no Linear token). Config keys `linear_workspace` (default `acme`) and `linear_team_keys`; the script ignores both.
