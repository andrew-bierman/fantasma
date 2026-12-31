#!/usr/bin/env bash
# End-to-end QA walkthrough suite for Fantasma (issue #64).
#
# The GUI walkthrough saves a screenshot per flow to $FANTASMA_E2E_ARTIFACTS
# (default .build/gui-e2e).
#
# Modes:
#   --bundle-only       Verify built Fantasma.app bundle, signature, Info.plist,
#                       and non-GUI CLI actions (+verify-bundle, +help,
#                       +list-themes, +show-config) without Accessibility.
#                       Runs in the CI build job.
#   (default)           Run bundle checks + full macOS GUI E2E walkthrough
#                       (Flows 1-7) via osascript/Accessibility. Requires a
#                       logged-in macOS session with Accessibility permission.
#   --require-notarized Also enforce `spctl -a -vv` Gatekeeper acceptance.
#   --install-live      Also test live README install.sh into an isolated HOME
#                       and verify `~/.local/bin/fantasma` + `brew` cask info.
#   --release-integrity Also verify latest GitHub release assets (.zip + .sha256)
#                       and drift of the newest tag from the latest release.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_PATH="${FANTASMA_APP:-$ROOT/Fantasma.app}"
BIN_PATH="$APP_PATH/Contents/MacOS/Fantasma"
SCRATCH_ROOT="${TMPDIR:-$HOME/.cache/fantasma/tmp}"
mkdir -p "$SCRATCH_ROOT"

BUNDLE_ONLY=0
REQUIRE_NOTARIZED=0
INSTALL_LIVE=0
RELEASE_INTEGRITY=0

for arg in "$@"; do
  case "$arg" in
    --bundle-only) BUNDLE_ONLY=1 ;;
    --require-notarized) REQUIRE_NOTARIZED=1 ;;
    --install-live) INSTALL_LIVE=1 ;;
    --release-integrity) RELEASE_INTEGRITY=1 ;;
    -h|--help)
      sed -n '2,19p' "$0"
      exit 0
      ;;
    *)
      echo "Unknown flag: $arg" >&2
      exit 2
      ;;
  esac
done

say_step() { printf '==> %s\n' "$*"; }
say_fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }

TEMP_DIRS=()
register_temp_dir() { TEMP_DIRS+=("$1"); }
cleanup_temp_dirs() {
  if [[ "${#TEMP_DIRS[@]}" -gt 0 ]]; then
    rm -rf "${TEMP_DIRS[@]}"
  fi
}
trap cleanup_temp_dirs EXIT

# ---------------------------------------------------------------------------
# Flow 1 (bundle / CLI): Verify Fantasma.app bundle & non-GUI CLI actions
# ---------------------------------------------------------------------------
verify_bundle_and_cli() {
  say_step "Flow 1a: Bundle structure, signature, and version"
  [[ -d "$APP_PATH" ]] || say_fail "App bundle not found at $APP_PATH"
  [[ -x "$BIN_PATH" ]] || say_fail "Executable not found at $BIN_PATH"

  local expected_version plist_version
  expected_version="$(tr -d '[:space:]' < "$ROOT/VERSION")"
  plist_version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP_PATH/Contents/Info.plist")"
  [[ "$plist_version" == "$expected_version" ]] || \
    say_fail "Info.plist version ($plist_version) != VERSION ($expected_version)"

  codesign --verify --deep --strict "$APP_PATH" || \
    say_fail "codesign --verify --deep --strict failed for $APP_PATH"

  if [[ "$REQUIRE_NOTARIZED" -eq 1 ]]; then
    spctl -a -vv "$APP_PATH" || say_fail "spctl Gatekeeper check failed for $APP_PATH"
  fi

  say_step "Flow 1b: Non-GUI CLI actions (+verify-bundle, +version, +help, +list-themes, +show-config)"
  "$BIN_PATH" +verify-bundle
  local help_out config_out version_out
  help_out="$("$BIN_PATH" --help)"
  grep -q "+toggle-float" <<< "$help_out" || say_fail "--help missing +toggle-float"
  grep -q "+new-window" <<< "$help_out" || say_fail "--help missing +new-window"
  grep -q "+tile-float" <<< "$help_out" || say_fail "--help missing +tile-float"
  grep -q "+float-window" <<< "$help_out" || say_fail "--help missing +float-window"

  version_out="$("$BIN_PATH" +version)"
  [[ "$version_out" == "fantasma $expected_version" ]] || \
    say_fail "+version output ($version_out) != fantasma $expected_version"
  version_out="$("$BIN_PATH" --version)"
  [[ "$version_out" == "fantasma $expected_version" ]] || \
    say_fail "--version output ($version_out) != fantasma $expected_version"

  local themes theme
  themes="$("$BIN_PATH" +list-themes)"
  for theme in "Dracula" "Catppuccin Mocha" "Nord"; do
    grep -Fxq "$theme" <<< "$themes" || say_fail "+list-themes is missing $theme"
  done

  config_out="$("$BIN_PATH" +show-config 2>/dev/null)"
  grep -q "^theme = " <<< "$config_out" || say_fail "+show-config missing theme"

  # Verify symlinked CLI invocation (mirrors ~/.local/bin/fantasma)
  local cli_dir
  cli_dir="$(mktemp -d "$SCRATCH_ROOT/fantasma-cli.XXXXXX")"
  register_temp_dir "$cli_dir"
  ln -s "$BIN_PATH" "$cli_dir/fantasma"
  "$cli_dir/fantasma" +verify-bundle
  version_out="$("$cli_dir/fantasma" --version)"
  [[ "$version_out" == "fantasma $expected_version" ]] || \
    say_fail "symlinked fantasma --version ($version_out) != fantasma $expected_version"
  "$cli_dir/fantasma" +show-config >/dev/null
  "$cli_dir/fantasma" -h >/dev/null
  rm -rf "$cli_dir"
}

