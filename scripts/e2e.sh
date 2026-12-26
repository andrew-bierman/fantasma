#!/usr/bin/env bash
# End-to-end QA walkthrough suite for Fantasma (issue #64).
#
# Modes:
#   --bundle-only       Verify built Fantasma.app bundle, signature, Info.plist,
#                       and non-GUI CLI actions (+verify-bundle, +help,
#                       +list-themes, +show-config) without Accessibility.
#                       Safe for macos-latest CI runners.
#   (default)           Run bundle checks + full macOS GUI E2E walkthrough
#                       (Flows 1-6) via osascript/Accessibility. Requires a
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
      sed -n '2,20p' "$0"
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

  version_out="$("$BIN_PATH" +version)"
  [[ "$version_out" == "fantasma $expected_version" ]] || \
    say_fail "+version output ($version_out) != fantasma $expected_version"
  version_out="$("$BIN_PATH" --version)"
  [[ "$version_out" == "fantasma $expected_version" ]] || \
    say_fail "--version output ($version_out) != fantasma $expected_version"

  # GhosttyThemeCatalog is empty at runtime in libghostty-spm 1.6.20261003; verify exit 0.
  "$BIN_PATH" +list-themes >/dev/null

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
# Flow 7 (release integrity): Latest GitHub release assets + checksum
# ---------------------------------------------------------------------------
verify_release_integrity() {
  say_step "Flow 7: Release asset integrity & version drift"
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
# GUI E2E Walkthrough (Flows 2-6) — requires macOS Accessibility permission
# ---------------------------------------------------------------------------
OSASC="osascript"
if ! "$OSASC" -e 'tell application "System Events" to keystroke ""' >/dev/null 2>&1; then
  echo "Accessibility permission missing: System Settings -> Privacy & Security -> Accessibility -> enable this terminal." >&2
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

cleanup() {
  # A second Ctrl-C must not stop the user's config from being restored.
  trap '' HUP INT TERM
  local restored=1
  pkill -x Fantasma 2>/dev/null || true
  sleep 0.5
  restore_file "$CONFIG_PATH" "fantasma.conf" || restored=0
  restore_file "$STATE_PATH" "state.toml" || restored=0
  rm -rf "$E2E_WORK_DIR"
  cleanup_temp_dirs
  if [[ "$restored" -eq 0 ]]; then
    echo "Could not restore config/state; backup kept at $BACKUP_DIR" >&2
    exit 1
  fi
  rm -rf "$BACKUP_DIR"
}
trap cleanup EXIT

backup_file "$CONFIG_PATH" "fantasma.conf"
backup_file "$STATE_PATH" "state.toml"
pkill -x Fantasma 2>/dev/null || true
sleep 1

count_windows() {
  "$OSASC" -e 'tell application "System Events" to tell process "Fantasma" to return count of windows' 2>/dev/null || echo 0
}

count_processes() {
  pgrep -x Fantasma 2>/dev/null | wc -l | tr -d '[:space:]'
}

wait_for_file() {
  local file="$1" timeout_tenths="${2:-50}" i=0
  while [[ ! -s "$file" && "$i" -lt "$timeout_tenths" ]]; do
    sleep 0.1
    i=$((i + 1))
  done
  [[ -s "$file" ]]
}

# --- Flow 2: Launch, single process, menu bar item, 10x toggle without leak ---
say_step "Flow 2: Launch, menu bar item, and 10x summon/dismiss leak check"
open "$APP_PATH"
sleep 2
[[ "$(count_processes)" == "1" ]] || say_fail "Expected 1 Fantasma process, got $(count_processes)"
[[ "$(count_windows)" == "1" ]] || say_fail "Expected 1 initial overlay window, got $(count_windows)"

menu_items="$("$OSASC" -e 'tell application "System Events" to tell process "Fantasma" to return count of menu bar items of menu bar 1' 2>/dev/null || echo 0)"
[[ "$menu_items" -ge 1 ]] || say_fail "Expected Fantasma menu bar item"

for iter in $(seq 1 10); do
  "$BIN_PATH" +toggle-float
  sleep 0.4
  [[ "$(count_windows)" == "0" ]] || say_fail "Toggle hide failed on iteration $iter"
  "$BIN_PATH" +toggle-float
  sleep 0.4
  [[ "$(count_windows)" == "1" ]] || say_fail "Toggle show failed on iteration $iter"
done

# --- Flow 3: Terminal input/output & LastWorkingDirectory persistence ---
say_step "Flow 3: Terminal PTY output and LastWorkingDirectory persistence"
MARKER_FILE="$E2E_WORK_DIR/echo.out"
PWD_FILE="$E2E_WORK_DIR/pwd.out"
SUB_DIR="$E2E_WORK_DIR/subdir"
mkdir -p "$SUB_DIR"
SUB_DIR="$(cd "$SUB_DIR" && pwd -P)"

"$OSASC" -e 'tell application "Fantasma" to activate' -e 'delay 0.3' \
  -e "tell application \"System Events\" to keystroke \"echo fantasma-e2e > '$MARKER_FILE'\" & return"
wait_for_file "$MARKER_FILE" 50 || say_fail "Terminal did not write $MARKER_FILE"
grep -qx "fantasma-e2e" "$MARKER_FILE" || say_fail "Unexpected terminal output in $MARKER_FILE"

"$OSASC" -e "tell application \"System Events\" to keystroke \"cd '$SUB_DIR'\" & return"
sleep 0.5
"$BIN_PATH" +toggle-float
sleep 0.5
"$BIN_PATH" +toggle-float
sleep 0.5
"$OSASC" -e 'tell application "Fantasma" to activate' -e 'delay 0.3' \
  -e "tell application \"System Events\" to keystroke \"pwd > '$PWD_FILE'\" & return"
wait_for_file "$PWD_FILE" 50 || say_fail "Terminal did not write $PWD_FILE"
[[ "$(tr -d '[:space:]' < "$PWD_FILE")" == "$SUB_DIR" ]] || \
  say_fail "LastWorkingDirectory mismatch: got $(cat "$PWD_FILE"), expected $SUB_DIR"

# --- Flow 4: Tiled normal windows, Find bar, Font zoom ---
say_step "Flow 4: Tiled normal windows, Find bar (Cmd+F), Font zoom (Cmd+=/Cmd+-/Cmd+0)"
"$BIN_PATH" +new-window
sleep 0.8
"$BIN_PATH" +new-window
sleep 0.8
win_count="$(count_windows)"
[[ "$win_count" -ge 2 ]] || say_fail "Expected >= 2 windows after +new-window, got $win_count"

pos_output="$("$OSASC" -e 'tell application "System Events" to tell process "Fantasma" to return {position of window 1, position of window 2}')"
[[ -n "$pos_output" ]] || say_fail "Could not read window positions"

"$OSASC" -e 'tell application "Fantasma" to activate' -e 'delay 0.2' \
  -e 'tell application "System Events" to keystroke "f" using command down' \
  -e 'delay 0.2' \
  -e 'tell application "System Events" to keystroke "fantasma"' \
  -e 'delay 0.2' \
  -e 'tell application "System Events" to key code 53'
sleep 0.3

"$OSASC" -e 'tell application "System Events" to keystroke "=" using command down' \
  -e 'delay 0.2' \
  -e 'tell application "System Events" to keystroke "-" using command down' \
  -e 'delay 0.2' \
  -e 'tell application "System Events" to keystroke "0" using command down'
sleep 0.3

# --- Flow 5: Settings & config persistence across relaunch ---
say_step "Flow 5: Config persistence (hotkey + theme) across relaunch"
mkdir -p "$(dirname "$CONFIG_PATH")"
cat > "$CONFIG_PATH" <<CONF
hotkey = ctrl+option+space
theme = Solarized Light
CONF
pkill -x Fantasma 2>/dev/null || true
sleep 1
open "$APP_PATH"
sleep 1.5
cfg_stderr="$E2E_WORK_DIR/show-config.stderr"
reloaded_cfg="$("$BIN_PATH" +show-config 2>"$cfg_stderr")"
[[ ! -s "$cfg_stderr" ]] || say_fail "+show-config wrote unexpected stderr: $(cat "$cfg_stderr")"
grep -q "ctrl+option+space" <<< "$reloaded_cfg" || say_fail "Hotkey did not persist across relaunch"
grep -q "Solarized Light" <<< "$reloaded_cfg" || say_fail "Theme did not persist across relaunch"

# --- Flow 6: Update check menu item ---
say_step "Flow 6: Check for Updates menu item present"
"$OSASC" -e 'tell application "System Events" to tell process "Fantasma" to click menu bar item 1 of menu bar 1'
sleep 0.3
has_update_item="$("$OSASC" -e 'tell application "System Events" to tell process "Fantasma" to exists menu item "Check for Updates…" of menu 1 of menu bar item 1 of menu bar 1' 2>/dev/null || echo false)"
"$OSASC" -e 'tell application "System Events" to key code 53' 2>/dev/null || true
[[ "$has_update_item" == "true" ]] || say_fail "Check for Updates… menu item not found"

echo "E2E GUI OK"
