# Auto Git

> **Auto Git is now a part of [Rounds](https://rounds.henry.wang).** This repository is archived and gets no more updates.
> Install Rounds, turn on Auto Git in Settings (the General page), then quit and remove this app.
> Your settings (`~/.config/auto-git/config.json`) and the record keep their paths, so Rounds reads them.
> The switches in the menu and Start go back to their defaults one time.

A menu bar app that automates GitHub PR chores with the `gh` CLI. While it is started, it runs a pass every 10 minutes (a setting): the approve function approves teammates' PRs that pass the rules, and the merge function (off by default) merges your own PRs when every merge condition holds. The menu has Start or Stop, Run Now, Dry Run, My PRs, Activity and Settings; each list and the settings open in one Auto Git window with a sidebar. `AutoGit --demo` shows placeholder data and uses no real data. `AutoGit --dry-run` (the executable in the bundle) prints a dry pass in a terminal.

## Requirements

- macOS 14.0 or later
- Command Line Tools (Xcode is not necessary)

## Build and test

```
make build
make test
```

## Install

Download `AutoGit.dmg` from the [latest release](https://github.com/HenryQW/auto-git/releases/latest), or run `brew trust --tap henryqw/tap && brew install --cask henryqw/tap/auto-git`. Auto Git has no Apple Developer ID, so macOS calls a downloaded copy damaged the first time: the disk image has a note with the one command that opens it. Auto Git then updates itself (Settings > General > Updates).

### Build it yourself

1. Run `make cert` one time on each Mac. It adds the `Auto Git Self-Signed` code-signing certificate to your login keychain: from 1Password when you saved it there before, else a new one that it saves to 1Password first (set `OP_VAULT`, and `OP_ACCOUNT` when you have several accounts, in `~/.config/app-signing.env`; `op` needs the 1Password desktop app integration). Every Mac then signs as the same app, so macOS permissions, notifications and login items keep working across builds. macOS asks for your login password. `make app` then uses it.
2. Run `make install-app`. It builds the app and copies it to `~/Applications`.

## What is installed where

| Item | Path |
|---|---|
| App | `~/Applications/Auto Git.app` |
| App settings | `defaults read com.henryqw.auto-git` |
| Config (sections `approve`, `merge`) | `~/.config/auto-git/config.json` |
| Pass log | `~/Library/Logs/auto-git.log` |
| Record (SQLite: passes, actions, my PRs and their changes) | `~/Library/Application Support/Auto Git/auto-git.sqlite` |
| Started state | `defaults read com.henryqw.auto-git` |

## Permissions

None. Open at login uses a login item (System Settings > General > Login Items). The app uses `gh`, which must be signed in.

## Privacy

The app keeps its data only on this Mac, in the paths above. It sends GitHub queries through `gh` (Dry Run and My PRs, every 5 minutes for the menu count). Once a day it reads the update feed of the chosen channel from GitHub (Sparkle).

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

Delete the config, log and record paths above too, if you do not keep the settings.

## License

The owner has not chosen a license yet.