# ---------------------------------------------------------------------------
# Flow 1 (live install): README one-liner + brew cask version check
# ---------------------------------------------------------------------------
verify_live_install() {
  say_step "Flow 1c: Live README installer in isolated HOME"
  local fake_home
  fake_home="$(mktemp -d "$SCRATCH_ROOT/fantasma-install-home.XXXXXX")"
  register_temp_dir "$fake_home"
  HOME="$fake_home" DEST="$fake_home/Applications" FANTASMA_NO_LAUNCH=1 \
    bash -c 'set -euo pipefail; curl -fsSL https://raw.githubusercontent.com/andrew-bierman/fantasma/main/install.sh | bash'

  local installed_app="$fake_home/Applications/Fantasma.app"
  [[ -d "$installed_app" ]] || say_fail "Live installer did not install Fantasma.app into $installed_app"
  codesign --verify --deep --strict "$installed_app" || say_fail "Installed app failed codesign"
  spctl -a -vv "$installed_app" || say_fail "Installed app failed spctl"
  [[ -L "$fake_home/.local/bin/fantasma" ]] || say_fail "~/.local/bin/fantasma symlink missing"
  "$installed_app/Contents/MacOS/Fantasma" +verify-bundle

  if command -v brew >/dev/null 2>&1; then
    say_step "Flow 1d: Homebrew cask metadata check"
    brew info --cask andrew-bierman/tap/fantasma >/dev/null || \
      say_fail "brew info --cask andrew-bierman/tap/fantasma failed"
  fi
  rm -rf "$fake_home"
}

# ---------------------------------------------------------------------------
# Flow 8 (release integrity): Latest GitHub release assets + checksum
# ---------------------------------------------------------------------------
verify_release_integrity() {
  say_step "Flow 8: Release asset integrity & version drift"
  command -v gh >/dev/null 2>&1 || say_fail "gh CLI required for --release-integrity"
  local latest_tag version zip_name sha_name rel_dir
  latest_tag="$(gh release view -R andrew-bierman/fantasma --json tagName -q .tagName)"
  version="${latest_tag#v}"
  zip_name="Fantasma-${version}-arm64.zip"
  sha_name="${zip_name}.sha256"

  rel_dir="$(mktemp -d "$SCRATCH_ROOT/fantasma-rel.XXXXXX")"
  register_temp_dir "$rel_dir"
  gh release download "$latest_tag" -R andrew-bierman/fantasma -p "$zip_name" -p "$sha_name" -D "$rel_dir"
  (cd "$rel_dir" && shasum -a 256 -c "$sha_name") || say_fail "Release checksum verification failed"
  rm -rf "$rel_dir"
  python3 "$ROOT/.github/scripts/check-release-drift.py" || say_fail "Release version drift check failed"
}

verify_bundle_and_cli

if [[ "$INSTALL_LIVE" -eq 1 ]]; then
  verify_live_install
fi

if [[ "$RELEASE_INTEGRITY" -eq 1 ]]; then
  verify_release_integrity
fi

if [[ "$BUNDLE_ONLY" -eq 1 ]]; then
  echo "E2E BUNDLE OK"
  exit 0
fi

# ---------------------------------------------------------------------------
# GUI E2E Walkthrough (Flows 2-7) — requires macOS Accessibility permission
# ---------------------------------------------------------------------------
OSASC="osascript"
if ! "$OSASC" -e 'tell application "System Events" to keystroke ""' >/dev/null 2>&1; then
  echo "Accessibility permission missing: System Settings -> Privacy & Security -> Accessibility -> enable this terminal." >&2
  exit 1
fi

if [[ "$(dscl . -read "/Users/$(id -un)" UserShell)" != */zsh ]]; then
  echo "The walkthrough needs zsh as your login shell." >&2
  exit 1
fi

CONFIG_PATH="$HOME/.config/fantasma/fantasma.conf"
STATE_PATH="$HOME/Library/Application Support/Fantasma/state.toml"
BACKUP_DIR="$(mktemp -d "$SCRATCH_ROOT/fantasma-e2e-backup.XXXXXX")"
E2E_WORK_DIR="$(mktemp -d "$SCRATCH_ROOT/fantasma-e2e-work.XXXXXX")"

backup_file() {
  local src="$1" name="$2"
  if [[ -L "$src" ]]; then
    cp -pRP "$src" "$BACKUP_DIR/$name.link"
    if [[ -f "$src" ]]; then
      cp -pL "$src" "$BACKUP_DIR/$name.file"
    else
      touch "$BACKUP_DIR/$name.absent"
    fi
    touch "$BACKUP_DIR/$name.ready"
    # Detach symlink so E2E writes never follow into a user's dotfiles repo.
    rm -f "$src"
    if [[ -f "$BACKUP_DIR/$name.file" ]]; then
      cp -p "$BACKUP_DIR/$name.file" "$src"
    fi
  elif [[ -f "$src" ]]; then
    cp -p "$src" "$BACKUP_DIR/$name.file"
    touch "$BACKUP_DIR/$name.ready"
  else
    touch "$BACKUP_DIR/$name.absent"
    touch "$BACKUP_DIR/$name.ready"
  fi
}

restore_file() {
  local dst="$1" name="$2"
  [[ -f "$BACKUP_DIR/$name.ready" ]] || return 0
  rm -f "$dst" || return 1
  if [[ -L "$BACKUP_DIR/$name.link" ]]; then
    mkdir -p "$(dirname "$dst")"
    cp -pRP "$BACKUP_DIR/$name.link" "$dst"
  elif [[ -f "$BACKUP_DIR/$name.file" ]]; then
    mkdir -p "$(dirname "$dst")"
    cp -p "$BACKUP_DIR/$name.file" "$dst"
  fi
}

restore_input_source() {
  "$INPUT_SOURCE" select "$WAS_INPUT_SOURCE" || return 1
  [[ -z "${ENABLED_INPUT_SOURCE:-}" ]] || "$INPUT_SOURCE" disable "$ENABLED_INPUT_SOURCE" || return 1
  WAS_INPUT_SOURCE=""
}

