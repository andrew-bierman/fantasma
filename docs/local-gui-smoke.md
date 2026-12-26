# Local GUI and Accessibility smoke test

Use a dedicated test session on a logged-in macOS 14 or later desktop and
a Fantasma checkout with [`scripts/smoke.sh`](../scripts/smoke.sh). Use Apple
silicon for the packaged `arm64` candidate. Save your work and quit every running Fantasma copy.
All copies share the same config and frame state. Once its Accessibility
preflight succeeds, the smoke script stops every process named `Fantasma`
at setup and cleanup.

## Select and identify the candidate

Start Bash in a separate test terminal at the source checkout root before
setting `app`. Use that same Bash session for candidate selection, the
smoke script, and the manual commands that use `app`.

- **Source build.** Check out the intended commit and run `scripts/build-app.sh`
  from the checkout root with the [development toolchain](../README.md#develop)
  (Xcode 26 or newer with Swift tools 6.2). Set `app="$PWD/Fantasma.app"`
  from that directory and record `git rev-parse HEAD`.
- **Packaged build.** Extract the selected ZIP and set `app` to the absolute path
  of the exact `Fantasma.app` you will test. If testing an installed copy, use
  its installed location, for example `app="$HOME/Applications/Fantasma.app"`.
  Record the release tag or artifact identifier and use the matching source
  checkout for the smoke script when available. Record the script checkout's
  commit if it differs from the candidate revision.

Check the executable and record the printed path and bundle version. Stop
if the path is relative or either check fails.

```bash
[[ "$app" = /* && -x "$app/Contents/MacOS/Fantasma" ]] &&
  printf '%s\n' "$app" &&
  /usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Contents/Info.plist"
```

## Back up config and state before launch

Run this block in the same Bash session after quitting Fantasma and
before the candidate's first launch. Save the printed backup path so you
can recover after closing Terminal. The backup records absent paths and
stores both the original symlink and a copy of its target contents when
present. Once both snapshots are complete, the block puts independent
working copies at the live paths so testing leaves symlink targets untouched.
Keep other tools from editing these paths or targets until restoration.

```bash
(
  set -euo pipefail
  umask 077
  backup=$(mktemp -d "$HOME/.fantasma-smoke.XXXXXXXX")
  printf 'Backup directory: %s\n' "$backup"
  printf '%s\n' "$HOME" > "$backup/home"
  paths=("$HOME/.config/fantasma/fantasma.conf"
         "$HOME/Library/Application Support/Fantasma/state.toml")

  for path in "${paths[@]}"; do
    saved="$backup/${path##*/}"
    if [[ -L "$path" ]]; then
      cp -pRP "$path" "$saved.link"
      if [[ -f "$path" ]]; then
        cp -pL "$path" "$saved.file"
      else
        [[ ! -e "$path" ]]
        touch "$saved.absent"
      fi
    elif [[ -f "$path" ]]; then
      cp -p "$path" "$saved.file"
    else
      [[ ! -e "$path" ]]
      touch "$saved.absent"
    fi
  done
  touch "$backup/ready"

  for path in "${paths[@]}"; do
    saved="$backup/${path##*/}"
    rm -f "$path"
    if [[ -f "$saved.file" ]]; then
      cp "$saved.file" "$path"
    fi
  done
  printf 'Ready to launch. Keep backup: %s\n' "$backup"
)
```

Launch only after `Ready to launch` prints. If setup stops after creating
`ready`, follow [Restore config and state](#restore-config-and-state) before
retrying. If `ready` is absent, setup stopped before replacing either live
path. Use a dedicated macOS test account if you cannot preserve the originals.

## First launch and Accessibility smoke

Open the candidate with `open "$app"`. Confirm a terminal appears and run
`printf '%s\n' fantasma-launch-ok` in it. Record the result, then quit
Fantasma with Command-Q.

Use Terminal.app or the host app running your test shell. In **System
Settings → Privacy & Security → Accessibility**, enable that host app.
In the same Bash session at the source checkout root, run the script and
capture its exit status immediately. [Apple Accessibility settings](https://support.apple.com/guide/mac-help/mh43185/mac)

```bash
FANTASMA_APP="$app" scripts/smoke.sh
printf 'Smoke exit status: %s\n' "$?"
```

- **Pass** requires exit status `0` and `E2E GUI OK`.
- **Blocked** if the script reports `Accessibility permission missing`. Record
  the output and exit status, enable the driving app, and retry from that app.
  If the preflight still exits, check whether the host may control **System
  Events** under **Privacy & Security → Automation** and record any blocker.
- **Fail** for other script errors. Record the command, exit status, and failing
  assertion. The script also prints which app had focus and the end of
  `fantasma.log`, and saves `failure.png`. Continue independent manual checks
  whenever the candidate can launch.

## Hotkey, Command-drag, and relaunch

1. With Fantasma quit, edit `~/.config/fantasma/fantasma.conf`. Create the
   directory and file if absent. Set one unused, supported binding, for
   example `hotkey = ctrl+alt+shift+g`. Choose a binding different from your
   original and check for macOS, window manager, and app shortcut conflicts.
   Set `remember_frame = true`. Remove or comment out `float_width`,
   `float_height`, `float_x`, and `float_y`, including duplicates and any
   capitalization or hyphenated variants. These settings override saved
   geometry. Make the edits in Fantasma's config.
2. Run `"$app/Contents/MacOS/Fantasma" +show-config` to confirm the test
   binding, `remember_frame = true`, and the absence of the four geometry
   keys. Apply the settings with `open "$app"`. If editing with the candidate
   already running, use `"$app/Contents/MacOS/Fantasma" +reload-config` or
   quit and reopen the bundle.
3. Hide any initial float with Command-W and focus Finder or another app.
   Once focus settles, press the test shortcut. The float should open and
   accept a command such as `pwd` without a click. After the float settles,
   press the same shortcut again while it is visible. It should hide.
   If either press fails, record what happened. Recheck `+show-config` and
   inspect `~/Library/Logs/fantasma.log` for `hotkey register failed` or
   another hotkey error from this launch. Try a different unused binding if
   there is a conflict and record the binding used for each attempt.
4. If the float is hidden, summon it with the test shortcut. If the
   shortcut cannot summon it, run `open "$app"` from the separate test
   terminal using the same absolute candidate path. Note the float's
   starting position. Hold Command and drag from the terminal interior,
   away from the grip and resize edges, to a visibly different position
   where the whole float fits on the same display. Verify it follows the
   pointer and stays put on release. Note the new position. Keep the
   display, Space, and layout fixed for the remaining checks because saved
   frames are clamped to the visible area.
5. Hide and resummon the float and verify it appears at the new position.
   If the shortcut is blocked, hide with Command-W and use `open "$app"`
   from the same test terminal to summon from the hidden state. With the
   float visible and focused, quit with Command-Q. Confirm `pgrep -x Fantasma`
   returns no process, then `open "$app"` and compare the first float's
   position with the drag target again.
6. Separately, hide the relaunched float, focus Finder or another app, and
   press the same saved shortcut without editing or reloading the config.
   Verify the float opens. Record this result even if the frame check failed.

## Restore config and state

For a completed [release candidate run](RELEASING.md#prepare-and-verify-a-candidate),
finish the separate shell-retention check before restoring. Fully quit the
candidate and confirm `pgrep -x Fantasma` returns no process. Run the Bash
block with the printed backup path. It can be repeated if restoration is
interrupted. Keep the backup if any step fails.

```bash
(
  set -euo pipefail
  backup="/absolute/path/to/the/printed/backup"
  [[ -f "$backup/ready" && "$(cat "$backup/home")" = "$HOME" ]]
  paths=("$HOME/.config/fantasma/fantasma.conf"
         "$HOME/Library/Application Support/Fantasma/state.toml")

  for path in "${paths[@]}"; do
    saved="$backup/${path##*/}"
    [[ -L "$saved.link" || -f "$saved.file" || -f "$saved.absent" ]]
    rm -f "$path"
    if [[ -L "$saved.link" ]]; then
      cp -pRP "$saved.link" "$path"
    elif [[ -f "$saved.file" ]]; then
      cp -p "$saved.file" "$path"
    fi
  done

  for path in "${paths[@]}"; do
    saved="$backup/${path##*/}"
    if [[ -L "$saved.link" ]]; then
      [[ -L "$path" ]]
      readlink "$saved.link" | cmp - <(readlink "$path")
    else
      [[ ! -L "$path" ]]
    fi
    if [[ -f "$saved.file" ]]; then
      cmp "$saved.file" "$path"
    else
      [[ ! -e "$path" ]]
    fi
  done
  printf 'Verified restoration of config and state.\n'
)
```

After `Verified restoration` prints, record the result. You can then remove
the backup and reopen your usual Fantasma copy. If a symlink target fails
verification, keep the backup and inspect the saved target copy before
making any changes to that target.

## Smoke receipt

Fill in `pass`, `fail`, or `blocked` for each local check and include the
observed output or reason. If there is no interactive Mac or no candidate,
enter `blocked` with the reason and leave local execution pending. Enter
results only for checks actually run. On macOS, run `swift test` from the
source checkout and record the result. Capture the PR's macOS `build-test`
run, including bundle assembly. The merge owner records the final merge state.

```text
Date:
Mac model and macOS version:
Absolute app bundle path:
Bundle version:
Candidate commit, release tag, or artifact ID:
Smoke script checkout commit:
Driving app and test binding:

First launch and command output:
Accessibility smoke (command, exit status, output):
Hotkey summon, typing focus, and hide:
Command-drag movement and release position:
Frame after hide and resummon:
Frame after full relaunch:
Saved binding after full relaunch:
Config and state restoration:

Automated tests (command and result):
macOS build-test CI (URL, status, bundle assembly):
PR URL and merge state:
```


## Automated QA walkthrough (`scripts/e2e.sh`)

For the full [issue #64](https://github.com/andrew-bierman/fantasma/issues/64) QA walkthrough:

- **Bundle and CLI check (no Accessibility needed):**

  ```bash
  scripts/e2e.sh --bundle-only
  ```

  Verifies `Fantasma.app` bundle structure, `CFBundleShortVersionString == VERSION`, `codesign --verify --deep --strict`, `+verify-bundle`, `--help`, `+list-themes`, `+show-config`, and symlinked CLI invocation.

- **GUI walkthrough (requires Accessibility permission):**

  Every pull request runs it on a hosted Mac in the `gui-e2e` CI job, which
  drives the app that `build-test` packaged. The job's `gui-e2e` artifact holds
  one screenshot per flow, `fantasma.log` and any crash report. To run it on
  your own Mac, in a session where it may stop running copies:

  ```bash
  FANTASMA_APP="$PWD/Fantasma.app" scripts/e2e.sh
  ```

  It backs up and restores `fantasma.conf` and `state.toml`, saves screenshots
  to `.build/gui-e2e`, and checks the effect of every keystroke:
  1. One process, one focused float and a menu bar item after launch.
  2. Ten summon/dismiss rounds without a leaked window.
  3. The global hotkey summons, hides, and moves to a new chord on reload.
  4. Reopening the app, focus loss and `Cmd+W` hide the float; the next summon
     accepts typing without a click.
  5. The next float and the next tiled window open in the last directory.
  6. `Cmd+Up` and `Cmd+Down` move between prompts.
  7. Hiding the float by any route, or changing the font, leaves a running
     command alone. An idle float is cleared, and so is a custom `command`.
  8. A long command that ends out of sight gives one notice and a menu-bar dot.
  9. Find keeps its word out of the shell; zoom changes the grid and resets.
     The View menu does the same as the keys.
  10. Closing a busy tiled window, or quitting, asks once.
  11. A theme picked in Settings, by pointer and by keyboard alone, is saved and
     recolors open terminals without restarting their shells.
  12. Hotkey and theme survive a relaunch, and a light/dark pair follows the
     Mac's appearance. The script switches the appearance and
     keyboard navigation, and puts both back.
  13. The `Check for Updates…` menu item exists.

- **Optional live distribution flags (Mac mini / clean macOS user):**
  - `--require-notarized`: enforce `spctl -a -vv` Gatekeeper acceptance on a signed/notarized candidate.
  - `--install-live`: test the `install.sh` release installer in an isolated `HOME` plus `brew info --cask andrew-bierman/tap/fantasma`.
  - `--release-integrity`: verify the latest GitHub release `.zip` and `.sha256` checksum.
