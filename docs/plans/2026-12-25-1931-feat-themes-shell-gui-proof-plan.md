---
title: "Fantasma: Themes, Work That Survives, and Real GUI Proof - Plan"
type: feat
date: 2026-12-25
artifact_contract: ce-unified-plan/v1
product_contract_source: ce-plan-bootstrap
execution: code
---

# Fantasma: Themes, Work That Survives, and Real GUI Proof - Plan

## Goal Capsule

- **Objective:** A person can pick any bundled theme and see it work, start a long command in the float, click away without losing it, and be told when it finishes.
- **Means:** Run the GUI walkthrough on hosted macOS runners first (KTD1), then fix the theme catalog (KTD2), load the engine's zsh integration (KTD3), and put one "is a command running" answer behind hide, close, quit and notify (KTD4).
- **Authority hierarchy:** Requirements R1-R16 win on behavior, KTD1-KTD6 on mechanism. Units carry only local deltas.
- **Stop conditions:** Stop and report if a step needs an Apple account, signing or a release, if the engine rejects a planned setting, or if `release-health` fails on the release age rule under Risks.
- **Execution profile:** Four PRs, merged in order, because each one bumps `VERSION` and most touch `AppDelegate.swift`. The app does not build on Linux, so hosted macOS CI builds and proves it.
- **Finisher:** `ce-work` implements, runs `ce-code-review`, and merges each PR once review and every check are clean. Merging to `main` publishes nothing: `release.yml` runs only by hand. Publishing is the owner's step.

---

## Product Contract

### Summary

Fantasma ships 485 themes its docs call unusable, ends the float's shell on any click elsewhere, and never learns the current directory from a stock zsh.
This plan fixes those, adds a finished-command notice, and proves it all with real keystrokes on every PR.

### Problem Frame

Read at `af10792`, the head of `main`, `VERSION` 0.4.33, with engine package `libghostty-spm` 1.6.20261003.

- **Themes.** `docs/configuration.md` calls the catalog empty at runtime, but in the pinned source `GhosttyThemeCatalog.allThemes` is a static list of 485, matched by exact name. `FantasmaCLI.printThemes` uses `search("")`, and Foundation's `String.contains("")` is false, which would explain the empty output. That cause is inferred, not run. `Solarized Light`, used in the config template and tests, is not a catalog name and silently gives the engine default.
- **Lost work.** `clear_on_open` defaults to true, and `AppDelegate.hide()` then calls `releaseFloatSurface()`. Clicking another window, Cmd+W or opening Settings ends whatever the float was running.
- **Directory.** `LastWorkingDirectory` depends on OSC 7. The engine picks its shell integration from the command's first word, and `TerminalSurface.surfaceCommand` always starts with `/bin/sh -c`, so none loads and a stock zsh reports nothing. The unit test feeds the directory in by hand.
- **Proof.** `docs/ROADMAP.md` marks flows 2-6 of `scripts/e2e.sh` as pending because CI was believed to lack Accessibility permission. GitHub's image script `configure-tccdb-macos.sh` grants it to `/bin/bash` and `/usr/bin/osascript`.

### Requirements

**Themes and appearance**

- R1. `fantasma +list-themes` prints every bundled theme name, sorted, one per line.
- R2. Theme names match without regard to case or extra spaces, from `fantasma.conf` and from an imported Ghostty config.
- R3. An unknown theme name is reported by `+show-config` with up to three close names, and Dracula is used instead of the engine default.
- R4. Settings lets a person search themes, see each one's colors before choosing, set one theme or a light and dark pair, and set font size and family.

**Shell awareness**

- R5. With a stock zsh, a new tiled window and the next float open in the directory of the terminal the person last used.
- R6. Cmd+Up and Cmd+Down move between prompts in zsh.
- R7. The person's own zsh startup files, prompt, `ZDOTDIR` and cursor shape behave as before, and `shell_integration = false` turns the feature off.
- R8. An idle tiled window's title names its directory, and a busy one names its command. The float's title stays `fantasma-float`.

**Work that survives**

- R9. Hiding the float by any route never ends a running command. The same terminal is there on the next summon.
- R10. Once the command is done and has been seen, `clear_on_open` clears the float on the next hide, as today.
- R11. Closing a tiled window or quitting while a command runs asks once, and names the command.
- R12. A command that ran 10 seconds or longer and ends while its terminal is not focused raises a macOS notification with the result and duration. Clicking it brings that terminal forward. `notify_after` sets the seconds and `0` turns it off.

**Polish and structure**