cleanup() {
  # A second Ctrl-C must not stop the user's config from being restored.
  trap '' HUP INT TERM
  local restored=1
  pkill -x Fantasma 2>/dev/null || true
  sleep 0.5
  restore_file "$CONFIG_PATH" "fantasma.conf" || restored=0
  restore_file "$STATE_PATH" "state.toml" || restored=0
  [[ -z "${WAS_DARK:-}" ]] || set_dark_mode "$WAS_DARK" || true
  case "${WAS_KEYBOARD_UI:-}" in
    "") ;;
    unset) defaults delete -g AppleKeyboardUIMode 2>/dev/null || true ;;
    *) defaults write -g AppleKeyboardUIMode -int "$WAS_KEYBOARD_UI" || true ;;
  esac
  local layout_restored=1
  [[ -z "${WAS_INPUT_SOURCE:-}" ]] || restore_input_source || layout_restored=0
  if [[ "$layout_restored" -eq 0 ]]; then
    echo "Could not put the keyboard layouts back; check that $WAS_INPUT_SOURCE is selected in System Settings -> Keyboard" >&2
  fi
  rm -rf "$E2E_WORK_DIR"
  cleanup_temp_dirs
  if [[ "$restored" -eq 0 ]]; then
    echo "Could not restore config/state; backup kept at $BACKUP_DIR" >&2
    exit 1
  fi
  rm -rf "$BACKUP_DIR"
  [[ "$layout_restored" -eq 1 ]] || exit 1
}
trap cleanup EXIT

backup_file "$CONFIG_PATH" "fantasma.conf"
backup_file "$STATE_PATH" "state.toml"
pkill -x Fantasma 2>/dev/null || true
sleep 1

# --- Helpers -----------------------------------------------------------------
LOG_PATH="$HOME/Library/Logs/fantasma.log"
ARTIFACTS="${FANTASMA_E2E_ARTIFACTS:-$ROOT/.build/gui-e2e}"
mkdir -p "$ARTIFACTS"

system_events() {
  "$OSASC" -e "tell application \"System Events\" to $1"
}

count_windows() {
  system_events 'tell process "Fantasma" to return count of windows' 2>/dev/null || echo 0
}

count_processes() {
  pgrep -x Fantasma 2>/dev/null | wc -l | tr -d '[:space:]'
}

screenshot() {
  screencapture -x "$ARTIFACTS/$1.png" || say_fail "screencapture could not write $1.png"
}

# Everything needed to tell "the app is wrong" from "macOS refused focus".
say_fail() {
  printf 'FAIL: %s\n' "$*" >&2
  {
    echo "frontmost: $(system_events 'return name of first process whose frontmost is true' 2>&1)"
    echo "Fantasma windows: $(system_events 'tell process "Fantasma" to return name of windows' 2>&1)"
    echo "Fantasma focus: $(system_events 'tell process "Fantasma" to return role of (value of attribute "AXFocusedUIElement")' 2>&1)"
    echo "--- fantasma.log ---"
    tail -n 60 "$LOG_PATH" 2>&1
  } >&2 || true
  screencapture -x "$ARTIFACTS/failure.png" || true
  exit 1
}

# wait_for "what" TENTHS COMMAND... : polls until COMMAND succeeds.
wait_for() {
  local what="$1" tenths="$2"
  shift 2
  until "$@"; do
    [[ "$tenths" -gt 0 ]] || say_fail "Timed out waiting for $what"
    sleep 0.1
    tenths=$((tenths - 1))
  done
}

windows_are() { [[ "$(count_windows)" == "$1" ]]; }

LOG_MARK=0
mark_log() { LOG_MARK="$(wc -l < "$LOG_PATH" 2>/dev/null || echo 0)"; }
# log_has LINE : LINE was logged, exactly, since mark_log. No grep -q: it exits
# early, which pipefail would report as a failure of tail.
log_has() {
  tail -n "+$((LOG_MARK + 1))" "$LOG_PATH" 2>/dev/null | cut -d' ' -f2- | grep -Fx -- "$1" >/dev/null
}

# The float only hides on focus loss once it has held focus for a second.
wait_until_armed() { wait_for "the float to take and hold focus" 100 log_has "armed"; }

show_float() {
  mark_log
  "$BIN_PATH" +toggle-float
  wait_for "the float to appear" 50 windows_are 1
  wait_until_armed
}

hide_float() {
  "$BIN_PATH" +toggle-float
  wait_for "the float to hide" 50 windows_are 0
}

type_text() {
  "$OSASC" -e 'on run argv' \
    -e 'tell application "System Events" to keystroke (item 1 of argv)' \
    -e 'end run' -- "$1"
}

press() { system_events "$1"; }
press_return() { press 'key code 36'; }

# Types COMMAND into whatever has the keyboard and prints what it wrote. Never
# activates the app first: input has to work the way a person finds it.
shell_output() {
  local file
  file="$E2E_WORK_DIR/out.$RANDOM$RANDOM"
  type_text "{ $1; } > $file.part; mv $file.part $file"
  press_return
  wait_for "the shell to run: $1" 100 test -s "$file"
  cat "$file"
}

expect() { [[ "$2" == "$3" ]] || say_fail "$1: got '$2', expected '$3'"; }

write_config() {
  mkdir -p "$(dirname "$CONFIG_PATH")"
  printf '%s\n' "$@" > "$CONFIG_PATH"
}

config_has() { grep -Fxq -- "$1" "$CONFIG_PATH"; }

# Presses the control with this accessibility identifier.
click_id() {
  "$OSASC" - "$1" <<'APPLESCRIPT' || say_fail "Could not press $1"
on find_control(el, wanted)
  tell application "System Events"
    try
      if value of attribute "AXIdentifier" of el is wanted then return el
    end try
    try
      set kids to UI elements of el
    on error
      return missing value
    end try
  end tell
  repeat with kid in kids
    set hit to my find_control(contents of kid, wanted)
    if hit is not missing value then return hit
  end repeat
  return missing value
end find_control

on run argv
  set wanted to item 1 of argv
  tell application "System Events" to tell process "Fantasma" to set roots to windows
  repeat with root in roots
    set hit to my find_control(contents of root, wanted)
    if hit is not missing value then
      tell application "System Events" to perform action "AXPress" of hit
      return
    end if
  end repeat
  error "no control named " & wanted
end run
APPLESCRIPT
}

focused_id() {
  system_events 'tell process "Fantasma" to return value of attribute "AXIdentifier" of (value of attribute "AXFocusedUIElement")' 2>/dev/null || true
}
focus_is() { [[ "$(focused_id)" == "$1" ]]; }

