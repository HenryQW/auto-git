# Auto Git

A menu bar app that automates GitHub PR chores with the `gh` CLI. While it is started, it runs a pass every 10 minutes (a setting): the approve function approves teammates' PRs that pass the rules, and the merge function (off by default) merges your own PRs when every merge condition holds. The menu has Start, Stop, Run Now, Dry Run, My PRs, Open Log and Settings. `AutoGit --dry-run` (the executable in the bundle) prints a dry pass in a terminal.

## Requirements

- macOS 14.0 or later
- Command Line Tools (Xcode is not necessary)

## Build and test

```
make build
make test
```

## Install

1. Run `make cert` one time. It adds the `Auto Git Self-Signed` code-signing certificate to your login keychain, so macOS permissions, notifications and login items keep working across builds. macOS asks for your login password. `make app` then uses it.
2. Run `make install-app`. It builds the app and copies it to `~/Applications`.

## What is installed where

| Item | Path |
|---|---|
| App | `~/Applications/Auto Git.app` |
| App settings | `defaults read com.henryqw.auto-git` |
| Config (sections `approve`, `merge`) | `~/.config/auto-git/config.json` |
| Pass log | `~/Library/Logs/auto-git.log` |
| Action record (SQLite, table `actions`) | `~/Library/Application Support/Auto Git/auto-git.sqlite` |
| My PRs cache | `~/Library/Caches/com.henryqw.auto-git/my-prs.json` |
| Started state, last pass | `defaults read com.henryqw.auto-git` |

## Permissions

None. Open at login uses a login item (System Settings > General > Login Items). The app uses `gh`, which must be signed in.

## Privacy

The app stores nothing of its own. It sends GitHub queries through `gh` (Dry Run and My PRs, every 5 minutes for the menu count).

## Troubleshooting

- Read the logs of the last 10 minutes:

  ```
  log show --predicate 'subsystem == "com.henryqw.auto-git"' --last 10m
  ```

## Uninstall

```
rm -rf ~/Applications/"Auto Git.app"
defaults delete com.henryqw.auto-git
```

Delete the config, log and cache paths above too, if you do not keep the settings.

## License

The owner has not chosen a license yet.