- R13. Find, zoom, clear and prompt movement appear in the menu bar with their shortcuts.
- R14. Hidden and covered windows do not poll every half second.

**Proof**

- R15. Every PR runs the packaged app on a hosted Mac with real keystrokes: hotkey, typing, Find, zoom, focus loss, tiled windows and Settings. Screenshots are kept.
- R16. The updater's download, checksum, version and signature steps are tested with real archives.

### Key Decisions

- **Keep a running command alive even when `clear_on_open` is true.** (planner's proposal) The setting is about starting clean, not about losing work. Governs R9, R10.
- **Notify only for unfocused terminals, and never show the command line.** (planner's proposal) Command text can hold private values, and notices show on the lock screen. Governs R12.

### Key Flows

- F1. Start, click away, come back. Covers R9, R10, R12. A person runs a long build in the float and clicks their editor. The float hides, the build goes on and ends, and a notification shows the result. Clicking it summons the same float with its output.

### Acceptance Examples

- AE1. Covers R2, R3. `theme = catppuccin mocha` gives Catppuccin Mocha. `theme = Solarized Light` gives Dracula, and `+show-config` suggests `iTerm2 Solarized Light`.
- AE2. Covers R9, R10. Given `clear_on_open = true` and `sleep 30; touch done` running in the float, hiding it leaves the command running and `done` appears. Summoning shows the same terminal. Hiding it at the prompt then clears it.
- AE3. Covers R9. Given `command = tmux attach` in the config, hiding follows `clear_on_open` exactly as today.
- AE4. Covers R5, R7. Given a `ZDOTDIR` with its own `.zshrc`, that file runs, `ZDOTDIR` still points to it inside the shell, and `cd` in one window decides where the next one opens.

### Scope Boundaries

- Releases, tags, the Homebrew tap, signing and notarization belong to the owner.
- IPC, launch arguments and clipboard policy. Report anything found there privately to the owner.
- Automatic integration for other shells. Document the manual `source` line for bash.
- Tabs, splits, link hints, link previews, and upgrading `libghostty-spm`.

### Open Questions

Deferred. None blocks the work.

- Should keeping a running command alive have its own setting? Default: no, always on.
- Finish notices on by default, at 10 seconds? Default: yes.
- Should `clear_on_open` default to false? Default: leave it true.

---

## Planning Contract

### Key Technical Decisions

- KTD1. **Run `scripts/e2e.sh` in a hosted `macos-26` job before changing behavior.** `build-test` uploads the app as a `ditto` ZIP; a new `gui-e2e` job unpacks and drives it. Pin both to `macos-26`, as `release.yml` does. If the keystroke preflight fails there, keep the job red and report. Never turn it into a skipped pass.
- KTD2. **Read `GhosttyThemeCatalog.allThemes` directly, behind one `ThemeCatalog` type.** The CLI, `TerminalSurface.resolvedTheme` and Settings all use it. First commit a test that `allThemes.count` is over 400 and let CI settle the claim. If it really is empty, ship U4's lookup and diagnostics, drop U5's picker, and report.
- KTD3. **Force the engine's own zsh integration.** Add `shell-integration = zsh` and `shell-integration-features = no-cursor` to the builder in `TerminalSurface.init`, only when the login shell's basename is `zsh` and no custom command is set. The engine then sets `ZDOTDIR` and keeps the old one in `GHOSTTY_ZSH_ZDOTDIR`, which the packaged `.zshenv` restores. `no-cursor` keeps the block cursor. The engine already binds Cmd+Up and Cmd+Down, so R6 needs only the prompt marks. Never write to the person's dotfiles.
- KTD4. **One `ForegroundActivity` per `TerminalSurface`.** It wraps the pure policy in `BusyTitle.hasRunningCommand`. Each OSC 7 report means a prompt is showing, so it locks the shell pid then. Without a lock, only a foreground name that is not the login shell, `sh`, `bash` or `login` counts as running. A surface with a custom command never counts as running, which gives AE3.
- KTD5. **Finished commands come from `TerminalSurfaceCommandFinishedDelegate`.** It gives exit code and duration once KTD3's prompt marks exist. A pure `FinishNotice` decides from duration, threshold and focus. A small protocol wraps `UNUserNotificationCenter`, which traps outside an app bundle, as in `swift test`. Ask permission only when the first notice is due. If denied, use the bell path in `terminalDidRingBell`.
- KTD6. **Confirm quit with `.terminateLater` and `AppDelegate.runOutsideMainQueue`.** A plain modal would stall terminals and IPC. Skip it when `handedOffToUpdate` is true: the updater already asked.

### Risks & Dependencies

| Risk | Mitigation |
| --- | --- |
| `check-release-drift.py` fails once `VERSION` is more than one patch ahead of a release over 7 days old. v0.4.32 came out on 2026-12-25, so any `VERSION` of 0.4.34 or later turns red after 2027-01-01 unless a newer release exists | Land the PRs before then. If it turns red for this, stop merging and report that a release is due. Never change the check |
| Flows 2-6 of `scripts/e2e.sh` have never passed on record | Expect script fixes in U1 |
| macOS refuses activation on a runner, so a window shows but is not key | Log active and key state on failure. Test the app's own summon, not `osascript` activation |

### Sources

- `AGENTS.md`, `docs/local-gui-smoke.md` and `docs/RELEASING.md`.
- `Lakr233/libghostty-spm` at tag `1.6.20261003`: `GhosttyThemeCatalog.swift`, `TerminalSurfaceViewDelegate.swift`, and `shell-integration/zsh/.zshenv`.
- `actions/runner-images`: `images/macos/scripts/build/configure-tccdb-macos.sh`.

---

## Implementation Units

### PR1: Drive the real app in CI

Waits on: nothing.

### U1. Hosted GUI walkthrough

- **Goal:** The existing walkthrough runs on every PR.
- **Requirements:** R15
- **Dependencies:** none
- **Files:** `.github/workflows/ci.yml`, `scripts/e2e.sh`, `scripts/smoke.sh`, `docs/local-gui-smoke.md`, `VERSION`
- **Approach:** Per KTD1. Open a draft PR with only the job first and read its real output before editing flows. Run `screencapture` after each flow and on failure; upload images, `fantasma.log` and crash reports with `if: always()`. Fold the cases of `smoke.sh` into `e2e.sh`, and keep `smoke.sh` as a thin call to them.
- **Test scenarios:**
  - The job prints `E2E GUI OK` for the packaged app.
  - Mutation check, by hand: break the float's `show()` in a scratch commit, see the job fail, and drop it.
- **Verification:** The run's artifact holds one readable screenshot per flow.

### U2. Assertions that prove each feature

- **Goal:** No GUI step passes without checking its effect.
- **Requirements:** R15
- **Dependencies:** U1
- **Files:** `scripts/e2e.sh`, `Sources/Fantasma/FindBar.swift`
- **Approach:** Prove effects through files the shell writes, window counts and `fantasma.log`.
- **Test scenarios:**
  - Hotkey: the chord summons and hides; after an edit and `+reload-config` the new chord works and the old one does not.
  - Find: type a word in the bar, press Escape, then run a command. The word never reached the shell.
  - Zoom: `stty size` reports fewer rows after two Cmd+=, and the first value again after Cmd+0.
  - Focus loss: activating Finder hides the float. Typing right after a summon needs no click.
  - Directory: a window that prints OSC 7 for a folder makes the next window open there.
- **Verification:** Every keystroke block in `scripts/e2e.sh` has a check after it.

### U3. Real archives through the updater

- **Goal:** A dropped or reordered update check fails a test.
- **Requirements:** R16
- **Dependencies:** none
- **Files:** `Sources/Fantasma/UpdateInstaller.swift`, `Tests/FantasmaTests/UpdateInstallerTests.swift`, `scripts/e2e-live-ipc.sh`
- **Approach:** Make `stage` internal and pass it a download closure whose default is today's `URLSession` code. Change no check, its order or its message.
- **Test scenarios:**
  - A valid ZIP with a wrong checksum, a wrong bundle version, and an ad hoc signature each fail with their own message, leave no staging folder and leave the installed app alone.
  - Live, only with `FANTASMA_E2E_LIVE=1`: the latest published release stages into a temporary folder and passes every check.
- **Verification:** Removing any one check fails a test.

### PR2: Themes you can actually use

Waits on: PR1 to merge first.

### U4. A working theme catalog

- **Goal:** AE1 holds from the config file and the CLI.
- **Requirements:** R1, R2, R3
- **Dependencies:** none
- **Files:** new `Sources/Fantasma/ThemeCatalog.swift`, `TerminalSurface.swift`, `FantasmaCLI.swift`, `FantasmaConfig.swift`, new `Tests/FantasmaTests/ThemeCatalogTests.swift`, `FantasmaCLITests.swift`, `ProcessE2ETests.swift`, `scripts/e2e.sh`, `docs/configuration.md`, `docs/RELEASING.md`
- **Approach:** Per KTD2. Report an unknown `theme`, `theme_light` or `theme_dark` as a `ConfigDiagnostic` with its line. Keep the raw value so saving Settings does not rewrite it. Correct the names in `defaultTemplateText`.
- **Test scenarios:**
  - If two names normalize to the same key, an exact match wins.
  - The built binary prints `Dracula` and `Catppuccin Mocha` from `+list-themes`, sorted.
  - An imported Ghostty `theme = light:Rose Pine Dawn,dark:Rose Pine` resolves both sides.
  - Every theme name in `docs/` and the config template exists in the catalog.
- **Verification:** `scripts/e2e.sh --bundle-only` fails on an empty theme list, and no file still says the catalog is empty.

### U5. Appearance in Settings

- **Goal:** A person can choose and see a theme without editing a file.
- **Requirements:** R4
- **Dependencies:** U4
- **Files:** `SettingsWindow.swift`, `SettingsValues.swift`, new `ThemePicker.swift`, `SettingsTests.swift`, `scripts/e2e.sh`
- **Approach:** Add an "Appearance" section. A button opens a popover with a search field and a lazy list of names and colors. Opening Settings hides the float, so preview in the form: a sample block shows a prompt, text and the 16 colors. Save applies it to open terminals. A "Different themes for light and dark" switch shows a second picker; turning it off clears both pair keys. Font family lists fixed-pitch families plus "Default". Say that open windows keep their font.
- **Test scenarios:**
  - `changes(from:)` writes only edited keys, clears both pair keys when the switch goes off, and rejects a font size of 0.
  - GUI: open Settings, search `nord`, pick it, save. The file holds `theme = Nord`, a running shell keeps its pid, and the screenshot shows the new colors.
  - The same flow works by keyboard only.
- **Verification:** The CI artifact shows the section in light and dark.

### PR3: A float that keeps your work

Waits on: PR2 to merge first.

### U6. Load the zsh integration

- **Goal:** AE4 holds with an ordinary zsh.
- **Requirements:** R5, R6, R7, R8
- **Dependencies:** U1, U2
- **Files:** `TerminalSurface.swift`, `FantasmaConfig.swift`, `FantasmaCLI.swift`, `AppDelegate.swift`, `NormalWindowController.swift`, `BusyTitle.swift`, `scripts/e2e.sh`, `scripts/e2e-live-ipc.sh`, `docs/configuration.md`
- **Approach:** Per KTD3, with a new `shell_integration` key, default true, that also imports Ghostty's `shell-integration = none` as false. Activate a new window's surface in `cwdTracker` when Fantasma opens it, not only when it becomes key. Build idle titles from the last OSC 7 path, shortened with `~`. Never use titles sent by programs.
- **Test scenarios:**
  - Settings are chosen for `/bin/zsh`, and not for bash, a custom command, or when the key is false.
  - Live: launch the app with `ZDOTDIR` set to a folder whose `.zshrc` writes `$ZDOTDIR` and `$PWD` to a file. Both are right.
  - GUI: `cd` to a folder with a space and an accent in its name, open a window, and `pwd` matches. The same holds for hide and summon.
  - GUI: after three commands with long output, Cmd+Up scrolls back and Cmd+Down returns.
- **Verification:** No E2E step prints OSC 7 by hand.

### U7. Never lose a running command

- **Goal:** AE2 and AE3 hold.
- **Requirements:** R9-R11, R14
- **Dependencies:** U6
- **Files:** new `ForegroundActivity.swift`, `BusyTitle.swift`, `AppDelegate.swift`, `NormalWindowController.swift`, new `ForegroundActivityTests.swift`, `AppLifecycleTests.swift`, `scripts/e2e.sh`
- **Approach:** Per KTD4 and KTD6. Every path that releases the float's surface asks one pure function: `hide()`, and `reloadConfig()` both when the float is hidden and when it rebuilds a visible one. A surface kept for this reason is released on the first hide after it has been shown at an idle prompt. Tiled title polling gets a timer tolerance and stops while the window is occluded or minimized, with one refresh when it returns.
- **Test scenarios:**
  - Policy table: idle, running, custom command, no shell lock, nested `zsh`, unreadable process name, and `clear_on_open` true and false.
  - GUI: AE2 through focus loss, Cmd+W, the hotkey, `+toggle-float` and opening Settings.
  - GUI: changing `font_size` does not end a command running in the float.
  - GUI: Cmd+W on a busy tiled window asks; Cancel keeps it; Close ends it. An idle window closes at once.
  - Quit with a busy window asks once. A quit with idle shells still exits 0 in `scripts/e2e-live-ipc.sh`.
- **Verification:** `releaseFloatSurface()` has no caller that skips the policy, except quit and an exited shell.

### U8. Tell me when it is done

- **Goal:** F1 ends with a useful notice.
- **Requirements:** R12
- **Dependencies:** U6, U7
- **Files:** new `FinishNotice.swift`, `TerminalSurface.swift`, `AppDelegate.swift`, `MenuBarGhost.swift`, `FantasmaConfig.swift`, `SettingsWindow.swift`, new `FinishNoticeTests.swift`, `scripts/e2e.sh`, `docs/configuration.md`
- **Approach:** Per KTD5. Titles are "Finished after 2m 14s" and "Failed with exit 1 after 12s"; the body is the folder name. The menu-bar ghost shows a small dot until a finished hidden float is seen. Log each decision without the command or folder.
- **Test scenarios:**
  - Decision table: 9.9 and 10 seconds, focused and not, threshold 0, unknown exit code, and Ctrl+C (exit 130), which gives no notice.
  - Denied permission uses the bell path and does not ask again. Clicking a notice for a closed window is harmless.
  - GUI: with `notify_after = 2`, run `sleep 3` in the float and focus Finder. The log shows one notice, the screenshot shows the dot, and summoning clears it.
- **Verification:** The banner and its click need a person at a Mac.

### PR4: Structure and finish

Waits on: PR3 to merge first.

### U9. Smaller AppDelegate, complete menus

- **Goal:** Shortcuts are easy to find, and menu and hotkey code stands alone.
- **Requirements:** R13
- **Dependencies:** U6
- **Files:** `AppDelegate.swift`, new `AppMenus.swift`, new `GlobalHotkey.swift`, new `AppMenusTests.swift`, `scripts/e2e.sh`, `docs/ROADMAP.md`, `README.md`
- **Approach:** `AppDelegate.swift` is 1,478 lines. In a first commit that only moves code, take out both menus and the Carbon hotkey with its rollback. In a second, add View (Find, Bigger, Smaller, Actual Size, Clear) and Shell (Previous Prompt, Next Prompt) menus, sent to the focused terminal and disabled when there is none. In `docs/ROADMAP.md`, drop the closed #89 item, name the current latest release, and move the GUI flows to done with a CI run link.
- **Test scenarios:**
  - Every shortcut in `commandShortcutAction` and `FontZoom` has a menu item with the same key, and no two items share a key.
  - GUI: choose Find and Bigger from the menu bar in a tiled window and see the same effects as the keys.
- **Verification:** All earlier E2E steps pass on the first commit. No doc says GUI flows cannot run on hosted runners.

---

## Verification Contract

| Check | Command | Where |
| --- | --- | --- |
| Script syntax | `bash -n install.sh scripts/*.sh .github/scripts/*.sh` | Linux or macOS |
| Release tooling | `python3 .github/scripts/check-release-drift.py --self-test && python3 .github/scripts/test-release-install.py` | Linux or macOS |
| Build and unit tests | `swift build && swift test` | hosted macOS CI |
| Bundle | `scripts/build-app.sh && scripts/e2e.sh --bundle-only` | hosted macOS CI |
| Live app | `FANTASMA_E2E_LIVE=1 scripts/e2e-live-ipc.sh "$PWD/Fantasma.app"` | hosted macOS CI |
| GUI walkthrough | `scripts/e2e.sh` | hosted `gui-e2e` job; elsewhere it needs Accessibility and stops running copies |

Run the Linux checks before each push.
Download the `gui-e2e` artifact and look at the screenshots. A skipped job is not evidence. Record the tested SHA and run link in each PR.

These need a person at a Mac; report them, do not claim them: the notification banner and its click, a tiling window manager, multiple displays, and a notarized build.

### Polish checklist

- Float at 320 x 180 and at default size: the Find bar and drag bar do not overlap.
- Settings with a long theme name, a missing font and an unknown theme.
- Every alert names what will be lost, and its safe button answers Escape.
- The drag bar and Find bar stay readable over a light theme.
- VoiceOver names the find field, theme rows, the ghost and its dot.

## Definition of Done

- R1-R16 are met, and AE1-AE4 each have a named automated test.
- Every PR bumps `VERSION`, has a completed `ce-code-review` with no unresolved P0-P2 finding, and has all `ci` and `version-bump` jobs green on its head SHA.
- `docs/configuration.md` lists `shell_integration` and `notify_after`, and `+show-config` prints both.
- No test is skipped or weakened, and no abandoned code or debug output is left.
- The final report lists the owner's steps: a release, and the checks at a Mac.