# The color, as rrggbb, just inside the bottom right corner of the front window.
background_color() {
  local shot="$E2E_WORK_DIR/pixel" x y w h
  IFS=', ' read -r x y w h < <(system_events 'tell process "Fantasma" to return (position of window 1) & (size of window 1)')
  screencapture -x -R "$((x + w - 24)),$((y + h - 24)),4,4" "$shot.png"
  sips -s format bmp "$shot.png" --out "$shot.bmp" >/dev/null
  python3 -c 'import sys
d = open(sys.argv[1], "rb").read()
start = int.from_bytes(d[10:14], "little")
print("%02x%02x%02x" % (d[start + 2], d[start + 1], d[start]))' "$shot.bmp"
}
background_is_light() { [[ "$((16#$(background_color | cut -c1-2)))" -gt 128 ]]; }
background_is_dark() { [[ "$((16#$(background_color | cut -c1-2)))" -le 128 ]]; }

# Changes the whole Mac's appearance; cleanup puts it back.
set_dark_mode() { system_events "tell appearance preferences to set dark mode to $1"; }

terminal_rows() { shell_output 'stty size < /dev/tty' | cut -d' ' -f1; }
chord_g() { press 'key code 5 using {control down, option down, shift down}'; }
chord_j() { press 'key code 38 using {control down, option down, shift down}'; }

# --- Flow 2: Launch, menu bar item, summon paths, 10x toggle without leak ---
say_step "Flow 2a: Launch shows one focused float that accepts typing"
write_config "hotkey = ctrl+alt+shift+g"
mark_log
open "$APP_PATH"
wait_for "the first float" 100 windows_are 1
wait_until_armed
[[ "$(count_processes)" == "1" ]] || say_fail "Expected 1 Fantasma process, got $(count_processes)"
expect "typing after launch" "$(shell_output 'echo fantasma-e2e')" "fantasma-e2e"
screenshot 2-launch

# The extras bar holds status items only; "menu bar 1" can be the app's own menus.
menu_items="$(system_events 'tell process "Fantasma" to return count of menu bar items of (value of attribute "AXExtrasMenuBar")' || echo 0)"
expect "status items" "$menu_items" "1"

say_step "Flow 2b: 10x summon/dismiss leak check"
for iter in $(seq 1 10); do
  "$BIN_PATH" +toggle-float
  wait_for "hide $iter" 30 windows_are 0
  mark_log
  "$BIN_PATH" +toggle-float
  wait_for "show $iter" 30 windows_are 1
done
[[ "$(count_processes)" == "1" ]] || say_fail "Expected 1 Fantasma process, got $(count_processes)"
wait_until_armed

say_step "Flow 2c: Global hotkey summons, hides, and rebinds on reload"
chord_g
wait_for "the hotkey to hide the float" 50 windows_are 0
mark_log
chord_g
wait_for "the hotkey to summon the float" 50 windows_are 1
wait_until_armed
expect "typing after a hotkey summon" "$(shell_output 'echo summoned')" "summoned"
chord_g
wait_for "the hotkey to hide the float again" 50 windows_are 0
write_config "hotkey = ctrl+alt+shift+j"
"$BIN_PATH" +reload-config
chord_g
sleep 1.5
windows_are 0 || say_fail "The old hotkey still summons after a rebind"
mark_log
chord_j
wait_for "the new hotkey to summon the float" 50 windows_are 1
wait_until_armed

say_step "Flow 2d: Reopening the app toggles, focus loss and Cmd+W hide"
open "$APP_PATH"
wait_for "reopen to hide the float" 50 windows_are 0
# A second launch within 200 ms counts as the launcher firing twice.
sleep 0.5
mark_log
open "$APP_PATH"
wait_for "reopen to show the float" 50 windows_are 1
wait_until_armed
"$OSASC" -e 'tell application "Finder" to activate'
wait_for "focus loss to hide the float" 50 windows_are 0
show_float
expect "typing after focus loss and a summon" "$(shell_output 'echo back')" "back"
press 'keystroke "w" using command down'
wait_for "Cmd+W to hide the float" 50 windows_are 0
[[ "$(count_processes)" == "1" ]] || say_fail "Cmd+W ended the process"

# --- Flow 3: LastWorkingDirectory across summons and windows ---
say_step "Flow 3: The last directory carries over to the next float and window"
SUB_DIR="$E2E_WORK_DIR/café menu"
mkdir -p "$SUB_DIR"
SUB_DIR="$(cd "$SUB_DIR" && pwd -P)"
show_float
expect "cd in the float" "$(shell_output "cd $E2E_WORK_DIR/caf*; pwd")" "$SUB_DIR"
hide_float
show_float
expect "directory of the next float" "$(shell_output pwd)" "$SUB_DIR"
screenshot 3-directory

say_step "Flow 3b: Cmd+Up and Cmd+Down move between prompts"
# Each command fills more than a screen with its own color.
fill() { shell_output "for i in {1..80}; do printf '\\033[4$1m\\033[K\\033[0m\\n'; done > /dev/tty; echo filled" > /dev/null; }
fill 1
fill 2
fill 4
shell_output 'echo end' > /dev/null
color_is() { [[ "$(background_color)" == "$1" ]]; }
color_is_not() { ! color_is "$1"; }
sleep 0.5
prompt_color="$(background_color)"
press 'key code 126 using command down'
wait_for "Cmd+Up to scroll to the last long command" 50 color_is_not "$prompt_color"
last_color="$(background_color)"
screenshot 3b-prompt-up
press 'key code 126 using command down'
wait_for "Cmd+Up to scroll to the command before it" 50 color_is_not "$last_color"
color_is_not "$prompt_color" || say_fail "The second Cmd+Up went back to the last prompt"
press 'key code 125 using command down'
wait_for "Cmd+Down to come forward again" 50 color_is "$last_color"
press 'key code 125 using command down'
wait_for "Cmd+Down to return to the last prompt" 50 color_is "$prompt_color"

