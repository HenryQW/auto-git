# Releases and updates

Auto Git updates itself with Sparkle, as Rounds does (D37, UPD-1 to UPD-3). The workflows come from the `macos-app` skill's release template and run on the `xcode-27` runner.

```mermaid
flowchart LR
  push["push to main"] --> beta["beta.yml"]
  tag["tag v1.2.3"] --> release["release.yml"]
  tag --> beta
  release --> latest["release v1.2.3 (latest)<br/>AutoGit.dmg, appcast.xml"]
  beta --> pre["prerelease beta<br/>AutoGit-version.dmg, appcast.xml"]
  latest --> stable["Stable channel, cask"]
  pre --> betaUsers["Beta channel"]
```

## Make a release

1. Write the version in `VERSION` (patch bump by default) and its section in `CHANGELOG.md` (`## 0.1.1`), and commit them. An agent drafts the section from `bash Scripts/release-notes.sh v<previous> HEAD HenryQW/auto-git` and the rules at the top of `CHANGELOG.md`.
2. The user tags the commit and pushes the tag: `git tag v0.1.1 && git push origin v0.1.1`.

`release.yml` stops when the tag is not `v` and the `VERSION`, or when `CHANGELOG.md` has no section for it. It tests, imports the signing identity (`Scripts/import-identity.sh`), runs `make app`, checks `Authority=Auto Git Self-Signed`, makes `AutoGit.dmg` (`Scripts/dmg.sh`), signs the DMG and the appcast with the Sparkle key, and checks the update as an installed copy will (`Scripts/verify-update.swift`). Then it publishes the GitHub release, and with `TAP_TOKEN` it writes `Casks/auto-git.rb` in `HenryQW/homebrew-tap`.

## Beta builds

`beta.yml` runs on each push to `main` that changes more than docs, and on each `v` tag. The version is the last `v` tag and the commits since it (`0.1.0.8`), above that release and below the next. It replaces the files of the prerelease `beta`, with the DMG name versioned so an appcast never names a replaced DMG. Its notes are the commits since the last release, grouped by Conventional Commits type (`commits.yml` checks the subjects). A prerelease is never the latest release, so Stable and the cask do not change.

## The secrets

| Secret | Source |
|---|---|
| `SIGNING_CERTIFICATE_P12`, `SIGNING_CERTIFICATE_PASSWORD` | 1Password item "Auto Git code signing certificate" (`make cert`, D36) |
| `SPARKLE_ED_PRIVATE_KEY` | 1Password item "Auto Git Sparkle EdDSA key", field "private key"; its public half is `SUPublicEDKey` in `Packaging/Info.plist` |
| `TAP_TOKEN` | A fine-grained token with contents write on `HenryQW/homebrew-tap`; without it the release publishes and the tap does not change |

The user runs `Scripts/release-secrets.sh` to set the first three (it makes the Sparkle key on the first run). The 1Password account and vault come from `~/.config/app-signing.env`. Set `TAP_TOKEN` with `gh secret set TAP_TOKEN -R HenryQW/auto-git`. `tap-token.yml` checks it each Monday.

Keep the Sparkle key and the certificate. Auto Git has no Developer ID, so Sparkle accepts an update only with a signature from this key; a lost key strands every installed copy. A new certificate makes macOS ask for each permission again.

## Install from a release

macOS calls a downloaded copy damaged (no Developer ID, no notarization); the DMG has a note with the `xattr` command, and the cask removes the quarantine flag itself. Users install the cask with `brew trust --tap henryqw/tap && brew install --cask henryqw/tap/auto-git`.
