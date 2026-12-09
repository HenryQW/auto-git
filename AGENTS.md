# AGENTS.md

Auto Git: a menu bar app that runs passes of the approve and merge functions on a timer (Swift, `gh` through `Process`), edits `~/.config/auto-git/config.json`, and lists the user's own open PRs. Read this file first; open other docs only for the part you need.

## Where things are

| Need | File |
|---|---|
| What must be true now | `docs/requirements.md` |
| Why it is built this way (hard-to-reverse choices) | `docs/adr/` (one decision per file) |
| All other decisions, with options and evidence | `docs/decisions/log.md` (append only) |
| How the app should look and feel | `DESIGN.md` |
| Words and their meaning | `GLOSSARY.md` |
| Native Mac checklist for any UI change | `DESIGN.md` › Mac citizen |
| Active plans (delete when done; git keeps them) | `docs/plans/` |
| Resumable state (git-ignored) | `.context/progress.md` |

Code: `Sources/AutoGitCore` (models, storage, rules; no UI imports), `Sources/Auto Git` (SwiftUI app). Tests: `Tests/AutoGitCoreTests`.

## Build and test

- `make test`: the only way to run tests (it passes the Swift Testing plugin path).
- `make app`: builds and signs `.build/Auto Git.app` with the `Auto Git Self-Signed` identity when the keychain has it, else ad hoc with a warning. An ad hoc build loses every macOS permission (Input Monitoring, Accessibility, login items) at each rebuild.
- `make install-app`: copies the app to `~/Applications`. No root. `make install-verify` does that, opens the new build in place of the running one, and prints one line (version, signer, process, `schedulerOn`); it fails when the signer is not `Auto Git Self-Signed` or the scheduler is off. Use it after each change on `main`.
- `VERSION` holds the version; `make app` writes it into the bundle and adds Sparkle.framework (D37). No hardened runtime: Sparkle does not load with it.
- Releases (`docs/release.md`): a `v<VERSION>` tag runs `release.yml`; each push to `main` runs `beta.yml`. Only the user pushes a `v` tag, after the `CHANGELOG.md` section. `Scripts/release-secrets.sh` sets the CI secrets; only the user runs it.
- `make cert`: changes the login keychain and asks for the user's password. The identity lives in 1Password (item "Auto Git code signing certificate", account and vault in `~/.config/app-signing.env`): the script imports it when the item exists, else makes one and saves it there first; `Scripts/make-cert.sh --replace` replaces a local identity that was never saved. Agents never run it; ask the user before the first build that the user grants a permission. Never sign with another app's identity.
- Linker "search path ... not found" warnings are harmless toolchain noise.

## Toolchain and platform traps

- No SwiftUI macro plugin: `@State`, `@Entry`, `#Preview` do not compile. View state lives in an `@Observable` model that the app owns; views bind it with `@Bindable`. For a one-off value only: `private let _x = State(initialValue: ...)`, read `_x.wrappedValue`, bind `_x.projectedValue`. `@Observable`, `@Bindable`, `@AppStorage`, `@Environment` work.
- No XCTest: tests use Swift Testing (`import Testing`, `@Test`, `#expect`).
- A `MenuBarExtra` app quits when its last window closes unless `applicationShouldTerminateAfterLastWindowClosed` returns false. A menu-bar-only app sets `LSUIElement` in `Packaging/Info.plist`.
- Notifications and login items need the app run from its bundle with the signing identifier equal to the bundle ID; `make app` does that. Dev builds (other ID) have both off.
- A borderless `NSPanel` must override `canBecomeKey`, and its text field gets first responder through AppKit (`makeFirstResponder`); SwiftUI focus does not reach it.
- Key handlers in a text field let keys pass while the input method has marked text (`NSTextView.hasMarkedText()`).
- A global hotkey uses Carbon `RegisterEventHotKey`; it needs no Accessibility permission.
- SwiftUI `.inspector` grows the window; use an in-content pane when the window must not resize.
- A window made in `App.init` does not show: `NSApp` is nil there. Make windows after launch (`DispatchQueue.main.async`).
- The Settings window does not resize: SwiftUI's `Settings` window has no resizable style, whatever `windowResizability` says. The view inserts `.resizable` in its window's `styleMask` (an `NSViewRepresentable` background, in `viewDidMoveToWindow`).
- Values in a grouped `Form` show a text cursor and select: `LabeledContent` values are selectable text there. Set `.textSelection(.disabled)` on the form.
- A hover on a non-activating panel does not give the app focus, and the cooperative `NSApp.activate()` leaves the other app in front. Use `NSApp.activate(ignoringOtherApps: true)` when the app must take focus.
- A window that slides off the screen leaves a strip visible at the end: a spring has a slow tail. Slide off the screen with an ease-in; a spring is only for the slide in.
- The parent of a process is missing when that parent is a root process (such as `login` between a terminal and its shell): `proc_pidinfo` cannot read root processes. Read parents with `sysctl` `KERN_PROC_PID`, as `ps` does.
- `ViewThatFits` does not work inside toolbar items; measure the width instead.
- `windowToolbarStyle` has no effect on the `Settings` scene. Liquid Glass on the toolbar, sidebar and popovers is automatic; add none.
- In zsh, `log` is a builtin: use `/usr/bin/log show`. In agent worktrees, plain `git` can be refused: use `/usr/bin/git`.

## Rules for changes