say_step "Flow 3c: Hiding the float never ends a running command"
hide_by_focus_loss() { "$OSASC" -e 'tell application "Finder" to activate'; }
hide_by_cmd_w() { press 'keystroke "w" using command down'; }
hide_by_hotkey() { chord_j; }
hide_by_cli() { "$BIN_PATH" +toggle-float; }
hide_by_settings() {
  press 'keystroke "," using command down'
  wait_for "Settings to replace the float" 50 window_named "Fantasma Settings"
  press 'keystroke "w" using command down'
}
window_named() { [[ "$(system_events "tell process \"Fantasma\" to return exists window \"$1\"")" == "true" ]]; }
# Types COMMAND and leaves it running.
start_command() { type_text "$1"; press_return; sleep 0.7; }
kept_pid="$(shell_output 'echo $$')"
for route in focus_loss cmd_w hotkey cli settings; do
  done_file="$E2E_WORK_DIR/done.$route"
  start_command "sleep 8; touch $done_file"
  "hide_by_$route"
  wait_for "$route to hide the float" 50 windows_are 0
  [[ ! -e "$done_file" ]] || say_fail "The command ended before $route hid the float"
  wait_for "the command to finish after $route" 150 test -e "$done_file"
  show_float
  expect "shell after $route hid a running command" "$(shell_output 'echo $$')" "$kept_pid"
done
# A script runs in a shell of its own, which must not pass for the idle one.
start_command "sh -c 'sleep 2; touch $E2E_WORK_DIR/done.unseen'"
hide_float
wait_for "the command to finish out of sight" 100 test -e "$E2E_WORK_DIR/done.unseen"
sleep 1
"$BIN_PATH" +reload-config
"$BIN_PATH" +toggle-float
wait_for "the float to flash by" 50 windows_are 1
hide_float
show_float
expect "shell after a reload and a glimpse before its result was seen" "$(shell_output 'echo $$')" "$kept_pid"
hide_float
show_float
new_pid="$(shell_output 'echo $$')"
[[ "$new_pid" != "$kept_pid" ]] || say_fail "An idle float kept its shell under clear_on_open"

say_step "Flow 3d: A font change waits for the running command"
rows_before="$(terminal_rows)"
start_command "sleep 5; touch $E2E_WORK_DIR/done.font"
write_config "hotkey = ctrl+alt+shift+j" "font_size = 26"
"$BIN_PATH" +reload-config
wait_for "the command to survive the reload" 100 test -e "$E2E_WORK_DIR/done.font"
expect "shell after the reload" "$(shell_output 'echo $$')" "$new_pid"
hide_float
show_float
[[ "$(terminal_rows)" -lt "$rows_before" ]] || say_fail "The next float ignored the new font size"

say_step "Flow 3e: A custom command still follows clear_on_open"
hide_float
printf 'echo $$ > %s/custom.pid\nexec sleep 600\n' "$E2E_WORK_DIR" > "$E2E_WORK_DIR/custom.sh"
write_config "hotkey = ctrl+alt+shift+j" "command = /bin/sh $E2E_WORK_DIR/custom.sh"
"$BIN_PATH" +reload-config
show_float
wait_for "the custom command to start" 100 test -s "$E2E_WORK_DIR/custom.pid"
custom_pid="$(cat "$E2E_WORK_DIR/custom.pid")"
custom_ended() { ! kill -0 "$custom_pid" 2>/dev/null; }
if custom_ended; then say_fail "The custom command was not running"; fi
hide_float
wait_for "hiding to end the custom command" 100 custom_ended

say_step "Flow 3f: A long command that ends out of sight gives one notice"
write_config "hotkey = ctrl+alt+shift+j" "notify_after = 2"
"$BIN_PATH" +reload-config
notices() { tail -n "+$((LOG_MARK + 1))" "$LOG_PATH" | grep -cE "command finished: Finished after [0-9]+s$" || true; }
notices_are() { [[ "$(notices)" == "$1" ]]; }
status_label() { system_events 'tell process "Fantasma" to return value of attribute "AXDescription" of menu bar item 1 of (value of attribute "AXExtrasMenuBar")'; }
status_label_is() { [[ "$(status_label)" == "$1" ]]; }
show_float
wait_for "the plain menu bar ghost" 30 status_label_is "Fantasma"
mark_log
start_command "sleep 3"
wait_for "the watched command to end" 60 log_has "command finished: no notice"
notices_are 0 || say_fail "A command in the focused float gave a notice"
mark_log
start_command "sleep 3"
"$OSASC" -e 'tell application "Finder" to activate'
wait_for "focus loss to hide the float" 50 windows_are 0
notices_are 0 || say_fail "The notice came before the command ended"
wait_for "the notice" 100 notices_are 1
wait_for "the menu bar ghost to show its dot" 30 status_label_is "Fantasma, a command finished"
sleep 1
screenshot 3f-finished
notices_are 1 || say_fail "Expected one notice, got $(notices)"
show_float
wait_for "a summon to clear the dot" 30 status_label_is "Fantasma"
hide_float
write_config "hotkey = ctrl+alt+shift+j"
"$BIN_PATH" +reload-config

# --- Flow 4: Tiled windows, Find bar, font zoom ---
say_step "Flow 4a: Tiled windows open in the last directory"
"$BIN_PATH" +new-window
sleep 1
wait_for "a tiled window to replace the float" 50 windows_are 1
OTHER_DIR="$E2E_WORK_DIR/other"
mkdir -p "$OTHER_DIR"
OTHER_DIR="$(cd "$OTHER_DIR" && pwd -P)"
expect "directory of the first window" "$(shell_output pwd)" "$SUB_DIR"
expect "cd in the first window" "$(shell_output "cd $OTHER_DIR; pwd")" "$OTHER_DIR"
title_dir="$OTHER_DIR"
[[ "$OTHER_DIR" != "$HOME"/* ]] || title_dir="~${OTHER_DIR#"$HOME"}"
title_is() { [[ "$(system_events 'tell process "Fantasma" to return name of window 1')" == "$1" ]]; }
wait_for "the title to name the folder" 30 title_is "fantasma — $title_dir"
"$BIN_PATH" +new-window
wait_for "a second tiled window" 50 windows_are 2
sleep 1
expect "directory of the second window" "$(shell_output pwd)" "$OTHER_DIR"
pos_output="$(system_events 'tell process "Fantasma" to return {position of window 1, position of window 2}')"
[[ -n "$pos_output" ]] || say_fail "Could not read window positions"

say_step "Flow 4b: Find takes the keyboard and gives it back"
mark_log
press 'keystroke "f" using command down'
wait_for "the find bar to open" 30 log_has "find open"
type_text "findword"
needle="$(system_events 'tell process "Fantasma" to return value of (value of attribute "AXFocusedUIElement")')"
expect "text in the find field" "$needle" "findword"
expect "VoiceOver label of the find field" "$(system_events 'tell process "Fantasma" to return value of attribute "AXDescription" of (value of attribute "AXFocusedUIElement")')" "Find in terminal"
screenshot 4-find
press 'key code 53'
wait_for "Escape to close the find bar" 30 log_has "find close"
# Had the word reached the shell it would be glued to the front of this command.
expect "the shell after Find" "$(shell_output 'echo clean')" "clean"

say_step "Flow 4c: Font zoom changes the grid and resets"
rows_before="$(terminal_rows)"
press 'keystroke "=" using command down'
press 'keystroke "=" using command down'
rows_zoomed="$(terminal_rows)"
[[ "$rows_zoomed" -lt "$rows_before" ]] || say_fail "Cmd+= twice left $rows_zoomed rows, was $rows_before"
screenshot 4-zoom
press 'keystroke "-" using command down'
rows_smaller="$(terminal_rows)"
[[ "$rows_smaller" -gt "$rows_zoomed" ]] || say_fail "Cmd+- left $rows_smaller rows, was $rows_zoomed"
press 'keystroke "0" using command down'
expect "rows after Cmd+0" "$(terminal_rows)" "$rows_before"

say_step "Flow 4d: The menu bar does the same as the keys"
menu_click() { system_events "tell process \"Fantasma\" to click menu item \"$2\" of menu \"$1\" of menu bar item \"$1\" of menu bar 1" > /dev/null; }
mark_log
menu_click View Find
wait_for "the Find menu item to open the bar" 30 log_has "find open"
press 'key code 53'
wait_for "Escape to close the find bar" 30 log_has "find close"
menu_click View Bigger
menu_click View Bigger
[[ "$(terminal_rows)" -lt "$rows_before" ]] || say_fail "View > Bigger did not zoom"
menu_click View "Actual Size"
expect "rows after View > Actual Size" "$(terminal_rows)" "$rows_before"
fill 1
shell_output 'echo end' > /dev/null
sleep 0.5
prompt_color="$(background_color)"
menu_click Shell "Previous Prompt"
wait_for "Shell > Previous Prompt to scroll back" 50 color_is_not "$prompt_color"
menu_click Shell "Next Prompt"
wait_for "Shell > Next Prompt to return" 50 color_is "$prompt_color"
menu_click View Clear
sleep 0.5
menu_click Shell "Previous Prompt"
sleep 0.5
expect "color with nothing left to scroll back to" "$(background_color)" "$prompt_color"

press 'keystroke "w" using command down'
wait_for "Cmd+W to close the second window" 50 windows_are 1
expect "typing in the remaining window" "$(shell_output 'echo first')" "first"

say_step "Flow 4e: Closing a busy tiled window asks first"
"$BIN_PATH" +new-window
wait_for "another tiled window" 50 windows_are 2
sleep 1
sheet_open() { [[ "$(system_events 'tell process "Fantasma" to return exists sheet 1 of window 1')" == "true" ]]; }
sheet_closed() { ! sheet_open; }
start_command "sleep 600"
wait_for "the title to name the command" 30 title_is "fantasma — sleep"
press 'keystroke "w" using command down'
wait_for "the question before closing" 50 sheet_open
screenshot 4e-close-question
press 'key code 53'
wait_for "Escape to cancel" 50 sheet_closed
windows_are 2 || say_fail "Cancel closed the window"
wait_for "the command to still be running" 30 title_is "fantasma — sleep"
press 'keystroke "q" using command down'
wait_for "a busy tiled window to hold up quitting" 50 windows_are 3
press 'key code 53'
wait_for "Escape to cancel the quit" 50 windows_are 2
wait_for "the command to outlive the quit question" 30 title_is "fantasma — sleep"
press 'keystroke "w" using command down'
wait_for "the question again" 50 sheet_open
press_return
wait_for "Close to close the window" 50 windows_are 1
expect "typing after closing a busy window" "$(shell_output 'echo still')" "still"
press 'keystroke "n" using command down'
wait_for "Cmd+N in a tiled window to open another" 50 windows_are 2
sleep 1
press 'keystroke "w" using command down'
wait_for "Cmd+W to close the idle window" 50 windows_are 1

# --- Flow 5: Settings & config persistence across relaunch ---
say_step "Flow 5a: Pick a theme in Settings with the pointer"
settings_open() { [[ "$(system_events 'tell process "Fantasma" to return exists window "Fantasma Settings"')" == "true" ]]; }
settings_closed() { ! settings_open; }
shell_pid="$(shell_output 'echo $$')"
color_before="$(background_color)"
rows_before="$(terminal_rows)"
press 'keystroke "," using command down'
wait_for "Settings to open" 50 settings_open
screenshot 5a-settings
click_id settings-theme
wait_for "the theme search to take the keyboard" 50 focus_is theme-search
type_text "nord"
sleep 0.5
screenshot 5a-theme-list
click_id theme-row-Nord
sleep 0.5
screenshot 5a-theme-picked
click_id settings-save
wait_for "Save to close Settings" 50 settings_closed
config_has "theme = Nord" || say_fail "Saving did not write theme = Nord: $(cat "$CONFIG_PATH")"
config_has "hotkey = ctrl+alt+shift+j" || say_fail "Saving a theme changed the hotkey"
expect "shell after a theme change" "$(shell_output 'echo $$')" "$shell_pid"
expect "rows after a theme change" "$(terminal_rows)" "$rows_before"
color_after="$(background_color)"
[[ "$color_after" != "$color_before" ]] || say_fail "The open terminal kept its color $color_before"
screenshot 5a-terminal-nord

press 'keystroke "," using command down'
wait_for "Settings to open again" 50 settings_open
press 'keystroke "w" using command down'
wait_for "Cmd+W to close Settings" 50 settings_closed

say_step "Flow 5b: Config persistence (hotkey + theme) across relaunch"
write_config "hotkey = ctrl+alt+shift+g" "theme = iTerm2 Solarized Light"
pkill -x Fantasma 2>/dev/null || true
wait_for "Fantasma to quit" 50 eval '[[ "$(count_processes)" == "0" ]]'
sleep 1
mark_log
# Turns on "Keyboard navigation" in System Settings; cleanup puts it back.
WAS_KEYBOARD_UI="$(defaults read -g AppleKeyboardUIMode 2>/dev/null || echo unset)"
defaults write -g AppleKeyboardUIMode -int 2
open "$APP_PATH"
wait_for "the float after relaunch" 100 windows_are 1
wait_until_armed
background_is_light || say_fail "The saved light theme is not showing: $(background_color)"
cfg_stderr="$E2E_WORK_DIR/show-config.stderr"
reloaded_cfg="$("$BIN_PATH" +show-config 2>"$cfg_stderr")"
[[ ! -s "$cfg_stderr" ]] || say_fail "+show-config wrote unexpected stderr: $(cat "$cfg_stderr")"
grep -q "ctrl+alt+shift+g" <<< "$reloaded_cfg" || say_fail "Hotkey did not persist across relaunch"
grep -q "iTerm2 Solarized Light" <<< "$reloaded_cfg" || say_fail "Theme did not persist across relaunch"

say_step "Flow 5c: Pick a theme in Settings with only the keyboard"
press 'keystroke "," using command down'
wait_for "Settings to open" 50 settings_open
# The theme button is the first Tab stop. macOS names the scroll area as the
# focus until the button has been used, so its name is checked after the pick.
press 'key code 48'
sleep 0.5
press 'key code 49'
wait_for "the theme search to take the keyboard" 50 focus_is theme-search
type_text "tokyonight"
sleep 0.5
press 'key code 125'
press_return
wait_for "focus to return to the theme button" 50 focus_is settings-theme
screenshot 5c-keyboard
press_return
wait_for "Return to save and close Settings" 50 settings_closed
config_has "theme = TokyoNight Day" || say_fail "The keyboard pick was not saved: $(cat "$CONFIG_PATH")"

say_step "Flow 5d: A light and dark pair follows the Mac's appearance"
WAS_DARK="$(system_events 'tell appearance preferences to return dark mode')"
write_config "hotkey = ctrl+alt+shift+g" "theme_light = iTerm2 Solarized Light" "theme_dark = Nord"
"$BIN_PATH" +reload-config
set_dark_mode false
show_float
shell_pid="$(shell_output 'echo $$')"
wait_for "the light theme" 50 background_is_light
set_dark_mode true
wait_for "the dark theme" 50 background_is_dark
expect "shell after an appearance change" "$(shell_output 'echo $$')" "$shell_pid"
press 'keystroke "," using command down'
wait_for "Settings to open" 50 settings_open
screenshot 5d-settings-dark
set_dark_mode false
sleep 1
screenshot 5d-settings-light
press 'keystroke "w" using command down'
wait_for "Cmd+W to close Settings" 50 settings_closed
show_float
chord_g
wait_for "the saved hotkey to hide the relaunched float" 50 windows_are 0

say_step "Flow 5e: The smallest float and awkward settings stay readable"
write_config "hotkey = ctrl+alt+shift+g" "theme = iTerm2 Solarized Light"
"$BIN_PATH" +reload-config
mark_log
"$BIN_PATH" +toggle-float --width 320 --height 180
wait_for "the small float" 50 windows_are 1
wait_until_armed
press 'keystroke "f" using command down'
wait_for "the find bar in the small float" 30 log_has "find open"
type_text "find me"
sleep 0.5
screenshot 5e-small-light-find
press 'key code 53'
hide_float
write_config "hotkey = ctrl+alt+shift+g" "font_family = No Such Font" \
  "theme = A Theme Name Much Longer Than Any That Ships With The Engine"
"$BIN_PATH" +reload-config
"$BIN_PATH" +settings
wait_for "Settings to open" 50 settings_open
sleep 0.5
screenshot 5e-settings-unknown
press 'keystroke "w" using command down'
wait_for "Cmd+W to close Settings" 50 settings_closed
write_config "hotkey = ctrl+alt+shift+g"
"$BIN_PATH" +reload-config

# --- Flow 6: Update check menu item ---
say_step "Flow 6: Check for Updates menu item present"
STATUS_ITEM='menu bar item 1 of (value of attribute "AXExtrasMenuBar")'
# The open menu can hold up the reply to the click; the item check below decides.
system_events "tell process \"Fantasma\" to click $STATUS_ITEM" || true
sleep 0.5
screenshot 6-menu
has_update_item="$(system_events "tell process \"Fantasma\" to return exists menu item \"Check for Updates…\" of menu 1 of $STATUS_ITEM" || echo false)"
press 'key code 53'
[[ "$has_update_item" == "true" ]] || say_fail "Check for Updates… menu item not found"

# --- Flow 6b: A layout that changes its keys under Command ---
say_step "Flow 6b: Shortcuts follow the Command layer on Dvorak - QWERTY Command"
INPUT_SOURCE="$E2E_WORK_DIR/input-source"
cat > "$INPUT_SOURCE.swift" <<'SWIFT'
// input-source current | enabled ID | select ID | disable ID
import Carbon
import Foundation

func identifier(_ source: TISInputSource) -> String {
    guard let value = TISGetInputSourceProperty(source, kTISPropertyInputSourceID) else { return "" }
    return Unmanaged<CFString>.fromOpaque(value).takeUnretainedValue() as String
}

func sources(installed: Bool) -> [TISInputSource] {
    TISCreateInputSourceList(nil, installed).takeRetainedValue() as NSArray as! [TISInputSource]
}

func find(_ id: String, installed: Bool) -> TISInputSource? {
    sources(installed: installed).first { identifier($0) == id }
}

func current() -> String {
    identifier(TISCopyCurrentKeyboardInputSource().takeRetainedValue())
}

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

let arguments = Array(CommandLine.arguments.dropFirst())
let id = arguments.count > 1 ? arguments[1] : ""
switch arguments.first {
case "current":
    print(current())
case "enabled":
    exit(find(id, installed: false) == nil ? 1 : 0)
case "select":
    guard let source = find(id, installed: true) else {
        let similar = sources(installed: true).map(identifier).filter { $0.lowercased().contains("dvorak") }
        fail("no input source \(id); Dvorak sources here: \(similar)")
    }
    var enabled: OSStatus = noErr
    if find(id, installed: false) == nil { enabled = TISEnableInputSource(source) }
    var selected: OSStatus = noErr
    for _ in 0..<20 {
        selected = TISSelectInputSource(source)
        if selected == noErr, current() == id { exit(0) }
        Thread.sleep(forTimeInterval: 0.1)
    }
    fail("could not select \(id): enable \(enabled), select \(selected), current \(current())")
case "disable":
    guard let source = find(id, installed: false) else { exit(0) }
    let status = TISDisableInputSource(source)
    if status != noErr { fail("could not disable \(id): \(status)") }
default:
    fail("usage: input-source current | enabled ID | select ID | disable ID")
}
SWIFT
swiftc -o "$INPUT_SOURCE" "$INPUT_SOURCE.swift" || say_fail "Could not build the input source helper"
DVORAK_QWERTY="com.apple.keylayout.DVORAK-QWERTYCMD"

show_float
rows_before="$(terminal_rows)"
# A running cat makes a wrong Cmd+Q ask, and records what the keys type.
keys_file="$E2E_WORK_DIR/dvorak-keys"
start_command "cat > $keys_file"
ENABLED_INPUT_SOURCE=""
"$INPUT_SOURCE" enabled "$DVORAK_QWERTY" || ENABLED_INPUT_SOURCE="$DVORAK_QWERTY"
WAS_INPUT_SOURCE="$("$INPUT_SOURCE" current)"
"$INPUT_SOURCE" select "$DVORAK_QWERTY" || say_fail "Could not select $DVORAK_QWERTY"
sleep 1
# Key codes name keys by their QWERTY position: 7 is X, 12 is Q, 45 is N,
# 13 is W and 24 is =. Alone, the X key types Dvorak's q.
press 'key code 7'
press_return
wait_for "the app to type with the Dvorak layout" 50 grep -qx q "$keys_file"
press 'key code 7 using command down'
sleep 1.5
[[ "$(count_processes)" == "1" ]] || say_fail "Cmd+X quit Fantasma"
windows_are 1 || say_fail "Cmd+X asked to quit"
press 'key code 24 using command down'
press 'key code 24 using command down'
press 'key code 12 using command down'
wait_for "Cmd+Q to ask before quitting" 50 windows_are 2
mark_log
press 'key code 53'
wait_for "Escape to cancel the quit" 50 windows_are 1
wait_until_armed
float_gone() { ! window_named "fantasma-float"; }
window_named "fantasma-float" || say_fail "The float was not up before Cmd+N"
press 'key code 45 using command down'
wait_for "Cmd+N to replace the float" 50 float_gone
wait_for "Cmd+N to open a tiled window" 50 windows_are 1
sleep 1
press 'key code 13 using command down'
wait_for "Cmd+W to close the tiled window" 50 windows_are 0
restore_input_source || say_fail "Could not restore the keyboard layout"
show_float
press 'key code 2 using control down'
[[ "$(terminal_rows)" -lt "$rows_before" ]] || say_fail "Cmd+= did not zoom on Dvorak - QWERTY Command"
press 'keystroke "0" using command down'
hide_float

# --- Flow 7: Quit ---
say_step "Flow 7: Quitting asks once while a command runs"
process_gone() { [[ "$(count_processes)" == "0" ]]; }
show_float
shell_pid="$(shell_output 'echo $$')"
start_command "sleep 600"
press 'keystroke "q" using command down'
wait_for "the question before quitting" 50 windows_are 2
screenshot 7-quit-question
mark_log
press 'key code 53'
wait_for "Escape to cancel the quit" 50 windows_are 1
wait_until_armed
press 'key code 8 using control down'
expect "shell after a cancelled quit" "$(shell_output 'echo $$')" "$shell_pid"
start_command "sleep 600"
press 'keystroke "q" using command down'
wait_for "the question before quitting again" 50 windows_are 2
press_return
wait_for "Quit to end Fantasma" 50 process_gone

say_step "Flow 7b: Cancelling a quit gives the keyboard back to the window that had it"
# A pinned float stays up beside a tiled window.
mark_log
open "$APP_PATH" --args --pin
wait_for "the pinned float" 100 windows_are 1
wait_until_armed
float_pid="$(shell_output 'echo $$')"
"$BIN_PATH" +new-window
wait_for "a tiled window beside the pinned float" 50 windows_are 2
sleep 1
tiled_pid="$(shell_output 'echo $$')"
[[ "$tiled_pid" != "$float_pid" ]] || say_fail "The tiled window did not take the keyboard"
start_command "sleep 600"
press 'keystroke "q" using command down'
wait_for "the question over the tiled window" 50 windows_are 3
press 'key code 53'
wait_for "Escape to cancel the quit" 50 windows_are 2
# A float that wrongly takes the keyboard has done so by now.
sleep 1
press 'key code 8 using control down'
expect "the shell typed into after a cancelled quit" "$(shell_output 'echo $$')" "$tiled_pid"

focused_window() { system_events 'tell process "Fantasma" to return name of (value of attribute "AXFocusedWindow")'; }
start_command "sleep 600"
press 'keystroke "," using command down'
wait_for "Settings beside the pinned float" 50 settings_open
sleep 0.5
press 'keystroke "q" using command down'
wait_for "the question over Settings" 50 windows_are 4
press 'key code 53'
wait_for "Escape to cancel the quit from Settings" 50 windows_are 3
sleep 1
expect "window with the keyboard after a cancelled quit" "$(focused_window)" "Fantasma Settings"
press 'keystroke "q" using command down'
wait_for "the question before the last quit" 50 windows_are 4
press_return
wait_for "Quit to end the pinned Fantasma" 50 process_gone

echo "E2E GUI OK"
