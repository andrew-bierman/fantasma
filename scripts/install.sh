#!/usr/bin/env bash
# Builds Fantasma.app, installs it to /Applications (or ~/Applications if not
# writable), launches it, and links the `fantasma` CLI into ~/.local/bin.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

"$ROOT/scripts/build-app.sh"

if [ -z "${DEST:-}" ]; then
  if [ -w "/Applications" ]; then
    DEST="/Applications"
  else
    DEST="${HOME}/Applications"
  fi
fi
mkdir -p "$DEST" "${HOME}/.local/bin"
DEST="$(cd "$DEST" && pwd -P)"

APP="$DEST/Fantasma.app"
CLI="${HOME}/.local/bin/fantasma"
STAGE=""
CLI_STAGE=""
APP_STAGED=0
CLI_STAGED=0

cleanup() {
  # A second Ctrl-C must not interrupt the rollback.
  trap '' HUP INT TERM
  # Both publish steps are renames out of staging, so a missing staged item
  # means the step happened, even if a signal arrived right after it. The CLI
  # link goes last: once it is published, the install is committed.
  if [ -n "$STAGE" ] && { [ "$CLI_STAGED" -eq 0 ] || [ -L "$CLI_STAGE/fantasma" ]; }; then
    if [ "$APP_STAGED" -eq 1 ] && [ ! -e "$STAGE/Fantasma.app" ]; then
      mv "$APP" "$STAGE/failed.app" || {
        echo "fantasma rollback failed: staging retained at $STAGE" >&2
        STAGE=""
      }
    fi
    if [ -n "$STAGE" ] && { [ -e "$STAGE/previous.app" ] || [ -L "$STAGE/previous.app" ]; }; then
      mv "$STAGE/previous.app" "$APP" || {
        echo "fantasma rollback failed: previous app retained at $STAGE/previous.app" >&2
        STAGE=""
      }
    fi
  fi
  if [ -n "$STAGE" ]; then rm -rf "$STAGE"; fi
  if [ -n "$CLI_STAGE" ]; then rm -rf "$CLI_STAGE"; fi
}
trap cleanup EXIT

STAGE="$(mktemp -d "$DEST/.fantasma-install.XXXXXXXX")"
cp -pRP "$ROOT/Fantasma.app" "$STAGE/Fantasma.app"
APP_STAGED=1
CLI_STAGE="$(mktemp -d "${CLI%/*}/.fantasma-install.XXXXXXXX")"
ln -s "$APP/Contents/MacOS/Fantasma" "$CLI_STAGE/fantasma"
CLI_STAGED=1

if [ -e "$APP" ] || [ -L "$APP" ]; then
  mv "$APP" "$STAGE/previous.app"
fi
mv "$STAGE/Fantasma.app" "$APP"
python3 -c 'import os, sys; os.replace(sys.argv[1], sys.argv[2])' \
  "$CLI_STAGE/fantasma" "$CLI"

if [ "$DEST" = "/Applications" ] && { [ -e "${HOME}/Applications/Fantasma.app" ] || [ -L "${HOME}/Applications/Fantasma.app" ]; }; then
  rm -rf "${HOME}/Applications/Fantasma.app"
fi
xattr -dr com.apple.quarantine "$APP" 2>/dev/null || true

if [ "${FANTASMA_NO_LAUNCH:-0}" != "1" ]; then
  # `open` would only toggle the float of the old process. Quitting it here
  # would kill the user's shells, possibly including the one running this.
  # -a: BSD pgrep skips its own ancestors otherwise.
  if pgrep -a -x -U "$(id -u)" Fantasma >/dev/null 2>&1; then
    echo "Fantasma is still running the previous version. Quit it, then run: open \"$APP\"" >&2
    echo "Installed: $APP"
  else
    open "$APP"
    echo "Installed and launched: $APP"
  fi
else
  echo "Installed: $APP"
fi
echo "CLI linked: ~/.local/bin/fantasma (+toggle-float, +new-window, +settings, +reload-config, +show-config, +list-themes, +verify-bundle, +version, --version, --help)"