- Follow the `macos-app` skill, and `~/Git/HenryQW/Rounds` as its production example, for updates (Sparkle, channels, cask) and design (D13).

- Public repo `github.com/HenryQW/auto-git`. Commit on `main`, run `make test`, then push `main`. Never force-push. One concern per commit.
- Public means no private data: no employer or customer names, colleague logins, internal team keys or Linear workspaces, in files or commit messages. Use placeholders (`acme`, `alice`, `ABC-1`). `make test` runs `make check-private`, which reads the private terms from the user's config and `~/.config/auto-git/private-words`.
- Smallest change that follows the existing code; match comment density and naming.
- Read `DESIGN.md` before a UI change. A specific rule (size, control, label) is a requirement line in `docs/requirements.md`, added in the same commit as the change. Change `DESIGN.md` only when the design language changes.
- Native SwiftUI and AppKit components with default styling first. No custom fonts, colours or backgrounds. A custom shape takes its spacing, radius and fills from `Sources/AutoGit/Style.swift` (`Space`, `Radius`, `Fill`, `lifted()`, `hoverFill`, `sectionLabel()`, `Color.readable`); the chip of a state is `ChipView`. `make test` runs `Scripts/check-style.sh` (and its test); a line that must break a rule says why with `// style-ok: <reason>`.
- Every interactive control has an accessibility name; destructive actions have text buttons.
- Docs, plans, reports and UI copy: ASD-STE100 Simplified Technical English, no em or en dashes.
- New decision: add a `D<n>` entry to `docs/decisions/log.md`; add an ADR only if it is hard to reverse, surprising and a real trade-off.
- Models and rules live in `AutoGitCore` with tests; views stay thin. Menus, shortcuts and toolbar buttons call the same command code.
- Design change: show up to three mockups to choose from, with one marked as recommended (fewer when fewer real options exist). Build only after the user picks one. Make them with `scripts/mockup.sh` of the `macos-app` skill, in `.context/mockups/`.
- Settings: each setting row has a one-line explanation under its name in the secondary colour. All setting labels share one maximum width, so labels and controls read as two columns.
- Capitals: Title Case for buttons, menu items, picker options, tab names and window titles; sentence case for setting names, toggle labels, explanations, hints and status text.
- Every control that reacts to a click shows a grey hover fill. Hover is grey and selection is the accent; the two never look alike.
- Say each fact once: do not repeat what a section, a filter or a colour already shows.

## Running and checking the app

- For a check, run `make run-dev` in the background. It builds "Auto Git Dev" (bundle ID `com.henryqw.auto-git.dev`, so Spotlight never opens it instead of the installed app), runs one dev build at a time, and unregisters it when it quits. Quit it by PID (`pgrep -f "Auto Git Dev.app"`), never `pkill -x`.
- Drive the app through System Events accessibility (`AXPress`, `click menu item`, `size of window 1`); it works in the background. Coordinate clicks do not land reliably. Re-resolve `window 1 of process` each time.
- Screenshots: one window only, never the full screen; delete after review. Use the scripts of the `macos-app` skill (`ui-checks.md`) with `Scripts/shots.txt` (51 shots: each page in light, dark, minimum and tall, and each state): `scripts/ui/shots.sh ".build/Auto Git Dev.app" Scripts/shots.txt <out dir> [name ...]` takes the demo windows, and `scripts/ui/same.sh <old app> <new app> Scripts/shots.txt <out dir>` gives the pixel difference of two builds. Read only the changed boxes (`<out dir>/diff`); a review of every page goes to a worker. Both stop with exit 3 while the screen is locked or the display sleeps: wait for the user, do not wake the display.
- Appearance check: launch with `--demo-appearance light` or `dark`; `-AppleInterfaceStyle Light` does not override a dark system. Never change the system appearance.
- Never send keys or move the pointer while the user is active (check `HIDIdleTime` in `ioreg -c IOHIDSystem`). Stop automatic checks while the user tests by hand. A keep-awake app (Amphetamine) can reset `HIDIdleTime` about every 61 s, so do not wait for idle to take screenshots: demo windows never take focus (WIN-4), so `open -g` launch and `screencapture -l` need no idle check.
- Demo mode (WIN-4): `--demo` shows fixed placeholder data and reads or saves no real data or settings; `--demo-scene <my-prs|dry-run|activity|merged|general|auto-approve|auto-merge|linear>` opens that page, and its window stays open. List states and window size: `--demo-open`, `--demo-select <n>`, `--demo-hover <n>`, `--demo-search <text>`, `--demo-scope dry-runs`, `--demo-size 600x508` (the minimum; a smaller size opens at the minimum), `--demo-details` (opens the selected row; use with `--demo-select`), `--demo-merged-repo <n>` (the nth Merged repo row as the filter) (WIN-4). `--demo-menu` opens the menu bar menu; capture its window (layer 101) with `screencapture -l`. Screenshots and UI checks use it, so they need no user and no real data. An inactive window hides some toolbar and title drawing (WIN-5): to check the active look, add `--demo-key`, which takes the focus, so the user agrees first. For the accent fill of a selected row only, `--demo-active-rows` needs no focus. `screencapture -l` and System Events need Screen Recording and Accessibility for the terminal; without them, ask the user.

## Never

`git push --force`; sudo; launchctl; clicking Start or Run Now, or any live pass (it approves and merges real PRs; only the user starts it); checks use Dry Run or `AutoGit --dry-run`; keychain changes; system settings changes; deleting outside the repo.
