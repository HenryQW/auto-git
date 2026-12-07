# PR Auto-Approve

A menu bar app for the PR auto-approve job. The menu shows if the launchd job runs and what its last run did, and has Start, Stop, Run Now, Dry Run, Open Log and Settings. Settings edits the job's `config.json`. The My PRs window lists your own open PRs with CI state and approvals. The app does not approve anything itself; the job does.

## Requirements

- macOS 14.0 or later
- Command Line Tools (Xcode is not necessary)

## Build and test

```
make build
make test
```

## Install

1. Run `make cert` one time. It adds the `PR Auto-Approve Self-Signed` code-signing certificate to your login keychain, so macOS permissions, notifications and login items keep working across builds. macOS asks for your login password. `make app` then uses it.
2. Run `make install-app`. It builds the app and copies it to `~/Applications`.

## What is installed where

| Item | Path |
|---|---|
| App | `~/Applications/PR Auto-Approve.app` |
| App settings | `defaults read com.henryqw.pr-autoapprove.app` |
| Job config (read and written) | `~/.config/pr-autoapprove/config.json` |
| Job log (read only) | `~/Library/Logs/pr-autoapprove.log` |
| launchd job (loaded and unloaded, never changed) | `~/Library/LaunchAgents/com.henryqw.pr-autoapprove.plist` |

## Permissions

None. The app uses `gh`, which must be signed in.

## Privacy

The app stores nothing of its own. It sends GitHub queries through `gh` (Dry Run and My PRs, every 5 minutes for the menu count).

## Troubleshooting

- Read the logs of the last 10 minutes:

  ```
  log show --predicate 'subsystem == "com.henryqw.pr-autoapprove.app"' --last 10m
  ```

## Uninstall

```
rm -rf ~/Applications/"PR Auto-Approve.app"
defaults delete com.henryqw.pr-autoapprove.app
```

The job files above belong to the job, not to the app. Keep them.

## License

The owner has not chosen a license yet.
