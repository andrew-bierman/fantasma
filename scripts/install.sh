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
APP_PUBLISHED=0
COMMITTED=0

cleanup() {
  if [ "$COMMITTED" -eq 0 ] && [ -n "$STAGE" ]; then
    if [ "$APP_PUBLISHED" -eq 1 ]; then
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
CLI_STAGE="$(mktemp -d "${CLI%/*}/.fantasma-install.XXXXXXXX")"
ln -s "$APP/Contents/MacOS/Fantasma" "$CLI_STAGE/fantasma"

if [ -e "$APP" ] || [ -L "$APP" ]; then
  mv "$APP" "$STAGE/previous.app"
fi
mv "$STAGE/Fantasma.app" "$APP"
APP_PUBLISHED=1
python3 -c 'import os, sys; os.replace(sys.argv[1], sys.argv[2])' \
  "$CLI_STAGE/fantasma" "$CLI"
COMMITTED=1

if [ "$DEST" = "/Applications" ] && { [ -e "${HOME}/Applications/Fantasma.app" ] || [ -L "${HOME}/Applications/Fantasma.app" ]; }; then
  rm -rf "${HOME}/Applications/Fantasma.app"
fi
xattr -dr com.apple.quarantine "$APP" 2>/dev/null || true

if [ "${FANTASMA_NO_LAUNCH:-0}" != "1" ]; then
  open "$APP"
  echo "Installed and launched: $APP"
else
  echo "Installed: $APP"
fi
echo "CLI linked: ~/.local/bin/fantasma (+toggle-float, +new-window, +settings, +reload-config, +show-config, +list-themes, +verify-bundle, +version, --version, --help)"
