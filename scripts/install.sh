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
mkdir -p "$DEST"
rm -rf "$DEST/Fantasma.app"
cp -R "$ROOT/Fantasma.app" "$DEST/"
if [ "$DEST" != "${HOME}/Applications" ] && { [ -e "${HOME}/Applications/Fantasma.app" ] || [ -L "${HOME}/Applications/Fantasma.app" ]; }; then
  rm -rf "${HOME}/Applications/Fantasma.app"
fi
xattr -dr com.apple.quarantine "$DEST/Fantasma.app" 2>/dev/null || true

mkdir -p "${HOME}/.local/bin"
ln -sf "$DEST/Fantasma.app/Contents/MacOS/Fantasma" "${HOME}/.local/bin/fantasma"

open "$DEST/Fantasma.app"
echo "Installed and launched: $DEST/Fantasma.app"
echo "CLI linked: ~/.local/bin/fantasma (+new-window, +toggle-float, +show-config, +list-themes)"
